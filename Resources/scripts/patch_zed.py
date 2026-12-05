#!/usr/bin/env python3
"""
Zed 简体中文汉化注入 / 还原工具

原理：Zed 是 Rust + GPUI 原生应用，界面文字全部经 CoreText 排版。本脚本：
  1. 按版本备份官方原版可执行文件、Info.plist 与 _CodeSignature；
  2. 从备份的原版可执行文件出发，在 Mach-O 头部追加一条 LC_LOAD_WEAK_DYLIB，
     加载 Contents/Frameworks/libzedzh.dylib（弱引用：即使 dylib 缺失 Zed 也能照常启动）；
  3. 写入词典 Contents/Resources/zed_zh_cn.json 与 zh-Hans.lproj（让系统自带菜单项 / 面板显示中文）；
  4. 保留原有 entitlements 完成本地 ad-hoc 重签名并严格校验。
还原时原样拷回备份文件并删除注入文件，恢复 Zed 官方签名（codesign --verify --deep --strict）。
"""

import argparse
import json
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile

DYLIB_NAME = "libzedzh.dylib"
DYLIB_LOAD_PATH = f"@executable_path/../Frameworks/{DYLIB_NAME}"
DICT_NAME = "zed_zh_cn.json"
LPROJ_NAME = "zh-Hans.lproj"
BUNDLE_ID_PREFIX = "dev.zed.Zed"

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
LC_SEGMENT_64 = 0x19
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_LOAD_DYLIB = 0x0C


def log(msg: str) -> None:
    print(msg, flush=True)


# ---------------------------------------------------------------------------
# Mach-O 处理
# ---------------------------------------------------------------------------

def _slices(data: bytes) -> list[int]:
    """返回所有 64 位 Mach-O 切片在文件中的偏移。"""
    magic_be = struct.unpack(">I", data[:4])[0]
    if magic_be in (FAT_MAGIC, FAT_MAGIC_64):
        nfat = struct.unpack(">I", data[4:8])[0]
        offs = []
        for i in range(nfat):
            if magic_be == FAT_MAGIC:
                _, _, off, _, _ = struct.unpack(">iiIII", data[8 + i * 20: 8 + (i + 1) * 20])
            else:
                _, _, off, _, _, _ = struct.unpack(">iiQQII", data[8 + i * 32: 8 + (i + 1) * 32])
            offs.append(off)
        return offs
    if struct.unpack("<I", data[:4])[0] == MH_MAGIC_64:
        return [0]
    raise RuntimeError("不是受支持的 64 位 Mach-O 可执行文件")


def _load_dylib_names(data: bytes | bytearray, base: int) -> list[str]:
    _, _, _, _, ncmds, _, _, _ = struct.unpack("<IiiIIIII", data[base: base + 32])
    off = base + 32
    names = []
    for _ in range(ncmds):
        cmd, size = struct.unpack("<II", data[off: off + 8])
        if cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB):
            name_off = struct.unpack("<I", data[off + 8: off + 12])[0]
            names.append(bytes(data[off + name_off: off + size]).split(b"\0", 1)[0].decode(errors="replace"))
        off += size
    return names


def macho_has_injection(path: str) -> bool:
    with open(path, "rb") as f:
        data = f.read(4 * 1024 * 1024)
    try:
        return any(DYLIB_LOAD_PATH in _load_dylib_names(data, base) for base in _slices(data) if base < len(data))
    except Exception:
        return False


def insert_weak_dylib(path: str, dylib_path: str = DYLIB_LOAD_PATH) -> None:
    """在每个切片的 load commands 末尾追加 LC_LOAD_WEAK_DYLIB（利用头部预留空白，不移动任何段）。"""
    with open(path, "rb") as f:
        data = bytearray(f.read())

    name = dylib_path.encode() + b"\0"
    cmdsize = (24 + len(name) + 7) & ~7
    cmd = struct.pack("<IIIIII", LC_LOAD_WEAK_DYLIB, cmdsize, 24, 2, 0x10000, 0x10000) + name
    cmd = cmd.ljust(cmdsize, b"\0")

    for base in _slices(bytes(data[:4096])):
        magic, cpu, sub, ftype, ncmds, sizeofcmds, flags, _ = struct.unpack("<IiiIIIII", data[base: base + 32])
        if magic != MH_MAGIC_64:
            raise RuntimeError("仅支持 64 位 Mach-O 切片")
        if dylib_path in _load_dylib_names(data, base):
            continue

        # 找到第一个有文件内容的 section，计算头部剩余空间
        off = base + 32
        first_section = None
        for _ in range(ncmds):
            c, size = struct.unpack("<II", data[off: off + 8])
            if c == LC_SEGMENT_64:
                nsects = struct.unpack("<I", data[off + 64: off + 68])[0]
                for s in range(nsects):
                    so = off + 72 + s * 80
                    sect_off = struct.unpack("<I", data[so + 48: so + 52])[0]
                    if sect_off and (first_section is None or sect_off < first_section):
                        first_section = sect_off
            off += size
        header_end = 32 + sizeofcmds
        if first_section is None or first_section - header_end < cmdsize:
            raise RuntimeError(f"Mach-O 头部剩余空间不足（需要 {cmdsize} 字节）")
        insert_at = base + header_end
        if any(data[insert_at: insert_at + cmdsize]):
            raise RuntimeError("Mach-O 头部预留区域非空，已中止以免破坏可执行文件")

        data[insert_at: insert_at + cmdsize] = cmd
        struct.pack_into("<II", data, base + 16, ncmds + 1, sizeofcmds + cmdsize)

    with open(path, "wb") as f:
        f.write(data)


# ---------------------------------------------------------------------------
# Bundle / 签名
# ---------------------------------------------------------------------------

def read_bundle_info(app_path: str) -> tuple[dict, str, str]:
    plist_path = os.path.join(app_path, "Contents", "Info.plist")
    if not os.path.isfile(plist_path):
        raise SystemExit(f"❌ 未找到 {plist_path}，请确认选择的是 Zed.app")
    with open(plist_path, "rb") as f:
        pl = plistlib.load(f)
    bundle_id = str(pl.get("CFBundleIdentifier", ""))
    if not bundle_id.startswith(BUNDLE_ID_PREFIX):
        raise SystemExit(f"❌ {app_path} 不是 Zed（Bundle ID: {bundle_id or '未知'}）")
    exe_name = str(pl.get("CFBundleExecutable", "zed"))
    version = str(pl.get("CFBundleShortVersionString", "unknown"))
    return pl, exe_name, version


def run(cmd: list[str], err_title: str) -> subprocess.CompletedProcess:
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"{err_title}:\n{res.stderr.strip() or res.stdout.strip()}")
    return res


def extract_entitlements(binary_path: str, out_path: str) -> bool:
    res = subprocess.run(["codesign", "-d", "--entitlements", ":-", binary_path], capture_output=True)
    if res.returncode != 0 or not res.stdout.strip():
        return False
    with open(out_path, "wb") as f:
        f.write(res.stdout)
    return True


def atomic_copy(src: str, dst: str) -> None:
    """复制到同目录临时文件后原子替换：避免直接覆写正在运行的可执行文件导致其被系统终止。"""
    tmp = dst + ".zedzh-tmp"
    shutil.copy2(src, tmp)
    os.replace(tmp, dst)


def backup_dir_for(backup_root: str, version: str) -> str:
    return os.path.join(backup_root, "zed", version)


def ensure_backup(app_path: str, exe_name: str, version: str, backup_root: str) -> str:
    ver_dir = backup_dir_for(backup_root, version)
    exe_orig = os.path.join(ver_dir, f"{exe_name}.orig")
    if os.path.isfile(exe_orig):
        log(f"[备份] 使用已有 Zed {version} 官方原版备份 ({ver_dir})")
        return ver_dir

    exe_path = os.path.join(app_path, "Contents", "MacOS", exe_name)
    if macho_has_injection(exe_path):
        raise SystemExit(f"❌ 当前 Zed {version} 已被注入但找不到原版备份，请重新安装官方 Zed 后再注入。")
    run(["codesign", "--verify", "--strict", app_path], "官方原版签名校验失败，已中止备份")

    os.makedirs(ver_dir, exist_ok=True)
    tmp_exe = exe_orig + ".partial"
    shutil.copy2(exe_path, tmp_exe)
    shutil.copy2(os.path.join(app_path, "Contents", "Info.plist"), os.path.join(ver_dir, "Info.plist.orig"))
    sig_orig = os.path.join(ver_dir, "_CodeSignature.orig")
    if os.path.exists(sig_orig):
        shutil.rmtree(sig_orig)
    shutil.copytree(os.path.join(app_path, "Contents", "_CodeSignature"), sig_orig)
    os.replace(tmp_exe, exe_orig)  # 可执行文件最后落盘，作为备份完整的标志
    log(f"[备份] 已保存 Zed {version} 官方原版备份至 {ver_dir}")
    return ver_dir


def load_dictionary(dict_path: str) -> dict:
    if not os.path.isfile(dict_path):
        raise SystemExit(f"❌ 未找到 Zed 词典: {dict_path}")
    with open(dict_path, encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, dict) or not data:
        raise SystemExit("❌ Zed 词典格式无效（应为非空的 {\"English\": \"中文\"} 对象）")
    return {k: v for k, v in data.items() if isinstance(k, str) and isinstance(v, str) and k and v}


def remove_injected_files(app_path: str) -> None:
    for p in (
        os.path.join(app_path, "Contents", "Frameworks", DYLIB_NAME),
        os.path.join(app_path, "Contents", "Resources", DICT_NAME),
    ):
        if os.path.lexists(p):
            os.remove(p)
    lproj = os.path.join(app_path, "Contents", "Resources", LPROJ_NAME)
    if os.path.isdir(lproj):
        shutil.rmtree(lproj)


# ---------------------------------------------------------------------------
# 注入 / 还原 / 状态
# ---------------------------------------------------------------------------

def do_inject(app_path: str, backup_root: str, scripts_dir: str, dylib_src: str) -> None:
    _, exe_name, version = read_bundle_info(app_path)
    exe_path = os.path.join(app_path, "Contents", "MacOS", exe_name)
    if not os.path.isfile(dylib_src):
        raise SystemExit(f"❌ 未找到注入库: {dylib_src}")
    dictionary = load_dictionary(os.path.join(scripts_dir, "zed_dict_zh_cn.json"))
    log(f"[词典] 已加载 {len(dictionary):,} 条 Zed 词条")

    ver_dir = ensure_backup(app_path, exe_name, version, backup_root)
    exe_orig = os.path.join(ver_dir, f"{exe_name}.orig")

    with tempfile.TemporaryDirectory() as td:
        ent_path = os.path.join(td, "entitlements.plist")
        has_ent = extract_entitlements(exe_orig, ent_path)

        # 1. 从原版可执行文件生成注入版
        staged_exe = os.path.join(td, exe_name)
        shutil.copy2(exe_orig, staged_exe)
        insert_weak_dylib(staged_exe)
        if not macho_has_injection(staged_exe):
            raise RuntimeError("Mach-O 注入校验失败")
        log(f"[注入] 已向 {exe_name} 写入 LC_LOAD_WEAK_DYLIB → {DYLIB_LOAD_PATH}")

        # 2. 注入库（先签名再放入 Frameworks）
        staged_dylib = os.path.join(td, DYLIB_NAME)
        shutil.copy2(dylib_src, staged_dylib)
        run(["codesign", "--force", "--sign", "-", staged_dylib], "注入库签名失败")

        # 3. 落盘到 Zed.app
        frameworks = os.path.join(app_path, "Contents", "Frameworks")
        resources = os.path.join(app_path, "Contents", "Resources")
        os.makedirs(frameworks, exist_ok=True)
        atomic_copy(staged_dylib, os.path.join(frameworks, DYLIB_NAME))

        dict_tmp = os.path.join(resources, DICT_NAME + ".tmp")
        with open(dict_tmp, "w", encoding="utf-8") as f:
            json.dump(dictionary, f, ensure_ascii=False, separators=(",", ":"))
        os.replace(dict_tmp, os.path.join(resources, DICT_NAME))

        lproj = os.path.join(resources, LPROJ_NAME)
        os.makedirs(lproj, exist_ok=True)
        with open(os.path.join(lproj, "InfoPlist.strings"), "w", encoding="utf-8") as f:
            f.write('"CFBundleDisplayName" = "Zed";\n')

        atomic_copy(staged_exe, exe_path)
        log("[注入] 已写入注入库、词典与 zh-Hans 本地化资源")

        # 4. 保留原有 entitlements 重签名
        sign_cmd = ["codesign", "--force", "--sign", "-"]
        if has_ent:
            sign_cmd += ["--entitlements", ent_path]
        run(sign_cmd + [app_path], "codesign 签名失败")
        run(["codesign", "--verify", "--strict", app_path], "codesign 验证失败")
        log("[签名] 已完成本地重签名（保留原有权限声明）并校验通过")

    log(f"✅ Zed {version} 简体中文汉化注入成功！")


def do_restore(app_path: str, backup_root: str) -> None:
    _, exe_name, version = read_bundle_info(app_path)
    ver_dir = backup_dir_for(backup_root, version)
    exe_orig = os.path.join(ver_dir, f"{exe_name}.orig")
    if not os.path.isfile(exe_orig):
        raise SystemExit(f"❌ 未找到 Zed {version} 的原版备份 ({ver_dir})")

    log(f"[还原] 正在恢复 Zed {version} 官方原版...")
    atomic_copy(exe_orig, os.path.join(app_path, "Contents", "MacOS", exe_name))
    atomic_copy(os.path.join(ver_dir, "Info.plist.orig"), os.path.join(app_path, "Contents", "Info.plist"))
    dst_sig = os.path.join(app_path, "Contents", "_CodeSignature")
    if os.path.exists(dst_sig):
        shutil.rmtree(dst_sig)
    shutil.copytree(os.path.join(ver_dir, "_CodeSignature.orig"), dst_sig)
    remove_injected_files(app_path)

    run(["codesign", "--verify", "--deep", "--strict", app_path], "还原后签名验证失败")
    log(f"✅ 已无损还原 {app_path} ({version}) 为 Zed 官方签名原版！")


def inspect_status(app_path: str, backup_root: str) -> dict:
    _, exe_name, version = read_bundle_info(app_path)
    exe_path = os.path.join(app_path, "Contents", "MacOS", exe_name)
    return {
        "version": version,
        "isLocalized": macho_has_injection(exe_path)
        and os.path.isfile(os.path.join(app_path, "Contents", "Frameworks", DYLIB_NAME)),
        "hasBackup": os.path.isfile(os.path.join(backup_dir_for(backup_root, version), f"{exe_name}.orig")),
    }


def main() -> None:
    here = os.path.dirname(os.path.abspath(__file__))
    parser = argparse.ArgumentParser(description="Zed 简体中文汉化注入 / 还原")
    parser.add_argument("--target", default="/Applications/Zed.app")
    parser.add_argument("--backup-dir", default=os.path.expanduser("~/.gemini/antigravity/localization-backup"))
    parser.add_argument("--scripts-dir", default=here)
    parser.add_argument("--dylib", default=None, help="libzedzh.dylib 路径（默认取 scripts-dir 内）")
    parser.add_argument("--restore", action="store_true")
    parser.add_argument("--status", action="store_true")
    args = parser.parse_args()

    app_path = os.path.abspath(args.target)
    scripts_dir = os.path.abspath(args.scripts_dir)
    dylib = os.path.abspath(args.dylib) if args.dylib else os.path.join(scripts_dir, DYLIB_NAME)

    try:
        if args.status:
            print(json.dumps(inspect_status(app_path, args.backup_dir), ensure_ascii=False))
        elif args.restore:
            do_restore(app_path, args.backup_dir)
        else:
            do_inject(app_path, args.backup_dir, scripts_dir, dylib)
    except PermissionError as e:
        raise SystemExit(f"❌ 没有写入权限：{e}。请在「系统设置 → 隐私与安全性 → App 管理」中授权本助手。")
    except RuntimeError as e:
        raise SystemExit(f"❌ {e}")


if __name__ == "__main__":
    main()
