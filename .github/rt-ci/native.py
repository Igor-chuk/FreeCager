"""Compile a pinned checkout and smoke-test its packaged contents, not a graphics driver."""
import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
OS = os.environ["FC_PLATFORM"]
ARCH = os.environ["FC_ARCH"]
CI_TARGETS = {("windows", "x86_64"), ("macos", "arm64"), ("macos", "x86_64"), ("linuxbsd", "x86_64")}
if (OS, ARCH) not in CI_TARGETS:
    raise SystemExit("Unknown native target")
if platform.machine().lower().replace("amd64", "x86_64") != ARCH:
    raise SystemExit("Runner architecture does not match target")

def run(*args, expected=None, timeout=None):
    args = [str(x) for x in args]
    print("+", subprocess.list2cmdline(args), flush=True)
    if expected is None:
        subprocess.run(args, cwd=ROOT, timeout=timeout, check=True)
        return
    result = subprocess.run(args, cwd=ROOT, timeout=timeout, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, check=False)
    output = result.stdout.decode("utf-8", "replace")
    print(output, end="", flush=True)
    if result.returncode or expected not in output or "SCRIPT ERROR:" in output:
        raise SystemExit(f"Smoke check failed ({result.returncode}): {expected}")

def build():
    common = [f"platform={OS}", f"arch={ARCH}", "dev_build=no", "optimize=speed",
              "debug_symbols=no", "lto=none", "progress=no", "accesskit=no",
              f"-j{int(os.environ['FC_JOBS'])}"]
    if OS == "windows":
        common += ["msvc_version=14.3", "d3d12=no", "use_static_cpp=yes"]
    if OS == "macos":
        common += ["production=yes", "angle=no", "vulkan=no",
                   "metal=yes" if ARCH == "arm64" else "metal=no"]
    for target in ("editor", "template_release"):
        run(sys.executable, "-m", "SCons", *common, f"target={target}")

def test():
    dist_version_file = ROOT / "FREECAGER_VERSION"
    dist_version = dist_version_file.read_text(encoding="utf-8").strip() if dist_version_file.is_file() else "4.7.2"
    binary_dir = ROOT / "bin"
    out = ROOT / "rt-platform-output"
    out.mkdir(exist_ok=True)
    digest_path = out / "SHA256SUMS.txt"
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    if revision != os.environ.get("GITHUB_SHA", revision):
        raise SystemExit("Wrong source commit")
    fixture = ROOT / "tests/freecager_render/rt_runtime"
    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        if OS == "linuxbsd":
            for key, name in (("XDG_CONFIG_HOME", "config"), ("XDG_DATA_HOME", "data"),
                              ("XDG_CACHE_HOME", "cache")):
                os.environ[key] = str(work / name)
        dist = work / "binaries"
        dist.mkdir()
        exes = {}
        for target in ("editor", "template_release"):
            base = f"godot.{OS}.{target}.{ARCH}"
            if OS == "windows":
                gui = shutil.copy2(binary_dir / f"{base}.exe", dist)
                exe = shutil.copy2(binary_dir / f"{base}.console.exe", dist)
                # PE x86_64 confirmation for both executables in the native artifact.
                for path in (gui, exe):
                    with open(path, "rb") as f:
                        if f.read(2) != b"MZ":
                            raise SystemExit("Missing MZ")
                        f.seek(60)
                        f.seek(int.from_bytes(f.read(4), "little"))
                        if f.read(6) != b"PE\0\0\x64\x86":
                            raise SystemExit("Wrong PE architecture")
            else:
                exe = shutil.copy2(binary_dir / base, dist)
                if OS == "macos":
                    run("lipo", exe, "-verify_arch", ARCH, timeout=30)
                    run("codesign", "--force", "--sign", "-", "--timestamp=none", exe, timeout=30)
                    run("codesign", "--verify", "--strict", exe, timeout=30)
            exes[target] = exe
            run(exe, "--headless", "--version", expected=dist_version, timeout=60)
        project = work / "fixture"
        shutil.copytree(fixture, project, ignore=shutil.ignore_patterns(".godot", "export_presets.cfg"))
        name = {"windows": "Windows Desktop", "macos": "macOS", "linuxbsd": "Linux"}[OS]
        (project / "export_presets.cfg").write_text(
            f'[preset.0]\nname="Platform Smoke"\nplatform="{name}"\nrunnable=true\n'
            'export_filter="all_resources"\ninclude_filter=""\nexclude_filter=""\n\n'
            f'[preset.0.options]\nbinary_format/architecture="{ARCH}"\n', encoding="utf-8"
        )
        (project / "ci_smoke.gd").write_text(
            'extends Node\n'
            'func _ready() -> void:\n'
            '\tif OS.get_environment("CAGE_HEADLESS_PACK_SMOKE") != "1":\n\t\treturn\n'
            '\tvar scene := load("res://main.tscn") as PackedScene\n'
            f'\tif Engine.get_version_info().get("distribution_version", "{dist_version}") != "{dist_version}":\n'
            '\t\tget_tree().quit(22)\n\t\treturn\n'
            '\tif scene == null or not Engine.has_singleton("CageGraphicsSettings") or not ClassDB.class_exists("CagePathTracer3D"):\n'
            '\t\tget_tree().quit(21)\n\t\treturn\n'
            '\tprint("FREECAGER_RT_PACK_SMOKE_OK")\n\tget_tree().quit(0)\n', encoding="utf-8"
        )
        with (project / "project.godot").open("a", encoding="utf-8") as file:
            file.write('\n[autoload]\nCagePackSmoke="*res://ci_smoke.gd"\n')
        # The visual probe also checks concrete pixels and intentionally rejects
        # headless mode. Do not start it during this independent pack smoke.
        with (project / "probe.gd").open(encoding="utf-8") as file:
            probe = file.read()
        (project / "probe.gd").write_text(probe.replace(
            "func _ready() -> void:\n", 'func _ready() -> void:\n\tif OS.get_environment("CAGE_HEADLESS_PACK_SMOKE") == "1":\n\t\treturn\n', 1
        ), encoding="utf-8")
        editor = exes["editor"]
        run(editor, "--headless", "--path", project, "--editor", "--import", timeout=180)
        os.environ["CAGE_HEADLESS_PACK_SMOKE"] = "1"
        run(editor, "--headless", "--path", project,
            expected="FREECAGER_RT_PACK_SMOKE_OK", timeout=60)
        pack = dist / f"godot.{OS}.template_release.{ARCH}.pck"
        run(editor, "--headless", "--path", project, "--export-pack", "Platform Smoke", pack, timeout=180)
        if not pack.is_file() or pack.stat().st_size == 0:
            raise SystemExit("No exported project pack")
        shutil.rmtree(project)
        run(exes["template_release"], "--headless",
            expected="FREECAGER_RT_PACK_SMOKE_OK", timeout=60)
        del os.environ["CAGE_HEADLESS_PACK_SMOKE"]
        shutil.copy2(fixture / "README.md", dist / "GPU-FIXTURE.md")
        shutil.copy2(ROOT / "LICENSE.txt", dist)
        shutil.copy2(ROOT / "COPYRIGHT.txt", dist)
        (dist / "BUILD.txt").write_text(
            f"Version: {dist_version}\nSource: {revision}\nTarget: {OS} {ARCH}\nNative headless pack smoke: PASS\n"
            "Physical GPU rendering was not tested by this job. These are CI artifacts, not a release.\n",
            encoding="utf-8"
        )
        # tar preserves execute bits and Mach-O signatures.
        bundle = Path(shutil.make_archive(str(out / f"FreeCager-RT-{OS}-{ARCH}"), "gztar", root_dir=dist))
        with bundle.open("rb") as file:
            digest_path.write_text(f"{hashlib.file_digest(file, 'sha256').hexdigest()}  {bundle.name}\n")

if __name__ == "__main__":
    {"build": build, "test": test}[sys.argv[1]]()
