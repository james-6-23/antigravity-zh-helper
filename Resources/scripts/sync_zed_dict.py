#!/usr/bin/env python3
"""
同步 Zed 简体中文词典：
  1. 从 GitHub 拉取 TC999/zed-loc（MIT）社区维护的 Zed 简体中文词条；
  2. 安全过滤（跳过空译文、含中文的键、过短/高风险键、标识符类键、过宽泛的占位句式）；
  3. 与本地已有词典合并，最后叠加本项目精选校对词条（zed_dict_overrides.json，优先级最高）；
  4. 原子写入 zed_dict_zh_cn.json 并记录 zed_sync_meta.json。
"""

import argparse
import datetime
import json
import os
import re
import urllib.request

SOURCES = [
    ("zed-loc/zh.json", "https://raw.githubusercontent.com/TC999/zed-loc/main/zh.json"),
]

DICT_NAME = "zed_dict_zh_cn.json"
OVERRIDES_NAME = "zed_dict_overrides.json"
META_NAME = "zed_sync_meta.json"

CJK_RE = re.compile(r"[\u4e00-\u9fff]")
PLACEHOLDER_RE = re.compile(r"\{[A-Za-z0-9_]*(?::[^{}]*)?\}")
IDENT_RE = re.compile(r"^[a-z0-9_.:/\-]+$")          # activity-indicator / editor::Foo / path/like
URLISH_RE = re.compile(r"(https?://|www\.|\.rs$|\.json$|\.toml$|^/|\\)")
RISKY_KEYS = {
    "a", "an", "in", "on", "to", "at", "by", "of", "or", "is", "it", "as", "be",
    "do", "go", "if", "me", "my", "no", "so", "up", "us", "we", "the", "and", "for",
    "zed", "Zed", "Git", "git", "MCP", "LSP", "SSH", "Vim", "JSON", "API",
}


def download(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "AntigravityZhHelper/2.0 (zed)"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read()


def placeholders(s: str) -> list[str]:
    return PLACEHOLDER_RE.findall(s)


def acceptable(key: str, value: str) -> bool:
    if not key or not value or key == value:
        return False
    if CJK_RE.search(key) or not CJK_RE.search(value):
        return False
    stripped = key.strip()
    if stripped in RISKY_KEYS or len(stripped) < 2 or not re.search(r"[A-Za-z]{2,}", stripped):
        return False
    if IDENT_RE.match(stripped) or URLISH_RE.search(stripped):
        return False
    if len(key) > 400:
        return False
    ph_k, ph_v = placeholders(key), placeholders(value)
    if ph_k or ph_v:
        # 占位符数量必须一致，且字面部分至少含 4 个字母，避免 "{} {}" 之类匹配一切的句式
        if len(ph_k) != len(ph_v) or len(re.findall(r"[A-Za-z]", PLACEHOLDER_RE.sub("", key))) < 4:
            return False
    return True


def flatten(obj) -> dict[str, str]:
    out: dict[str, str] = {}
    if not isinstance(obj, dict):
        return out
    for k, v in obj.items():
        if isinstance(v, dict):
            for kk, vv in flatten(v).items():
                out.setdefault(kk, vv)
        elif isinstance(k, str) and isinstance(v, str):
            out.setdefault(k, v)
    return out


def load_json(path: str) -> dict:
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def main() -> None:
    here = os.path.dirname(os.path.abspath(__file__))
    parser = argparse.ArgumentParser()
    parser.add_argument("--out-dir", default=os.path.expanduser("~/.gemini/antigravity/localization-backup/scripts"))
    parser.add_argument("--overrides", default=None, help="精选校对词条（默认 out-dir 或脚本同目录下的 zed_dict_overrides.json）")
    parser.add_argument("--offline", action="store_true", help="不联网，仅用本地词典与精选词条重新合并")
    args = parser.parse_args()

    out_dir = os.path.abspath(args.out_dir)
    os.makedirs(out_dir, exist_ok=True)
    dict_path = os.path.join(out_dir, DICT_NAME)

    overrides_path = args.overrides
    if not overrides_path:
        for cand in (os.path.join(out_dir, OVERRIDES_NAME), os.path.join(here, OVERRIDES_NAME)):
            if os.path.isfile(cand):
                overrides_path = cand
                break

    merged: dict[str, str] = {}
    for k, v in load_json(dict_path).items():
        if isinstance(k, str) and isinstance(v, str) and acceptable(k, v):
            merged[k] = v
    before = len(merged)

    synced = 0
    if not args.offline:
        print("[Sync] 正在从 GitHub 拉取 Zed 社区汉化词典...", flush=True)
        for rel, url in SOURCES:
            try:
                raw = download(url)
                entries = flatten(json.loads(raw.decode("utf-8")))
                added = 0
                for k, v in entries.items():
                    if acceptable(k, v):
                        if k not in merged:
                            added += 1
                        merged[k] = v if k != k.strip() else v.strip()
                synced += 1
                print(f"  ✓ {rel} ({len(raw):,} bytes，可用 {sum(1 for k, v in entries.items() if acceptable(k, v)):,} 条，新增 {added:,} 条)", flush=True)
            except Exception as e:
                print(f"  ⚠ 跳过 {rel}: {e}", flush=True)
        if synced == 0:
            raise SystemExit("❌ 无法连接 GitHub，Zed 词典同步失败（原有本地词典保持不变）。")

    if overrides_path:
        overrides = {k: v for k, v in load_json(overrides_path).items() if isinstance(k, str) and isinstance(v, str)}
        applied = 0
        for k, v in overrides.items():
            if k.startswith("//"):
                continue
            if v == "":
                merged.pop(k, None)  # 空值表示显式屏蔽该词条
                continue
            merged[k] = v
            applied += 1
        print(f"[Merge] 已叠加 {applied:,} 条精选校对词条（{os.path.basename(overrides_path)}）", flush=True)

    if not merged:
        raise SystemExit("❌ 合并后的 Zed 词典为空，已中止写入。")

    ordered = dict(sorted(merged.items(), key=lambda kv: kv[0].lower()))
    tmp = dict_path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(ordered, f, ensure_ascii=False, indent=1)
    os.replace(tmp, dict_path)

    meta = {
        "lastSync": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "dictCount": len(ordered),
        "syncedSources": synced,
    }
    with open(os.path.join(out_dir, META_NAME), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=2)

    print(f"[Merge] Zed 词典合并完成：共 {len(ordered):,} 条（原有 {before:,} 条）", flush=True)
    print(f"✅ Zed 词典同步完成！共 {len(ordered):,} 条词条，重新注入 Zed 即可生效。", flush=True)


if __name__ == "__main__":
    main()
