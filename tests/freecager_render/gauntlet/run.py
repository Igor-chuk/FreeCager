"""Reproducible external FreeCager Gauntlet. Use the same runner on both builds."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]


def sha(path):
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def write(path, data):
    with path.open("x") as stream:
        json.dump(data, stream, indent=2, sort_keys=True)


def quantiles(series):
    data = sorted(x for x in series if x is not None)
    if not data:
        return None
    return {f"p{p}": data[math.ceil(p * len(data) / 100) - 1] for p in (50, 95)} | {"n": len(data)}


def join(row, event, planar):
    row.update(gpu_frame_ms=None, gpu_viewports_ms=None, mirror_updates=None, gpu_mirror_ms=None)
    if not event:
        row["timestamp_error"] = "missing delayed timestamp set"
        return
    row["timestamp_set"] = event
    marks = event["marks"]
    times = {key: t for key, t, _ in marks}

    def delta(start, end):
        if start in times and end in times and times[end] >= times[start] > 0:
            return (times[end] - times[start]) / 1e6
        return None

    row["gpu_frame_ms"] = delta("Frame Begin", "Frame End")
    row["gpu_viewports_ms"] = delta("> Render Viewports", "< Render Viewports")
    row["gpu_main_ms"] = delta("vp_begin_main", "vp_end_main")
    if row["gpu_frame_ms"] in (None, 0):
        row["timestamp_error"] = "full frame timestamp pair unavailable"
        row["gpu_frame_ms"] = None
    if planar and "vp_begin_main" in times and "vp_end_main" in times:
        row["mirror_updates"] = sum(name == "vp_end_mirror" for name, *_ in marks)
        row["gpu_mirror_ms"] = delta("vp_begin_mirror", "vp_end_mirror")
    for marker, _, _ in marks:
        if marker.endswith("/before_build"):
            prefix = marker[:-len("before_build")]
            for key, start, end in [("build", "before_build", "after_build"), ("trace", "before_trace", "after_trace"),
                                    ("filter", "after_edges", "after_filter"), ("compose", "after_filter", "after_compose")]:
                row[f"gpu_{key}_ms"] = delta(prefix + start, prefix + end)
    # GI may run concurrently. Keep the combined region explicitly labelled.
    row["shadow_intervals"] = [[label, (marks[i+1][1]-gpu)/1e6] for i,(label,gpu,_) in enumerate(marks[:-1])
                               if "Shadows" in label and label.startswith("Render ") and marks[i+1][1]>=gpu>0]


def run(args):
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    engine = Path(shutil.which(str(args.engine)) or args.engine).resolve()
    src = args.source.resolve()
    poses = list(range(args.clip)) if args.clip else [0, 180, 360, 540, 690]
    if args.capture:
        args.frames = len(poses)
    cfg = {k: v for k,v in vars(args).items() if not isinstance(v, Path)}
    cfg.update(poses=poses, seed=7450, engine_sha256=sha(engine), kernel=platform.platform(),
               host_cpu=platform.processor(), source_sha=subprocess.check_output(
                   ["git", "-C", src, "rev-parse", "HEAD"], text=True).strip())
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        ignore = shutil.ignore_patterns(".godot", "*.uid", "__pycache__", "addons")
        shutil.copytree(src/"tools/editor_mcp/examples/studio", path, dirs_exist_ok=True, ignore=ignore)
        shutil.copytree(src/"tools/editor_mcp/addons", path/"addons", ignore=ignore)
        shutil.copy(HERE/"probe.gd", path)
        scene = path/"main.tscn"
        scene.write_text(scene.read_text().replace('res://main.gd','res://probe.gd'))
        proj = path/"project.godot"
        w,h = map(int,args.size.split("x"))
        proj.write_text(proj.read_text().replace("=1280",f"={w}").replace("=720",f"={h}")+
                        f'\ncage/studio/play_status=false\ncage/optimization/profile=-1\ncage/studio/trace_side={args.trace_side}\n')
        cfg["sources"] = {str(f.relative_to(path)):sha(f) for f in sorted(path.rglob("*")) if f.is_file()}
        cfg["runner_sha256"] = sha(__file__)
        method = ["--rendering-method","gl_compatibility"] if args.compat else ["--rendering-method","forward_plus","--rendering-driver","vulkan"]
        if args.gpu_index is not None: method.extend(["--gpu-index",str(args.gpu_index)])
        options = ["--clean","--still"]
        if args.scene.startswith("W"): options.append("--quay")
        if args.scene.startswith("M"): options.append("--bench")
        if args.no_mirror: options.append("--quay-no-mirror")
        if args.max_water: options.append("--quay-water-max")
        if args.software: options.append("--allow-software-lab")
        if args.compute: options.append("--cage-force-compute-rt")
        if args.profile: options.append("--cage-rt-profile")
        if args.secondary_lights: options.append("--cage-secondary-lights")
        if args.extended: options.append("--cage-extended-rt")
        if args.stable_history: options.append("--cage-stable-history")
        if args.cells: options.append("--cage-forest-cells")
        if args.v2: options.append("--cage-snapshot-v2")
        cmd = [str(engine), "--path", tmp, "--audio-driver","Dummy","--fixed-fps","60","--disable-vsync",
               "--resolution",args.size,*method,"--gpu-profile","--",*options]
        cfg["args"] = cmd[3:]
        write(out/"run.json", cfg)
        start = time.monotonic()
        rss = []
        with (out/"run.log").open("w") as log:
            with subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, env=dict(os.environ, GAUNTLET=str(out))) as proc:
                while proc.poll() is None:
                    if "SCRIPT ERROR:" in (out/"run.log").read_text()[-4096:]:
                        proc.kill()
                        break
                    try:
                        data = Path(f"/proc/{proc.pid}/status").read_text()
                        rss.append(int(data.split("VmRSS:")[1].split()[0]))
                    except (OSError, IndexError):
                        pass
                    if time.monotonic()-start > args.timeout:
                        proc.kill()
                        raise RuntimeError(f"timeout, see {out}/run.log")
                    time.sleep(.1)
        log = (out/"run.log").read_text()
        if proc.returncode or "SCRIPT ERROR:" in log or not (out/"events.json").exists():
            raise RuntimeError(log[-2200:])
        event = json.loads((out/"events.json").read_text())
        timing = {t["source"]:t for t in event["timings"]}
        rows = event["samples"]
        with (out/"frames.jsonl").open("x") as f:
            for row in rows:
                join(row,timing.get(row["source"]),args.scene.startswith("W"))
                print(json.dumps(row,separators=(",",":")),file=f)
        measured = [r for r in rows if not r["warmup"]]
        assert len(measured)==args.frames
        if args.capture: assert all((out/f"{i:04d}.png").is_file() for i in poses)
        if args.final_samples:
            state = json.loads((out/"final.json").read_text())
            if not state["done"] or state["backend"] != "offline_cpu":
                raise RuntimeError("incomplete Final render")
        (out/"events.json").unlink()
        metrics = {} if args.capture else {name:quantiles(r.get(name) for r in measured)
            for name in ["step_us","process_to_post_us","interval_us","gpu_frame_ms","gpu_viewports_ms",
                         "gpu_main_ms","gpu_mirror_ms","gpu_build_ms","gpu_trace_ms","gpu_filter_ms","gpu_compose_ms","video_bytes_reported"]}
        if not args.capture:
            for name in ("traversal","signature","snapshot","publish","total","prepare","cpu_bvh","record_dispatches"):
                metrics[name+"_us"] = quantiles(r["runtime"].get("coverage",{}).get("main_us",{}).get(
                    name,r["runtime"].get("render_us",{}).get(name)) for r in measured)
        report = {"metrics":metrics,"rss_peak_sample_kib":max(rss,default=None),"frames":args.frames,
                  "mirror_updates":sum(r["mirror_updates"] for r in measured) if all(r["mirror_updates"] is not None for r in measured) else None,
                  "backend":sorted(set(r["runtime"].get("backend","unknown") for r in measured)),
                  "runtime":measured[-1]["runtime"],"sha256":{n:sha(out/n) for n in ["run.json","manifest.json","frames.jsonl"]}}
        write(out/"summary.json",report)
        print(out,report["backend"],"mirror updates",report["mirror_updates"])
        if args.expect and (len(report["backend"])!=1 or report["backend"][0]!=args.expect):
            raise RuntimeError("unexpected backend")
        if args.expect_updates is not None and report["mirror_updates"]!=args.expect_updates:
            raise RuntimeError("unexpected mirror update count")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("engine",type=Path)
    p.add_argument("out",type=Path)
    p.add_argument("--source",type=Path,default=ROOT)
    p.add_argument("--scene",choices=["F","Fturn","F25","M","M32","M256","W","W64"],required=True)
    p.add_argument("--mode",choices=["off","auto","rt","pt"],default="off")
    p.add_argument("--size",default="1920x1080")
    p.add_argument("--build-name", required=True)
    p.add_argument("--expect")
    p.add_argument("--final-samples",type=int,default=0)
    p.add_argument("--final-pose",type=int,default=180)
    p.add_argument("--final-size",default="192x108")
    p.add_argument("--gpu-index",type=int,default=None)
    p.add_argument("--require-device",default="")
    for name,value in [("warmup",240),("frames",720),("clip",0),("timeout",7200),("trace-side",0),("expect-updates",None)]:
        p.add_argument("--"+name,type=int,default=value)
    for name in ["no-mirror","max-water","capture","compat","compute","profile","v2","cells","secondary-lights","stable-history","extended","software","fixture-only"]:
        p.add_argument("--"+name,action="store_true")
    args = p.parse_args()
    if (args.extended or args.secondary_lights or args.stable_history) and not args.v2:
        p.error("secondary lights and stable history require --v2")
    if args.cells and (not args.scene.startswith("F") or (args.scene=="F25" and args.mode!="off")):
        p.error("cell partitioning is a forest experiment, F25 split is raster only")
    if args.final_samples:
        if not args.capture or args.clip or args.final_pose not in (0,180,360,540,690):
            p.error("Final requires a still capture and a recorded pose")
    if args.clip: args.capture=True
    if args.frames<1 or args.warmup<0 or args.clip<0: p.error("invalid sample range")
    run(args)
