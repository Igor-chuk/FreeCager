"""Measure fixed and rotating-camera quality, in native PNG luma codes out of 255.

python compare.py /path/to/old/raster /path/to/old/rt /path/to/new/rt [more directories ...]
Input directories are produced by compare_room.gd, not by resampling old screenshots.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, map_coordinates

ROI = {"lit_desk": (475,874,720,896), "left_wall": (370,210,600,438),
       "rough_floor": (2015,1170,2444,1362), "mirror": (1451,290,1810,652)}
LUMA = np.array([.2126,.7152,.0722], dtype=np.float32)


def load(path):
    with Image.open(path) as im:
        assert im.size == (2560, 1440)
        return np.asarray(im.convert("RGB"), dtype=np.float32) @ LUMA


def homography(src, dst):
    lhs, rhs = [], []
    for (x,y),(u,v) in zip(src,dst):
        lhs.extend(([x,y,1,0,0,0,-u*x,-u*y], [0,0,0,x,y,1,-v*x,-v*y]))
        rhs.extend((u,v))
    return np.append(np.linalg.solve(lhs,rhs),1).reshape(3,3)


def rms(x):
    return float(np.sqrt(np.mean(np.square(x))))


def r(x):
    return round(float(x),4)


def aligned_frames(folder, facts, roi):
    # Pure optical-center yaw: one homography is exact for every plane/depth.
    # Pixel centers, bilinear filtering. Geometry-changing comparisons do not
    # compare the screen-coordinate color of two different world points.
    x0,y0,x1,y1=roi
    y,x=np.mgrid[y0:y1,x0:x1]
    xy=np.stack((x+.5,y+.5,np.ones_like(y)),axis=0).reshape(3,-1)
    out=[]
    base=facts["motion-0"]["camera_witness"]
    for i in range(4):
        name=f"motion-{i}"
        h=homography(base,facts[name]["camera_witness"])
        coords=h@xy
        coords=(coords[:2]/coords[2]-.5).reshape(2,*x.shape)
        out.append(map_coordinates(load(folder/f"{name}.png"),coords[::-1],order=1,mode="nearest"))
    return np.stack(out)


def measure(folder, raster):
    data=json.loads((folder/"frames.json").read_text())
    raster_data=json.loads((raster/"frames.json").read_text())
    facts=data["frames"]
    inputs=np.stack([load(folder/f"lamp-on-{i}.png") for i in range(3)])
    offs=np.stack([load(folder/f"lamp-off-{i}.png") for i in range(3)])
    ref=load(raster/"lamp-on-1.png")
    cold=load(folder/"cold.png")
    report={"build_adapter":facts["cold"]["adapter"],"pipeline":facts["cold"]["status"],
            "synchronized_frame_readback_ms":data["synchronized_frame_readback_ms"],"regions":{}}
    for key,roi in ROI.items():
        x0,y0,x1,y1=roi
        a,b=inputs[:,y0:y1,x0:x1],offs[:,y0:y1,x0:x1]
        temporal=np.diff(a,axis=0)/np.sqrt(2)
        refroi=ref[y0:y1,x0:x1]
        residual=cold[y0:y1,x0:x1]-refroi
        # Not a ground-truth PT estimator: true reflected/indirect detail can
        # also contribute to this local high-frequency residual.
        hf=residual-gaussian_filter(residual,1.3)
        motion=aligned_frames(folder,facts,roi)
        control=aligned_frames(raster,raster_data["frames"],roi)
        md=np.diff(motion-control,axis=0)/np.sqrt(2)
        report["regions"][key]={
            "mean_lit_luma_8bit":r(a.mean()), "mean_lamp_delta_luma_8bit":r((a-b).mean()),
            "temporal_rms_8bit":r(rms(temporal)), "p95_temporal_abs_8bit":r(np.percentile(abs(temporal),95)),
            "cold_highpass_vs_raster_rms_8bit":r(rms(hf)),
            "moving_reprojected_change_vs_raster_rms_8bit":r(rms(md)),
            "moving_reprojected_change_vs_raster_p95_8bit":r(np.percentile(abs(md),95)),
            "raster_motion_floor_rms_8bit":r(rms(np.diff(control,axis=0)/np.sqrt(2)))
        }
    return report


if __name__=="__main__":
    dirs=[Path(x) for x in sys.argv[1:]]
    print(json.dumps({str(p):measure(p,dirs[0]) for p in dirs},indent=2))
