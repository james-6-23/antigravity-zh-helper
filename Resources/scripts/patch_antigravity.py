#!/usr/bin/env python3
"""
Antigravity 2.x macOS Simplified Chinese (zh-CN) Localization Patcher (V2.1).

Supports:
- --target /Applications/Antigravity.app
- --backup-dir ~/.gemini/antigravity/localization-backup
- --scripts-dir <dir containing apply_js_patches.js, super_dict_zh_cn.json, ...>
- --node-bin <path to node executable, or falls back to ELECTRON_RUN_AS_NODE>
- --restore  (restores exact pristine Google-signed backup for current version)
- --status   (outputs JSON status of target app & backups for GUI helper)
"""

import argparse
import hashlib
import json
import os
import plistlib
import shutil
import struct
import subprocess
import tempfile

BLOCK_SIZE = 4 * 1024 * 1024
PATCH_MARKERS = (
    "__ANTIGRAVITY_ZH_CN_V2_START__",
    "__ANTIGRAVITY_ZH_CN_PATCH_V1__",
)


def resolve_node_runner(node_bin: str | None, app_path: str) -> tuple[list[str], dict]:
    env = os.environ.copy()
    candidates = []
    if node_bin:
        candidates.append(node_bin)
    found = shutil.which("node")
    if found:
        candidates.append(found)
    candidates.extend([
        "/opt/homebrew/bin/node",
        "/usr/local/bin/node",
    ])
    home = os.path.expanduser("~")
    nvm_dir = os.path.join(home, ".nvm", "versions", "node")
    if os.path.isdir(nvm_dir):
        for ver in sorted(os.listdir(nvm_dir), reverse=True):
            candidates.append(os.path.join(nvm_dir, ver, "bin", "node"))
    for c in candidates:
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return [c], env

    # Zero-dependency fallback: Electron binary with ELECTRON_RUN_AS_NODE=1
    electron_bin = os.path.join(app_path, "Contents", "MacOS", "Antigravity")
    if os.path.isfile(electron_bin) and os.access(electron_bin, os.X_OK):
        env["ELECTRON_RUN_AS_NODE"] = "1"
        return [electron_bin], env
    raise RuntimeError("未找到 Node.js 运行环境，且无法回退至 Electron 运行时。")


def compute_asar_integrity(data: bytes) -> dict:
    full_hash = hashlib.sha256(data).hexdigest()
    blocks = []
    if len(data) == 0:
        blocks.append(hashlib.sha256(b"").hexdigest())
    else:
        for off in range(0, len(data), BLOCK_SIZE):
            blocks.append(hashlib.sha256(data[off:off + BLOCK_SIZE]).hexdigest())
    return {
        "algorithm": "SHA256",
        "hash": full_hash,
        "blockSize": BLOCK_SIZE,
        "blocks": blocks,
    }


def inspect_app_status(app_path: str, backup_root: str, scripts_dir: str) -> dict:
    plist_path = os.path.join(app_path, "Contents", "Info.plist")
    asar_path = os.path.join(app_path, "Contents", "Resources", "app.asar")
    exists = os.path.exists(plist_path) and os.path.exists(asar_path)

    version = "未知"
    is_localized = False
    is_adhoc = False
    team_id = ""
    signature_ok = False
    has_backup = False
    backup_versions = []
    dict_count = 0
    last_sync = ""
    is_running = False

    if os.path.isdir(backup_root):
        for entry in sorted(os.listdir(backup_root), reverse=True):
            if os.path.isfile(os.path.join(backup_root, entry, "app.asar.orig")):
                backup_versions.append(entry)

    dict_file = os.path.join(scripts_dir, "super_dict_zh_cn.json")
    if os.path.isfile(dict_file):
        try:
            dict_count = len(json.load(open(dict_file, encoding="utf-8")))
        except Exception:
            pass
    meta_file = os.path.join(scripts_dir, "sync_meta.json")
    if os.path.isfile(meta_file):
        try:
            last_sync = json.load(open(meta_file, encoding="utf-8")).get("lastSync", "")
        except Exception:
            pass

    if exists:
        try:
            with open(plist_path, "rb") as f:
                pl = plistlib.load(f)
            version = str(pl.get("CFBundleShortVersionString", "未知"))
        except Exception:
            pass

        has_backup = os.path.isfile(os.path.join(backup_root, version, "app.asar.orig"))

        # Check preload.js in app.asar for patch marker
        try:
            with open(asar_path, "rb") as f:
                p0, p1, p2, p3 = struct.unpack("<IIII", f.read(16))
                header = json.loads(f.read(p3).decode("utf-8"))
                base = 8 + p1
                node = header["files"]["dist"]["files"]["preload.js"]
                f.seek(base + int(node["offset"]))
                preload_bytes = f.read(int(node["size"]))
                preload_str = preload_bytes.decode("utf-8", errors="ignore")
                is_localized = any(m in preload_str for m in PATCH_MARKERS)
        except Exception:
            pass

        # Check codesign status
        try:
            cs = subprocess.run(["codesign", "-dv", app_path], capture_output=True, text=True)
            info = cs.stderr + "\n" + cs.stdout
            is_adhoc = "Signature=adhoc" in info
            for line in info.splitlines():
                if line.startswith("TeamIdentifier="):
                    team_id = line.split("=", 1)[1].strip()
            ver = subprocess.run(["codesign", "--verify", "--strict", app_path], capture_output=True, text=True)
            signature_ok = ver.returncode == 0
        except Exception:
            pass

        # Check running state
        try:
            exec_path = os.path.join(app_path, "Contents", "MacOS", "Antigravity")
            pg = subprocess.run(["pgrep", "-f", exec_path], capture_output=True, text=True)
            is_running = pg.returncode == 0
        except Exception:
            pass

    return {
        "exists": exists,
        "appPath": app_path,
        "version": version,
        "isLocalized": is_localized,
        "isAdhoc": is_adhoc,
        "teamId": team_id,
        "signatureOk": signature_ok,
        "hasBackup": has_backup,
        "backupVersions": backup_versions,
        "dictCount": dict_count,
        "lastSync": last_sync,
        "isRunning": is_running,
    }


def extract_asar_files(asar_path: str, rel_paths: list[str], dest_dir: str) -> list[str]:
    extracted = []
    with open(asar_path, "rb") as f:
        p0, p1, p2, p3 = struct.unpack("<IIII", f.read(16))
        if p0 != 4:
            raise RuntimeError(f"Unexpected ASAR pickle prefix: {p0}")
        header = json.loads(f.read(p3).decode("utf-8"))
        base = 8 + p1

        for rp in rel_paths:
            node = header
            ok = True
            for part in rp.split("/"):
                files = node.get("files") if isinstance(node, dict) else None
                if not files or part not in files:
                    ok = False
                    break
                node = files[part]
            if not ok or node.get("unpacked") or "offset" not in node:
                continue
            f.seek(base + int(node["offset"]))
            data = f.read(int(node["size"]))
            out_path = os.path.join(dest_dir, rp)
            os.makedirs(os.path.dirname(out_path), exist_ok=True)
            with open(out_path, "wb") as wf:
                wf.write(data)
            extracted.append(rp)
    return extracted


def repack_asar_from_overrides(orig_asar_path: str, out_asar_path: str, overrides: dict[str, bytes]) -> str:
    with open(orig_asar_path, "rb") as f:
        p0, p1, p2, p3 = struct.unpack("<IIII", f.read(16))
        if p0 != 4:
            raise RuntimeError(f"Unexpected ASAR pickle prefix: {p0}")
        header = json.loads(f.read(p3).decode("utf-8"))
        orig_base = 8 + p1

        packed_chunks = []
        current_offset = 0
        applied = set()

        def rebuild_node(node: dict, prefix: str = ""):
            nonlocal current_offset
            files = node.get("files")
            if files is None:
                return
            for name, entry in files.items():
                rel_path = f"{prefix}/{name}" if prefix else name
                if "files" in entry:
                    rebuild_node(entry, rel_path)
                elif entry.get("unpacked") or "link" in entry:
                    continue
                else:
                    if rel_path in overrides:
                        new_bytes = overrides[rel_path]
                        applied.add(rel_path)
                    else:
                        f.seek(orig_base + int(entry["offset"]))
                        new_bytes = f.read(int(entry["size"]))

                    entry["size"] = len(new_bytes)
                    entry["offset"] = str(current_offset)
                    if "integrity" in entry:
                        entry["integrity"] = compute_asar_integrity(new_bytes)
                    packed_chunks.append(new_bytes)
                    current_offset += len(new_bytes)

        rebuild_node(header)

    missing = set(overrides.keys()) - applied
    if missing:
        raise RuntimeError(f"ASAR 中未找到目标文件: {missing}")

    new_header_bytes = json.dumps(header, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    new_header_hash = hashlib.sha256(new_header_bytes).hexdigest()

    pad_len = (4 - (len(new_header_bytes) % 4)) % 4
    aligned_str_len = len(new_header_bytes) + pad_len
    new_p3 = len(new_header_bytes)
    new_p2 = 4 + aligned_str_len
    new_p1 = 4 + new_p2
    new_p0 = 4

    tmp_out = out_asar_path + ".tmp"
    with open(tmp_out, "wb") as out:
        out.write(struct.pack("<IIII", new_p0, new_p1, new_p2, new_p3))
        out.write(new_header_bytes)
        if pad_len:
            out.write(b"\x00" * pad_len)
        for chunk in packed_chunks:
            out.write(chunk)
    os.replace(tmp_out, out_asar_path)
    return new_header_hash


def verify_patched_js_syntax(asar_path: str, rel_paths: list[str], node_cmd: list[str], node_env: dict) -> None:
    with open(asar_path, "rb") as f:
        p0, p1, p2, p3 = struct.unpack("<IIII", f.read(16))
        header = json.loads(f.read(p3).decode("utf-8"))
        base = 8 + p1

        with tempfile.TemporaryDirectory() as td:
            for rp in rel_paths:
                node = header
                for part in rp.split("/"):
                    node = node["files"][part]
                f.seek(base + int(node["offset"]))
                content = f.read(int(node["size"]))
                if "integrity" in node:
                    actual_hash = hashlib.sha256(content).hexdigest()
                    if actual_hash != node["integrity"]["hash"]:
                        raise RuntimeError(f"ASAR 完整性校验不匹配: {rp}")
                tmp_js = os.path.join(td, rp.replace("/", "_"))
                with open(tmp_js, "wb") as jf:
                    jf.write(content)
                res = subprocess.run(node_cmd + ["--check", tmp_js], env=node_env, capture_output=True, text=True)
                if res.returncode != 0:
                    raise RuntimeError(f"JS 语法校验失败 ({rp}):\n{res.stderr}")


def update_info_plist_asar_hash(plist_path: str, new_hash: str) -> None:
    with open(plist_path, "rb") as f:
        pl = plistlib.load(f)
    integrity = pl.get("ElectronAsarIntegrity", {})
    if "Resources/app.asar" in integrity:
        integrity["Resources/app.asar"]["hash"] = new_hash
        pl["ElectronAsarIntegrity"] = integrity
        tmp = plist_path + ".tmp"
        with open(tmp, "wb") as f:
            plistlib.dump(pl, f, fmt=plistlib.FMT_XML)
        os.replace(tmp, plist_path)


def resign_top_level_bundle_adhoc(app_path: str) -> None:
    with tempfile.TemporaryDirectory() as td:
        ent_path = os.path.join(td, "entitlements.plist")
        res = subprocess.run(["codesign", "-d", "--entitlements", ":-", app_path], capture_output=True)
        if res.returncode != 0 or not res.stdout.strip():
            raise RuntimeError(f"提取 entitlements 失败: {res.stderr.decode(errors='replace')}")
        with open(ent_path, "wb") as ef:
            ef.write(res.stdout)

        res2 = subprocess.run(
            ["codesign", "--force", "--sign", "-", "--entitlements", ent_path, app_path],
            capture_output=True,
            text=True,
        )
        if res2.returncode != 0:
            raise RuntimeError(f"codesign 签名失败:\n{res2.stderr}")

        res3 = subprocess.run(["codesign", "--verify", "--strict", app_path], capture_output=True, text=True)
        if res3.returncode != 0:
            raise RuntimeError(f"codesign 验证失败:\n{res3.stderr}")


def create_backup_and_restore_script(app_path: str, backup_root: str) -> tuple[str, str]:
    plist_path = os.path.join(app_path, "Contents", "Info.plist")
    with open(plist_path, "rb") as f:
        pl = plistlib.load(f)
    version = str(pl.get("CFBundleShortVersionString", "unknown"))

    ver_dir = os.path.join(backup_root, version)
    os.makedirs(ver_dir, exist_ok=True)

    asar_orig = os.path.join(ver_dir, "app.asar.orig")
    plist_orig = os.path.join(ver_dir, "Info.plist.orig")
    exec_orig = os.path.join(ver_dir, "Antigravity.orig")
    sig_orig = os.path.join(ver_dir, "_CodeSignature.orig")

    if not os.path.exists(asar_orig):
        shutil.copy2(os.path.join(app_path, "Contents", "Resources", "app.asar"), asar_orig)
        shutil.copy2(plist_path, plist_orig)
        shutil.copy2(os.path.join(app_path, "Contents", "MacOS", "Antigravity"), exec_orig)
        if os.path.exists(sig_orig):
            shutil.rmtree(sig_orig)
        shutil.copytree(os.path.join(app_path, "Contents", "_CodeSignature"), sig_orig)
        print(f"[备份] 已保存 {version} 官方原版备份至 {ver_dir}", flush=True)
    else:
        print(f"[备份] 使用已有 {version} 官方原版备份 ({ver_dir})", flush=True)

    restore_sh = os.path.join(backup_root, "restore.sh")
    with open(restore_sh, "w", encoding="utf-8") as rf:
        rf.write(f"""#!/usr/bin/env bash
set -euo pipefail
APP="${{1:-{app_path}}}"
BAK="{ver_dir}"
echo "正在恢复 Antigravity ({version}) 官方原版至 $APP ..."
cp -f "$BAK/app.asar.orig" "$APP/Contents/Resources/app.asar"
cp -f "$BAK/Info.plist.orig" "$APP/Contents/Info.plist"
cp -f "$BAK/Antigravity.orig" "$APP/Contents/MacOS/Antigravity"
rm -rf "$APP/Contents/_CodeSignature"
cp -R "$BAK/_CodeSignature.orig" "$APP/Contents/_CodeSignature"
codesign --verify --deep --strict "$APP"
echo "✅ 已无损还原官方 Google 签名原版！"
""")
    os.chmod(restore_sh, 0o755)
    return ver_dir, version


def do_restore(app_path: str, backup_root: str) -> None:
    plist_path = os.path.join(app_path, "Contents", "Info.plist")
    with open(plist_path, "rb") as f:
        pl = plistlib.load(f)
    version = str(pl.get("CFBundleShortVersionString", "unknown"))
    ver_dir = os.path.join(backup_root, version)

    asar_orig = os.path.join(ver_dir, "app.asar.orig")
    plist_orig = os.path.join(ver_dir, "Info.plist.orig")
    exec_orig = os.path.join(ver_dir, "Antigravity.orig")
    sig_orig = os.path.join(ver_dir, "_CodeSignature.orig")

    if not os.path.isfile(asar_orig):
        raise SystemExit(f"❌ 未找到版本 {version} 的原版备份目录 ({ver_dir})。")

    print(f"[还原] 正在恢复 Antigravity {version} 官方 Google 签名原版...", flush=True)
    shutil.copy2(asar_orig, os.path.join(app_path, "Contents", "Resources", "app.asar"))
    shutil.copy2(plist_orig, plist_path)
    shutil.copy2(exec_orig, os.path.join(app_path, "Contents", "MacOS", "Antigravity"))
    dst_sig = os.path.join(app_path, "Contents", "_CodeSignature")
    if os.path.exists(dst_sig):
        shutil.rmtree(dst_sig)
    shutil.copytree(sig_orig, dst_sig)

    res = subprocess.run(["codesign", "--verify", "--deep", "--strict", app_path], capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"还原后签名验证失败:\n{res.stderr}")
    print(f"✅ 已无损还原 {app_path} ({version}) 为官方 Google 签名原版！", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--target", default="/Applications/Antigravity.app")
    parser.add_argument("--backup-dir", default=os.path.expanduser("~/.gemini/antigravity/localization-backup"))
    parser.add_argument("--scripts-dir", default=os.path.dirname(os.path.abspath(__file__)))
    parser.add_argument("--node-bin", default=None)
    parser.add_argument("--no-resign", action="store_true")
    parser.add_argument("--restore", action="store_true")
    parser.add_argument("--status", action="store_true")
    args = parser.parse_args()

    app_path = os.path.abspath(args.target)
    scripts_dir = os.path.abspath(args.scripts_dir)

    if args.status:
        print(json.dumps(inspect_app_status(app_path, args.backup_dir, scripts_dir), ensure_ascii=False))
        return

    if args.restore:
        do_restore(app_path, args.backup_dir)
        return

    asar_path = os.path.join(app_path, "Contents", "Resources", "app.asar")
    plist_path = os.path.join(app_path, "Contents", "Info.plist")
    apply_js = os.path.join(scripts_dir, "apply_js_patches.js")

    if not os.path.exists(asar_path):
        raise SystemExit(f"❌ 未找到目标文件: {asar_path}")

    node_cmd, node_env = resolve_node_runner(args.node_bin, app_path)
    ver_dir, version = create_backup_and_restore_script(app_path, args.backup_dir)
    source_asar = os.path.join(ver_dir, "app.asar.orig")

    targets = json.loads(subprocess.check_output(node_cmd + [apply_js, "--list-targets"], env=node_env, text=True))
    with tempfile.TemporaryDirectory() as td:
        work_dir = os.path.join(td, "files")
        os.makedirs(work_dir, exist_ok=True)
        extracted = extract_asar_files(source_asar, targets, work_dir)
        print(f"[提取] 已从 {version} 原版 ASAR 提取 {len(extracted)}/{len(targets)} 个目标模块", flush=True)

        res = subprocess.run(
            node_cmd + [apply_js, "--patch-dir", work_dir],
            env=node_env,
            capture_output=True,
            text=True,
            check=True,
        )
        summary = json.loads(res.stdout)
        modified = summary["modified"]
        print(f"[注入] 已完成 {len(modified)} 个模块中文注入", flush=True)

        overrides = {}
        for rel in modified:
            with open(os.path.join(work_dir, rel), "rb") as rf:
                overrides[rel] = rf.read()

        staged_asar = os.path.join(td, "app.asar")
        new_hash = repack_asar_from_overrides(source_asar, staged_asar, overrides)
        print(f"[校验] 正在校验全部 {len(modified)} 个模块 JS 语法与 SHA-256 块哈希...", flush=True)
        verify_patched_js_syntax(staged_asar, modified, node_cmd, node_env)
        print(f"[校验] 全部通过！新 ASAR Header SHA-256: {new_hash[:16]}...", flush=True)

        tmp_dest = asar_path + ".new"
        shutil.copy2(staged_asar, tmp_dest)
        os.replace(tmp_dest, asar_path)

    update_info_plist_asar_hash(plist_path, new_hash)
    print("[配置] 已更新 Info.plist ElectronAsarIntegrity 哈希", flush=True)

    if not args.no_resign:
        resign_top_level_bundle_adhoc(app_path)
        print("[签名] 已完成顶层本地重签名（完整保留原有权限声明）并校验通过", flush=True)

    print(f"✅ Antigravity {version} 中文汉化注入成功！", flush=True)


if __name__ == "__main__":
    main()
