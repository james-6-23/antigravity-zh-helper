#!/usr/bin/env python3
"""
开发辅助：从 Zed 源码（https://github.com/zed-industries/zed）提取界面候选字符串，
用于发现词典中尚未覆盖的新词条。

用法：
  git clone --depth 1 --branch v1.31.0 https://github.com/zed-industries/zed.git /tmp/zed-src
  python3 extract_zed_strings.py /tmp/zed-src --dict zed_dict_zh_cn.json --missing missing.json
"""

import argparse
import json
import os
import re

# 常见 GPUI / Zed UI 构造调用：其第一个字符串参数通常是用户可见文本
UI_CALL_RE = re.compile(
    r"""(?x)
    (?:Label|Headline|LoadingLabel|HighlightedLabel|ListHeader|ListSubHeader|Banner|Callout|Chip|
       Tooltip::text|Tooltip::for_action|Tooltip::with_meta|Tooltip::for_action_title|Tooltip::simple|
       MenuItem::action|MenuItem::submenu|Menu::new|MenuItem::os_action|
       \.tooltip_label|\.placeholder|set_placeholder_text|\.entry|\.toggleable_entry|\.header|\.label|\.title|
       \.description|\.message|\.prompt|\.custom_entry|\.action|\.child|SettingsPageItem|\.with_title|
       Button::new|ButtonLike::new|IconButton::new|ToggleButton::new|Switch::new|SwitchField::new|Checkbox::new|
       ConfiguredApiCard|SectionHeader|Modal|InputField::new|SingleLineInput::new|\.notification|
       show_toast|Toast::new|MessageNotification::new|prompt\(|\.with_tooltip|\.key|\.end_slot_text)
    \s*\(\s*(?:[^()"]*?,\s*)?"((?:[^"\\]|\\.)*)"
    """
)
LITERAL_RE = re.compile(r'"((?:[^"\\]|\\.){2,200})"')
TITLE_FIELD_RE = re.compile(r'\b(?:title|description|label|name|placeholder|tooltip)\s*:\s*"((?:[^"\\]|\\.)+)"')
# 出现这些标记的行通常是日志 / 错误 / 断言 / 序列化，不是界面文本
SKIP_LINE_RE = re.compile(
    r"(log::|anyhow!|bail!|\.context\(|with_context|panic!|unreachable!|\.expect\(|assert|eprintln!|println!|"
    r"debug_assert|#\[serde|#\[doc|actions!|ztracing|tracing::|telemetry::event!|^\s*//|^\s*///|KEY:|env::var|"
    r"\.arg\(|Command::new|todo!|dbg!|\btest\b)"
)


# 非 macOS 界面相关的 crate（Linux/Windows/Web 平台层、CLI、服务端、宏、评测等）
SKIP_CRATES = {
    "gpui_linux", "gpui_web", "gpui_windows", "windows_resources", "edit_prediction_cli", "sandbox",
    "crashes", "remote_server", "collab", "feature_flags_macros", "gpui_macros", "ui_macros", "eval",
    "eval_utils", "evals", "storybook", "component_preview", "sqlez", "sqlez_macros", "zlog", "ztracing",
    "http_client", "reqwest_client", "fs", "worktree", "rpc", "proto", "cloud_api_types", "file_content",
    "gpui_platform", "gpui_shared_string", "dap_adapters", "util", "util_macros", "docs_preprocessor",
    "schema_generator", "explorer_command_injector", "auto_update_helper", "cli", "vim", "inspector_ui",
}


def looks_like_ui(s: str) -> bool:
    if re.search(r"\{[^}]*[:#?][^}]*\}", s):  # {:?} / {:#x} 等调试格式
        return False
    if re.fullmatch(r"[A-Z][a-z]+(?:[A-Z][a-z0-9]+)+", s):  # CamelCase 类型名
        return False
    if re.search(r"(Opened|Clicked|Toggled|Changed|Dismissed|Submitted|Selected|Started|Completed|Accepted|Rejected)$", s) and " " in s and s.istitle():
        return False  # 遥测事件名
    if not re.search(r"[A-Za-z]{2,}", s):
        return False
    if re.fullmatch(r"[a-z0-9_.:/\-]+", s):  # 标识符 / 路径 / action 名
        return False
    if re.search(r"(https?://|::|\.rs\b|\.json\b|^\s*$|\\x|#\[)", s):
        return False
    if s[0].islower() and " " not in s:
        return False
    return True


def unescape(s: str) -> str:
    try:
        return json.loads(f'"{s}"')
    except Exception:
        return s


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("zed_src")
    ap.add_argument("--dict", default=None)
    ap.add_argument("--out", default="zed_ui_strings.json")
    ap.add_argument("--missing", default=None)
    args = ap.parse_args()

    found: dict[str, set[str]] = {}
    crates = os.path.join(args.zed_src, "crates")
    for root, dirs, files in os.walk(crates):
        dirs[:] = [d for d in dirs if d not in ("tests", "test", "benches", "examples", "fixtures", "test_data")]
        crate = os.path.relpath(root, crates).split(os.sep)[0]
        if crate in SKIP_CRATES or crate.endswith("_cli") or crate.startswith("eval"):
            continue
        for fn in files:
            if not fn.endswith(".rs") or fn.endswith("_tests.rs") or fn in ("tests.rs", "test.rs") or "test" in fn:
                continue
            path = os.path.join(root, fn)
            text = open(path, encoding="utf-8", errors="replace").read()
            # 去掉 #[cfg(test)] mod tests { ... } 之后的内容（粗略）
            cut = text.find("#[cfg(test)]\nmod tests")
            if cut > 0:
                text = text[:cut]
            rel = os.path.relpath(path, args.zed_src)
            for line in text.splitlines():
                if SKIP_LINE_RE.search(line):
                    continue
                for m in LITERAL_RE.finditer(line):
                    s = unescape(m.group(1))
                    if looks_like_ui(s) and (s[0].isupper() or " " in s.strip()) and s[:1].isalpha():
                        found.setdefault(s, set()).add(rel)
            for rx in (UI_CALL_RE, TITLE_FIELD_RE):
                for m in rx.finditer(text):
                    s = unescape(m.group(1))
                    if looks_like_ui(s):
                        found.setdefault(s, set()).add(rel)

    out = {k: sorted(v)[0] for k, v in sorted(found.items())}
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=1)
    print(f"提取到 {len(out):,} 条候选界面字符串 → {args.out}")

    if args.dict and args.missing:
        d = json.load(open(args.dict, encoding="utf-8"))
        missing = {k: v for k, v in out.items() if k not in d and k.rstrip("….:") not in d}
        with open(args.missing, "w", encoding="utf-8") as f:
            json.dump(missing, f, ensure_ascii=False, indent=1)
        print(f"词典未覆盖 {len(missing):,} 条 → {args.missing}")


if __name__ == "__main__":
    main()
