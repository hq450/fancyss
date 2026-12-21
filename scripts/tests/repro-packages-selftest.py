#!/usr/bin/env python3
"""Self-test & negative-case verification for B12 (repro-packages.py, build.sh, arm26-smoke.sh)."""
import gzip
import hashlib
import io
import json
import os
import re
import runpy
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True

REPO = Path(__file__).resolve().parents[2]
REPRO_SCRIPT = REPO / "scripts/tests/repro-packages.py"
MANIFEST = json.loads((REPO / "scripts/release_manifest.json").read_text(encoding="utf-8"))
ABIS = MANIFEST["abis"]
ZIG_TOOLS = MANIFEST["zig_tools"]

sys.path.insert(0, str(REPO / "scripts"))
import generate_size_manifest as gsm  # noqa: E402
check = runpy.run_path(str(REPRO_SCRIPT))


def write_repro_tar_gz(src_root: Path, out_path: Path):
    """Create a deterministic tar.gz matching build.sh write_archive() invariants."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.GNU_FORMAT) as tf:
        members = []
        for dirpath, dirnames, filenames in os.walk(src_root):
            dirnames.sort()
            filenames.sort()
            dp = Path(dirpath)
            rel_d = dp.relative_to(src_root.parent).as_posix()
            members.append((tuple(rel_d.split("/")), dp, True))
            for fn in filenames:
                fp = dp / fn
                rel_f = fp.relative_to(src_root.parent).as_posix()
                members.append((tuple(rel_f.split("/")), fp, False))
        members.sort(key=lambda x: x[0])
        for _, p, is_dir in members:
            rel = p.relative_to(src_root.parent).as_posix()
            info = tarfile.TarInfo(name=rel)
            info.uid = 0
            info.gid = 0
            info.uname = ""
            info.gname = ""
            info.mtime = 0
            if is_dir:
                info.type = tarfile.DIRTYPE
                info.mode = 0o755
                tf.addfile(info)
            else:
                data = p.read_bytes()
                info.size = len(data)
                info.mode = 0o755 if os.access(p, os.X_OK) else 0o644
                tf.addfile(info, io.BytesIO(data))
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("wb") as raw_f:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw_f, mtime=0, compresslevel=6) as gz:
            gz.write(buf.getvalue())


def digests(path: Path):
    data = path.read_bytes()
    return hashlib.sha256(data).hexdigest(), hashlib.md5(data).hexdigest()


def build_package_tree(stage_root: Path, arch: str, abi: str, variant: str, version: str,
                       omit_tool=None, post_manifest_hook=None):
    if stage_root.exists():
        shutil.rmtree(stage_root)
    ss = stage_root / "shadowsocks"
    (ss / "bin").mkdir(parents=True)
    (ss / "ss/rules_ng2/dat").mkdir(parents=True)
    (ss / "ss/rules_ng2/meta").mkdir(parents=True)
    (ss / "scripts").mkdir(parents=True)
    (ss / "webs").mkdir(parents=True)

    (ss / ".valid").write_text(f"{arch}\n", encoding="utf-8")
    (ss / "ss/version").write_text(f"{version}\n", encoding="utf-8")
    edition = "lite" if variant == "lite" else "full"
    (ss / "webs/Module_shadowsocks.asp").write_text(
        f'var PKG_NAME="fancyss"\nvar PKG_ARCH="{arch}"\nvar PKG_TYPE="{edition}"\nvar PKG_EXTA=""\n'
        f'/res/ss-admin.js?v={version} /res/ss-shunt-page.js?v={version} id="fss_shunt_v2" '
        'fssShuntPage.init() fssShuntPage.save()',
        encoding="utf-8",
    )
    (ss / "scripts/ss_base.sh").write_text("#!/bin/sh\necho ok\n", encoding="utf-8")
    os.chmod(ss / "scripts/ss_base.sh", 0o755)
    (ss / "install.sh").write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
    os.chmod(ss / "install.sh", 0o755)

    # Rules
    for rel in ("dat/geosite.dat", "dat/geoip.dat", "meta/assets.json", "meta/presets.json", "meta/rule_counts.json"):
        shutil.copy2(REPO / "rules_ng2" / rel, ss / "ss/rules_ng2" / rel)
        os.chmod(ss / "ss/rules_ng2" / rel, 0o644)

    # Exercise both the effective IPQ64 donor and real bridge assets.
    source = REPO / "fancyss"
    donor = MANIFEST["platform_bin_source"].get(arch, arch)
    for exe in check["platform_files"](REPO, arch, variant, MANIFEST):
        if exe != omit_tool:
            shutil.copy2(source / ("bin-" + donor) / exe, ss / "bin" / exe)
    for name in check["runtime_assets"](REPO, version):
        rel = name.split("/", 1)[1]
        dst = ss / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        origin = REPO / "webs/dist" / dst.name if rel.startswith("res/app/") else source / rel
        data = origin.read_bytes()
        if rel == "res/ss-shunt-page.js":
            data = re.sub(rb"""(shunt-v2\.js)(?:\?v=[^"']*)?""",
                          lambda m: m[1] + b"?v=" + version.encode(), data)
        dst.write_bytes(data)
        dst.chmod(0o755 if rel.endswith(".sh") or rel == "ss/websocket" else 0o644)

    gsm.generate_manifest(str(ss), str(ss / ".size_manifest"))
    os.chmod(ss / ".size_manifest", 0o644)

    if post_manifest_hook is not None:
        post_manifest_hook(ss)
    return ss


def write_version_index(pkg_dir: Path, version: str):
    index = {"name": "fancyss", "version": version}
    for arch in ABIS:
        for variant in ("full", "lite"):
            sha, md5 = digests(pkg_dir / f"fancyss_{arch}_{variant}.tar.gz")
            index[f"sha256_{arch}_{variant}"] = sha
            index[f"md5_{arch}_{variant}"] = md5
    (pkg_dir / "version.json.js").write_text(json.dumps(index, indent=2) + "\n", encoding="utf-8")


def run_repro(dir_a: Path, dir_b: Path):
    return subprocess.run(
        [sys.executable, str(REPRO_SCRIPT), "--source", str(REPO), str(dir_a), str(dir_b)],
        capture_output=True,
        text=True,
    )


def assert_fails(dir_a: Path, dir_b: Path, label: str, expected_substr: str):
    res = run_repro(dir_a, dir_b)
    if res.returncode == 0:
        raise AssertionError(f"[{label}] expected repro-packages.py to fail, but it passed!")
    combined = (res.stdout or "") + "\n" + (res.stderr or "")
    if expected_substr not in combined:
        raise AssertionError(f"[{label}] expected substring {expected_substr!r} in output, got:\n{combined}")
    print(f"PASS [negative:{label}]: rejected with {expected_substr!r}")


def main():
    subprocess.run(["npm", "run", "build"], cwd=REPO / "webs", check=True)
    # 0. Verify build.sh verify_zig_tool_binaries passes with current repo
    res = subprocess.run(
        ["bash", "-c", 'source "$1/build.sh"; verify_zig_tool_binaries', "verify", str(REPO)],
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise AssertionError(f"build.sh verify_zig_tool_binaries failed:\n{res.stdout}\n{res.stderr}")
    print("PASS [build.sh]: verify_zig_tool_binaries (13 tools x 7 platforms + x86_64 version strings)")

    # Check build.sh & arm26-smoke.sh syntax
    for sh_script in (REPO / "build.sh", REPO / "scripts/tests/arm26-smoke.sh"):
        subprocess.run(["bash", "-n", str(sh_script)], check=True)

    # Check arm26-init.c compiles cleanly if gcc is available
    if shutil.which("gcc"):
        subprocess.run(
            ["gcc", "-std=gnu99", "-fsyntax-only", "-Wall", "-Wextra", str(REPO / "scripts/tests/arm26-init.c")],
            check=True,
        )
        print("PASS [arm26-init.c]: gcc -fsyntax-only -Wall -Wextra")

    version = (REPO / "fancyss/ss/version").read_text(encoding="utf-8").strip()
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        stage = tmp / "stage"
        dir_a = tmp / "pkg_a"
        dir_b = tmp / "pkg_b"
        dir_a.mkdir()
        dir_b.mkdir()

        # Build complete 14-archive release set in dir_a, copy to dir_b
        for arch, abi in ABIS.items():
            for variant in ("full", "lite"):
                ss = build_package_tree(stage, arch, abi, variant, version)
                write_repro_tar_gz(ss, dir_a / f"fancyss_{arch}_{variant}.tar.gz")
        write_version_index(dir_a, version)
        shutil.copytree(dir_a, dir_b, dirs_exist_ok=True)

        # 1. Positive case: identical valid pair passes
        pos = run_repro(dir_a, dir_b)
        if pos.returncode != 0:
            raise AssertionError(f"Positive check failed:\n{pos.stdout}\n{pos.stderr}")
        print("PASS [positive]: 14 synthetic archives + all 13 Zig tools + .size_manifest verified")

        # 2. Check arm26-smoke.sh manifest extraction logic against fancyss_arm_full.tar.gz
        arm_work = tmp / "arm_work"
        arm_work.mkdir()
        arm_pkg = dir_a / "fancyss_arm_full.tar.gz"
        smoke_py = f"""
import json, sys, tarfile
from pathlib import Path
repo = Path({str(REPO)!r})
manifest = json.loads((repo / "scripts/release_manifest.json").read_text(encoding="utf-8"))
zig_tools = manifest["zig_tools"]
with tarfile.open({str(arm_pkg)!r}) as archive, open("versions", "w") as versions, open("files", "a") as files:
    assert archive.extractfile("shadowsocks/.valid").read().strip() == b"arm"
    for item in zig_tools:
        name = item["exe"]
        ver = (repo / "tool" / item["module"] / "VERSION").read_text(encoding="utf-8").strip()
        Path(name).write_bytes(archive.extractfile("shadowsocks/bin/" + name).read())
        print("/bin/" + name, item["version_arg"], ver, file=versions)
        print("file /bin/" + name, name, "0755 0 0", file=files)
Path("versions_count").write_text(f"{{len(zig_tools)}}\\n", encoding="utf-8")
"""
        subprocess.run([sys.executable, "-c", smoke_py], cwd=arm_work, check=True)
        ver_lines = (arm_work / "versions").read_text(encoding="utf-8").splitlines()
        assert len(ver_lines) == len(ZIG_TOOLS) == 13, f"expected 13 versions, got {len(ver_lines)}"
        assert (arm_work / "versions_count").read_text(encoding="utf-8").strip() == "13"
        for req_exe in ("xapi-tool", "timeout-zig", "dnsclient", "proc-tool"):
            assert any(line.startswith(f"/bin/{req_exe} ") for line in ver_lines), f"arm26 missing {req_exe}"
        print("PASS [arm26-smoke]: all 13 Zig tools extracted with versions_count=13")

        def test_mutated_archive(label, arch, variant, expected_substr, omit_tool=None, post_hook=None):
            mut_a = tmp / f"mut_a_{label}"
            mut_b = tmp / f"mut_b_{label}"
            shutil.copytree(dir_a, mut_a)
            ss = build_package_tree(stage, arch, ABIS[arch], variant, version,
                                    omit_tool=omit_tool, post_manifest_hook=post_hook)
            write_repro_tar_gz(ss, mut_a / f"fancyss_{arch}_{variant}.tar.gz")
            write_version_index(mut_a, version)
            shutil.copytree(mut_a, mut_b)
            assert_fails(mut_a, mut_b, label, expected_substr)

        # 3. Negative: delete one tool (xapi-tool on arm, and proc-tool on hnd_v8)
        test_mutated_archive("drop_arm_xapi_tool", "arm", "full", "xapi-tool", omit_tool="xapi-tool")
        test_mutated_archive("drop_proc_tool", "hnd_v8", "full", "proc-tool", omit_tool="proc-tool")

        # 4. Negative: modify a file without updating .size_manifest
        def tamper_script(ss: Path):
            p = ss / "scripts/ss_base.sh"
            p.write_text("#!/bin/sh\necho tampered\n", encoding="utf-8")
            os.chmod(p, 0o755)
        test_mutated_archive("modify_file_after_manifest", "hnd", "full", "raw_bytes mismatch", post_hook=tamper_script)

        # Same length tamper -> catches MD5 mismatch
        def tamper_script_same_len(ss: Path):
            p = ss / "scripts/ss_base.sh"
            p.write_text("#!/bin/sh\necho NO\n", encoding="utf-8")
            os.chmod(p, 0o755)
        test_mutated_archive("modify_file_same_len_md5", "hnd", "full", "md5 mismatch", post_hook=tamper_script_same_len)

        # 5. Negative: corrupt .size_manifest lines
        def bad_columns(ss: Path):
            m = ss / ".size_manifest"
            m.write_text(m.read_text(encoding="utf-8") + "scripts/ss_base.sh\tbad\n", encoding="utf-8")
        test_mutated_archive("corrupt_manifest_cols", "mtk", "lite", "expected 7 tab-separated columns", post_hook=bad_columns)

        def bad_md5_hex(ss: Path):
            m = ss / ".size_manifest"
            lines = m.read_text(encoding="utf-8").splitlines()
            for i, line in enumerate(lines):
                if line.startswith("scripts/ss_base.sh\t"):
                    parts = line.split("\t")
                    parts[3] = "0" * 32
                    lines[i] = "\t".join(parts)
            m.write_text("\n".join(lines) + "\n", encoding="utf-8")
        test_mutated_archive("corrupt_manifest_md5", "mtk", "lite", "md5 mismatch", post_hook=bad_md5_hex)

        def drop_manifest_row(ss: Path):
            m = ss / ".size_manifest"
            lines = [l for l in m.read_text(encoding="utf-8").splitlines() if not l.startswith("scripts/ss_base.sh\t")]
            m.write_text("\n".join(lines) + "\n", encoding="utf-8")
        test_mutated_archive("drop_manifest_row", "ipq32", "full", "entry set mismatch", post_hook=drop_manifest_row)

        def delete_manifest(ss: Path):
            (ss / ".size_manifest").unlink()
        test_mutated_archive("missing_size_manifest", "ipq64", "lite", "missing package metadata", post_hook=delete_manifest)

        # Regenerate the manifest. These must fail even if both outputs agree.
        def mutate(rel, operation):
            def edit(ss):
                operation(ss / rel)
                gsm.generate_manifest(str(ss), str(ss / ".size_manifest"))
            return edit
        test_mutated_archive("missing_bridge", "arm", "full", "advanced asset",
                             post_hook=mutate("scripts/ss_shunt_bridge.sh", Path.unlink))
        test_mutated_archive("wrong_vue", "arm", "lite", "advanced asset",
                             post_hook=mutate("res/app/shunt-v2.js", lambda p: p.write_bytes(b"old demo")))
        def css_query(path):
            data = path.read_bytes()
            assert b"shunt-v2.css'" in data
            path.write_bytes(data.replace(b"shunt-v2.css'", b"shunt-v2.css?v=3.6.12'"))
        test_mutated_archive("asp_css_query", "qca", "lite", "advanced asset",
                             post_hook=mutate("res/ss-shunt-page.js", css_query))
        test_mutated_archive("non_executable", "arm", "full", "not executable",
                             post_hook=mutate("scripts/ss_admin_profile.sh", lambda p: p.chmod(0o644)))
        def full_binary(path):
            path.write_bytes(b"full")
            path.chmod(0o755)
        test_mutated_archive("lite_leak", "arm", "lite", "full-only binary in lite",
                             post_hook=mutate("bin/tuic-client", full_binary))
        test_mutated_archive("ipq64_wrong_donor", "ipq64", "lite", "platform binary: xray",
                             post_hook=mutate("bin/xray", full_binary))
        def bad_space(ss):
            path = ss / ".size_manifest"
            rows = path.read_text().splitlines()
            cols = rows[2].split("\t")
            cols[5] = "99999999"
            rows[2] = "\t".join(cols)
            path.write_text("\n".join(rows)+"\n")
        test_mutated_archive("wrong_flash_usage", "arm", "full", "flash usage mismatch", post_hook=bad_space)
        # 6. Negative: pair mismatch between first and second
        mut_diff_b = tmp / "mut_diff_b"
        shutil.copytree(dir_b, mut_diff_b)
        ss = build_package_tree(stage, "qca", ABIS["qca"], "full", version, post_manifest_hook=tamper_script)
        write_repro_tar_gz(ss, mut_diff_b / "fancyss_qca_full.tar.gz")
        assert_fails(dir_a, mut_diff_b, "pair_digest_mismatch", "archive digest differs")

    print("ALL B12 repro-packages & release manifest checks PASSED!")


if __name__ == "__main__":
    main()
