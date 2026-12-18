"""Generate or execute a physical Linux A/B-off/B-on matrix with the current runner."""
import argparse
import json
from pathlib import Path
import platform
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
RESTORED = "448837f17b56f4e8d5692a5abb3ae188de08f597"
BASELINE = "56f9d90442a769602dc3ebe92aae29ea85ab81f5"


def git(folder, *args):
    return subprocess.check_output(["git", "-C", folder, *args], text=True).strip()


def plan(args):
    for scene in args.scenes:
        for size in args.sizes:
            for path in args.paths:
                switches = ["--mode", "off"] if path == "off" else [
                    "--mode", "rt", "--expect", "cage_compute_scene_rt" if path == "compute" else "vulkan_scene_rt"]
                if path == "compute":
                    switches.append("--compute")
                if args.profile:
                    switches.append("--profile")
                # Separate image reads from timings, then interleave directions.
                for i in range(6):
                    folder = args.output / scene / size / path / ("capture" if not i else f"pair-{i}")
                    for version in (["A", "B-off", "B-on"] if not i or i % 2 else ["B-on", "B-off", "A"]):
                        engine = args.a if version == "A" else args.b
                        source = args.base if version == "A" and not args.arc_a770 else REPO
                        cmd = [sys.executable, HERE / "run.py", engine, folder / version, "--source", source,
                               "--scene", scene, "--size", size, "--warmup", "240", "--frames", "720",
                               "--build-name", args.build_name, *switches]
                        if args.arc_a770:
                            cmd.extend(["--require-device","A770","--gpu-index",str(args.gpu_index)])
                            if path != "off":
                                cmd.extend(["--v2","--secondary-lights","--stable-history"])
                                if version == "B-on":
                                    cmd.append("--extended")
                        elif version == "B-on":
                            cmd.append("--v2")
                        if i == 0:
                            cmd.append("--capture")
                        yield [str(x) for x in cmd]
                group = folder.parent
                for a, b in [("A", "B-off"), ("B-off", "B-on")]:
                    for capture in [True, False]:
                        pairs = [group / "capture"] if capture else [group / f"pair-{i}" for i in range(1, 6)]
                        inputs = [p / version for p in pairs for version in [a, b]]
                        yield [str(x) for x in [sys.executable, HERE / "compare.py", *inputs]]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("a", "b", "base", "output"):
        parser.add_argument(name, type=lambda s: Path(s).resolve())
    parser.add_argument("--scenes", nargs="+", default=["F", "M", "W"],
                        choices=["F", "Fturn", "F25", "M", "M32", "M256", "W", "W64"])
    parser.add_argument("--sizes", nargs="+", default=["1920x1080","2560x1440","3840x2160"])
    parser.add_argument("--paths", nargs="+", default=["off", "compute", "native"], choices=["off","compute","native"])
    parser.add_argument("--build-name", required=True)
    parser.add_argument("--profile", action="store_true")
    parser.add_argument("--arc-a770", action="store_true", help="Compare restored P1.4 with V2 control and extended coverage on a physical A770")
    parser.add_argument("--gpu-index",type=int,default=0)
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args()
    baseline = RESTORED if args.arc_a770 else BASELINE
    commands = list(plan(args))
    if not args.execute:
        print(json.dumps(commands, indent=2))
        return
    if git(args.base, "rev-parse", "HEAD") != baseline:
        parser.error("base must be a checkout of " + baseline)
    for checkout in [args.base, REPO]:
        if git(checkout, "status", "--porcelain", "--untracked-files=no"):
            parser.error(f"tracked changes in {checkout}")
    args.output.mkdir(parents=True, exist_ok=False)
    facts = {"platform": platform.platform(), "baseline": baseline,
             "candidate": git(REPO, "rev-parse", "HEAD"), "commands": commands}
    for cmd in [["vulkaninfo", "--summary"], ["lscpu"], ["lspci", "-nnk"]]:
        if shutil.which(cmd[0]):
            facts[cmd[0]] = subprocess.run(cmd, capture_output=True, text=True, timeout=60).stdout
    (args.output / "batch.json").write_text(json.dumps(facts, indent=2))
    for i, cmd in enumerate(commands):
        if cmd[1].endswith("compare.py"):
            with (args.output / f"comparison-{i:04d}.json").open("x") as stream:
                subprocess.run(cmd, stdout=stream, check=True)
        else:
            subprocess.run(cmd, check=True)
            out = Path(cmd[3])
            manifest = json.loads((out / "manifest.json").read_text())
            if not manifest["physical"]:
                raise RuntimeError(f"unqualified device at {out}")
            if "--v2" in cmd and "--expect" in cmd:
                status = json.loads((out / "summary.json").read_text())["runtime"]
                if status.get("snapshot_version") != 2 or not status.get("snapshot_v2", {}).get("records"):
                    raise RuntimeError(f"missing V2 geometry at {out}")


if __name__ == "__main__":
    main()
