#!/usr/bin/env python3
"""
Sync latest Simplified Chinese localization dictionaries and runtime from
open-source GitHub repositories, audit for safety, merge cleanly, and save
to the persistent localization scripts directory.
"""

import argparse
import datetime
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request

SOURCES = [
    ("acl/dictionary.js", "https://raw.githubusercontent.com/antigravity-cn-community/Antigravity-Chinese-Localization/master/src/dictionary.js"),
    ("qqxpee/common.json", "https://raw.githubusercontent.com/qqxpee/antigravity2-cn/main/dicts/common.json"),
    ("qqxpee/menu_nav.json", "https://raw.githubusercontent.com/qqxpee/antigravity2-cn/main/dicts/menu_nav.json"),
    ("qqxpee/page_agents.json", "https://raw.githubusercontent.com/qqxpee/antigravity2-cn/main/dicts/page_agents.json"),
    ("qqxpee/page_main.json", "https://raw.githubusercontent.com/qqxpee/antigravity2-cn/main/dicts/page_main.json"),
    ("qqxpee/page_mcp_knowledge.json", "https://raw.githubusercontent.com/qqxpee/antigravity2-cn/main/dicts/page_mcp_knowledge.json"),
    ("qqxpee/page_settings.json", "https://raw.githubusercontent.com/qqxpee/antigravity2-cn/main/dicts/page_settings.json"),
    ("qqxpee/preload_runtime.js", "https://raw.githubusercontent.com/qqxpee/antigravity2-cn/main/src/preload_runtime.js"),
    ("qqxpee/main_patches.js", "https://raw.githubusercontent.com/qqxpee/antigravity2-cn/main/src/main_patches.js"),
    ("silas/marketplace_plugins.json", "https://raw.githubusercontent.com/Silas-02/antigravity-desktop-cn/main/dicts/marketplace_plugins.json"),
    ("silas/common.json", "https://raw.githubusercontent.com/Silas-02/antigravity-desktop-cn/main/dicts/common.json"),
    ("silas/page_settings.json", "https://raw.githubusercontent.com/Silas-02/antigravity-desktop-cn/main/dicts/page_settings.json"),
    ("silas/page_mcp_knowledge.json", "https://raw.githubusercontent.com/Silas-02/antigravity-desktop-cn/main/dicts/page_mcp_knowledge.json"),
]

EXTRA_LOCAL = {
    "Attached": "已附加",
    "(still loading…)": "（仍在加载…）",
    "(still loading...)": "（仍在加载...）",
    "(not set)": "（未设置）",
    "(none)": "（无）",
    "— older history available": "— 有更早的历史记录",
    "⚠️ Failed to render LaTeX:": "⚠️ LaTeX 渲染失败：",
    "⚠️ Failed to render Mermaid diagram:": "⚠️ Mermaid 图表渲染失败：",
    "Zipping": "正在打包",
    "Search languages to add (e.g. English, Spanish, 中文, yue)...": "搜索要添加的语言（例如 English、Spanish、中文、yue）...",
    "Back 5s (←)": "后退 5 秒 (←)",
    "Forward 5s (→)": "前进 5 秒 (→)",
    "This site can’t be reached": "无法访问此网站",
    "This page isn’t working": "此页面无法正常工作",
    "Uploading to Google Drive…": "正在上传到 Google Drive…",
    "Search Hosts…": "搜索主机…",
    "SSH Host…": "SSH 主机…",
    "Search Repositories…": "搜索仓库…",
    "Starting the conversation…": "正在启动对话…",
    "Resolving link…": "正在解析链接…",
    "Search filters…": "搜索筛选条件…",
    "Search triggers…": "搜索触发器…",
    "Connect to SSH Host…": "连接到 SSH 主机…",
    "Stop SSH Server…": "停止 SSH 服务…",
    "Custom…": "自定义…",
    "Computer": "本机",
    "Document": "文档",
    "Package": "包",
    "Tree": "树形",
    "Alert": "警告",
    "Diff": "差异",
    "Rocket": "火箭",
    "Bug": "缺陷",
    "Idea": "想法",
    "Bolt": "闪电",
    "text resource": "文本资源",
    "text resources": "文本资源",
    "Page was short enough to be read as a single document.": "页面较短，已作为完整文档直接读取。",
    "(unsafe)": "（不安全）",
    "in a terminal": "在终端中",
    "to upload": "即可上传",
    "settings page.": "设置页面。",
    "in the top menu.": "在顶部菜单中。",
    "in Browser": "在浏览器中",
    "in loaded messages.": "在已加载的消息中。",
    "when working": "运行时",
    ", read-only": "，只读",
    ", always on.": "，始终开启。",
}

CJK_RE = re.compile(r"[\u4e00-\u9fff]")
RISKY_KEYS = {
    "a", "an", "in", "on", "to", "at", "by", "of", "or", "is", "it", "as", "be",
    "do", "go", "if", "me", "my", "no", "so", "up", "us", "we", "the", "and", "for",
}

FORBIDDEN_RUNTIME_RE = re.compile(
    r"\b(?:fetch|XMLHttpRequest|WebSocket|eval|Function|child_process|http\.request|https\.request|net\.connect|execSync|spawn)\b"
)


def download_file(url: str, dest: str) -> int:
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    req = urllib.request.Request(url, headers={"User-Agent": "AntigravityZhHelper/2.0"})
    with urllib.request.urlopen(req, timeout=25) as resp:
        data = resp.read()
    with open(dest, "wb") as f:
        f.write(data)
    return len(data)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out-dir", default=os.path.expanduser("~/.gemini/antigravity/localization-backup/scripts"))
    parser.add_argument("--node-bin", default="node")
    args = parser.parse_args()

    out_dir = os.path.abspath(args.out_dir)
    os.makedirs(out_dir, exist_ok=True)

    with tempfile.TemporaryDirectory() as td:
        ok_files = set()
        print("[Sync] 正在从 GitHub 拉取最新社区汉化词典与引擎...", flush=True)
        for rel, url in SOURCES:
            dest = os.path.join(td, rel)
            try:
                sz = download_file(url, dest)
                ok_files.add(rel)
                print(f"  ✓ {rel} ({sz:,} bytes)", flush=True)
            except Exception as e:
                print(f"  ⚠ 跳过 {rel}: {e}", flush=True)

        if not ok_files:
            raise SystemExit("❌ 无法连接 GitHub，同步失败（原有本地词典保持不变）。")

        merged = {}
        # Start from existing local dict so we never lose curated entries if a source fails
        existing_dict_path = os.path.join(out_dir, "super_dict_zh_cn.json")
        if os.path.exists(existing_dict_path):
            try:
                merged.update(json.load(open(existing_dict_path, encoding="utf-8")))
            except Exception:
                pass

        def merge_in(src: dict):
            for k, v in src.items():
                if not isinstance(k, str) or not isinstance(v, str):
                    continue
                ks, vs = k.strip(), v.strip()
                if not ks or not vs or CJK_RE.search(ks) or ks in RISKY_KEYS:
                    continue
                merged[ks] = vs

        # 1. Silas (marketplace plugins)
        for fn in ["common.json", "marketplace_plugins.json", "page_mcp_knowledge.json", "page_settings.json"]:
            rel = f"silas/{fn}"
            if rel in ok_files:
                merge_in(json.load(open(os.path.join(td, rel), encoding="utf-8")))

        # 2. ACL community dictionary
        if "acl/dictionary.js" in ok_files:
            acl_js = os.path.join(td, "acl/dictionary.js")
            # Parse safely without executing arbitrary code beyond static module export
            raw_acl = open(acl_js, encoding="utf-8").read()
            if FORBIDDEN_RUNTIME_RE.search(raw_acl):
                print("  ⚠ acl/dictionary.js 安全检查未通过，已跳过", flush=True)
            else:
                acl_out = subprocess.check_output(
                    [args.node_bin, "-e", f"const m = require({json.dumps(acl_js)}); console.log(JSON.stringify(m.dictionary||{{}}));"],
                    text=True,
                )
                merge_in(json.loads(acl_out))

        # 3. qqxpee dicts
        for fn in ["common.json", "menu_nav.json", "page_agents.json", "page_main.json", "page_mcp_knowledge.json", "page_settings.json"]:
            rel = f"qqxpee/{fn}"
            if rel in ok_files:
                merge_in(json.load(open(os.path.join(td, rel), encoding="utf-8")))

        merge_in(EXTRA_LOCAL)

        # Write super_dict_zh_cn.json atomically
        tmp_dict = existing_dict_path + ".tmp"
        with open(tmp_dict, "w", encoding="utf-8") as f:
            json.dump(merged, f, ensure_ascii=False, indent=2)
        os.replace(tmp_dict, existing_dict_path)
        print(f"[Merge] 词典合并完成：共 {len(merged):,} 条有效词条", flush=True)

        # 4. Safely update preload_runtime_zh_cn.js if fetched & clean
        if "qqxpee/preload_runtime.js" in ok_files:
            pre_src = open(os.path.join(td, "qqxpee/preload_runtime.js"), encoding="utf-8").read()
            if FORBIDDEN_RUNTIME_RE.search(pre_src):
                print("  ⚠ preload_runtime.js 安全检查发现敏感调用，保留本地引擎", flush=True)
            elif "DICT_PLACEHOLDER" in pre_src and "__USE_TW_PLACEHOLDER__" in pre_src:
                old_sel = '[data-testid="file-title-name"],'
                new_sel = '[data-testid="file-title-name"], [role="treeitem"], [data-testid="breadcrumb-segment"],'
                if old_sel in pre_src and '[role="treeitem"]' not in pre_src:
                    pre_src = pre_src.replace(old_sel, new_sel)
                toggle_prefix = """/* __ANTIGRAVITY_ZH_CN_V2_START__ */
;(function() {
  const _ZH_KEY = 'antigravity_zh_cn_enabled';
  let _zhEnabled = true;
  try { _zhEnabled = globalThis.localStorage?.getItem(_ZH_KEY) !== 'false'; } catch {}
  try {
    const _em = typeof electron_1 !== 'undefined' ? electron_1 : (typeof require === 'function' ? require('electron') : null);
    if (_em && _em.ipcRenderer && !_em.ipcRenderer._agZhToggleBound) {
      _em.ipcRenderer._agZhToggleBound = true;
      _em.ipcRenderer.on('antigravity-i18n:set-enabled', (_ev, flag) => {
        const next = Boolean(flag);
        try { globalThis.localStorage?.setItem(_ZH_KEY, next ? 'true' : 'false'); } catch {}
        if (!next) {
          try { globalThis.location?.reload(); } catch {}
        } else if (typeof globalThis.__agCnRuntimeStart === 'function') {
          try { globalThis.__agCnRuntimeStart(); } catch {}
        } else {
          try { globalThis.location?.reload(); } catch {}
        }
      });
    }
  } catch {}
  if (!_zhEnabled) return;
"""
                toggle_suffix = "\n})();\n/* __ANTIGRAVITY_ZH_CN_V2_END__ */\n"
                out_pre = os.path.join(out_dir, "preload_runtime_zh_cn.js")
                tmp_pre = out_pre + ".tmp"
                with open(tmp_pre, "w", encoding="utf-8") as f:
                    f.write(toggle_prefix + pre_src + toggle_suffix)
                os.replace(tmp_pre, out_pre)
                print("  ✓ 已更新 preload_runtime_zh_cn.js（已通过安全扫描）", flush=True)

        # 5. Safely update main_patches_zh_cn.js if fetched & menu anchor intact
        if "qqxpee/main_patches.js" in ok_files:
            mp_src = open(os.path.join(td, "qqxpee/main_patches.js"), encoding="utf-8").read()
            menu_anchor = "    translateMenu(menu.items);"
            if menu_anchor in mp_src:
                menu_toggle_snippet = """    try {
        const _viewItem = menu.items?.find((it) => it && (it.label === 'View' || it._origCleanLabel === 'View' || it.label === '视图'));
        if (_viewItem && _viewItem.submenu && !_viewItem.submenu.items?.some((x) => x.id === 'antigravity-zh-cn-toggle')) {
            _viewItem.submenu.append(new electron_1.MenuItem({ type: 'separator' }));
            _viewItem.submenu.append(new electron_1.MenuItem({
                id: 'antigravity-zh-cn-toggle',
                label: '界面汉化（简体中文）',
                type: 'checkbox',
                checked: true,
                click: (mi) => {
                    for (const wc of electron_1.webContents.getAllWebContents()) {
                        try { wc.send('antigravity-i18n:set-enabled', Boolean(mi.checked)); } catch {}
                    }
                },
            }));
        }
    } catch {}
    translateMenu(menu.items);"""
                mp_src = mp_src.replace(menu_anchor, menu_toggle_snippet, 1)
                out_mp = os.path.join(out_dir, "main_patches_zh_cn.js")
                tmp_mp = out_mp + ".tmp"
                with open(tmp_mp, "w", encoding="utf-8") as f:
                    f.write(mp_src)
                os.replace(tmp_mp, out_mp)
                print("  ✓ 已更新 main_patches_zh_cn.js", flush=True)

        # Write sync metadata
        meta = {
            "lastSync": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
            "dictCount": len(merged),
            "syncedFiles": len(ok_files),
        }
        with open(os.path.join(out_dir, "sync_meta.json"), "w", encoding="utf-8") as f:
            json.dump(meta, f, ensure_ascii=False, indent=2)

        print(f"✅ 词典同步完成！共 {len(merged):,} 条词条，可立即点击「一键汉化」。", flush=True)


if __name__ == "__main__":
    main()
