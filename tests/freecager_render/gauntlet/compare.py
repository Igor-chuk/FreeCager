"""Pair only matching inputs. Never turn a backend switch into a speedup."""
import argparse
import json
from pathlib import Path
import statistics

from run import sha


def read(folder):
    report = json.loads((folder / "summary.json").read_text())
    for name, digest in report["sha256"].items():
        if sha(folder/name) != digest:
            raise ValueError(f"{folder/name} was modified")
    config, manifest = (json.loads((folder/name).read_text()) for name in ("run.json","manifest.json"))
    frames = [json.loads(row) for row in (folder/"frames.jsonl").read_text().splitlines()]
    return report, config, manifest, [row for row in frames if not row["warmup"]]


def pair(a,b):
    first, ca, ma, ra = read(a)
    second, cb, mb, rb = read(b)
    for k in ("scene","size","mode","capture","warmup","frames","seed","build_name","no_mirror","max_water","trace_side","compute","profile","runner_sha256"):
        if ca[k] != cb[k]:raise ValueError(f"mismatched {k}")
    for k in ("adapter","driver","method","scene_sha256","viewport","projection","exposure","scale","msaa","counts","sun"):
        if ma[k] != mb[k]:raise ValueError(f"mismatched {k}")
    for k in ("final_samples","final_pose","final_size","require_device","gpu_index"):
        if ca.get(k)!=cb.get(k):raise ValueError(f"mismatched {k}")
    if ca["sources"]["probe.gd"] != cb["sources"]["probe.gd"]:
        raise ValueError("fixture changed")
    result = {"a":a.name,"b":b.name,"physical":ma["physical"] and mb["physical"],
              "backend_match":first["backend"]==second["backend"],"same_coverage":True,
              "mirror_updates":[first["mirror_updates"],second["mirror_updates"]],"pixels":[],"change_pct":{}}
    for l,r in zip(ra,rb,strict=True):
        if any(l[k]!=r[k] for k in ("pose","camera","fov")):raise ValueError("mismatched trajectory")
        for key in ("color","shadow"):
            if l[key][1:]!=r[key][1:]:result["same_coverage"]=False
        lc,rc=(row["runtime"].get("coverage",{}).get("snapshot",{}) for row in (l,r))
        if lc!=rc or l["runtime"].get("triangles")!=r["runtime"].get("triangles"):result["same_coverage"]=False
        a2,b2=(r0["runtime"].get("snapshot_v2",{}) for r0 in (l,r))
        for key in ("instances","records","expanded_triangles","skipped","reasons","proxy_bindings","deformed"):
            if a2.get(key,0)!=b2.get(key,0):result["same_coverage"]=False
        if ca["capture"]:
            from PIL import Image,ImageChops
            name = "%04d.png"%l["pose"]
            x,y = (Image.open(p/name).convert("RGB") for p in (a,b))
            if x.size!=y.size:raise ValueError("mismatched output")
            diff=ImageChops.difference(x,y)
            red,green,blue=diff.split()
            peak=ImageChops.lighter(red,ImageChops.lighter(green,blue))
            fraction=sum(peak.histogram()[:2])/(x.width*x.height)
            result["pixels"].append({"pose":l["pose"],"max":peak.getextrema()[1],"within_1":fraction})
    if result["backend_match"] and result["same_coverage"] and result["physical"] and not ca["capture"] and not ca["fixture_only"] and not cb["fixture_only"]:
        for name,val in first["metrics"].items():
            other=second["metrics"].get(name)
            if val and other and min(val["n"],other["n"])==len(ra):
                for q in ["p50","p95"]:
                    if val[q]:result["change_pct"][name+"_"+q]=100*(other[q]/val[q]-1)
    return result


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("folders",nargs="+",type=Path)
    p.add_argument("--water-off",nargs=2,type=Path,metavar=("COUNT_A","COUNT_B"))
    args=p.parse_args()
    pairs=[pair(a,b) for a,b in zip(args.folders[::2],args.folders[1::2],strict=True)]
    summary={}
    for key in pairs[0]["change_pct"]:
        values=[x["change_pct"][key] for x in pairs if key in x["change_pct"]]
        if len(values)==len(pairs):
            summary[key]=dict(median=statistics.median(values),minimum=min(values),maximum=max(values),n=len(values))
    counts = pair(*args.water_off) if args.water_off else None
    print(json.dumps({"pairs":pairs,"counts":counts,"changes_pct":summary},indent=2))
    if args.water_off:
        if len(pairs)!=1:raise ValueError("use one image pair and its matching separate count runs")
        for image_folder, count_folder in zip(args.folders,args.water_off,strict=True):
            _,ci,mi,_=read(image_folder)
            _,cc,mc,rr=read(count_folder)
            if not ci["no_mirror"] or ci["scene"]!="W" or ci["max_water"] or cc["capture"] or ci["sources"]!=cc["sources"]:
                raise ValueError("expected separate standard water-off runs with the same fixture")
            for key in ("engine_sha256","scene","size","seed","mode","no_mirror","max_water","compute","v2","profile"):
                if ci[key]!=cc[key]:raise ValueError("mismatch between capture and count runs")
            if mi["scene_sha256"]!=mc["scene_sha256"]:raise ValueError("geometry changed")
        for x in pairs:
            if not x["pixels"] or counts["mirror_updates"]!=[len(rr),0] or any(y["within_1"]<.999 for y in x["pixels"]):
                raise SystemExit("Water-off acceptance failed")
