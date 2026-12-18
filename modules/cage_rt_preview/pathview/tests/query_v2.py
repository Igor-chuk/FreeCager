"""Dispatch the production two-level traversal, compare against float64 world triangles."""
import os
from pathlib import Path
import random
import shutil
import struct
import subprocess
import sys
import tempfile

from query_conformance import intersect, shader_constants, vec

LOCAL = [((-1,-1,0),(1,-1,0),(1,1,0)), ((-1,-1,0),(1,1,0),(-1,1,0))]
LAYERS = [1, 1 << 18, 1 << 19]
RNG = random.Random(93210735)


def floats(values):
    return struct.pack("<%df"%len(values), *values)


def run(directory, masked=False):
    vertices, boxes, rows, cases = [], [], [], []
    def ray(x,y,dz,shadow=False,mask=0xfffff):
        cases.append((vec(x,y,0 if dz>0 else 20),vec(0,0,dz),shadow,mask))

    for i in range(18):
        x,y,z = 3*(i%3)-3, 4*((i//3)%2)-2, 2+5*(i//6)
        sx,sy,sz = (-1 if i%2 else 1), .5 if i%3 else 1.5, (2,.5,-2)[i%3]
        rows.extend([0]*4+[LAYERS[i%3],(i//3)%4,0,i+1]+[0]*12+
                    [1/sx,0,0,x,0,1/sy,0,y,0,0,1/sz,z]+[0]*8)
        if masked and i<12:
            rows[40*i+16:40*i+18]=[1,1]
            rows[40*i+38:40*i+40]=[1,.5]
        boxes.extend([x-abs(sx),y-sy,z,x+abs(sx),y+sy,z,x,y,z])
        for tri in LOCAL:
            vertices.append([vec(x+a*sx,y+b*sy,z+c*sz) for a,b,c in tri])
        for dz in [1,-1,2]:
            ray(x,y,dz)
            ray(x+1,y+sy,dz)
            for mask in [0,*LAYERS]:
                ray(x,y,dz,True,mask)
    for i in range(2048):
        ray(RNG.uniform(-5,5),RNG.uniform(-4,4),RNG.choice([1,-1,2]),i%3==0,LAYERS[i%3])
    (directory/"verts.bin").write_bytes(floats([f for tri in LOCAL for v in tri for f in v]))
    (directory/"placements.bin").write_bytes(floats(boxes))
    (directory/"frames.bin").write_bytes(floats(rows))
    (directory/"rays.bin").write_bytes(b"".join(struct.pack("<3ff3ff4I",*o,.001,*d,50,s,1,m,0) for o,d,s,m in cases))
    # Two local faces, UVs across the unit square. Two texels, alpha 0 | 1.
    # An equal-to-threshold hit at u=0.5 must survive (linear clamp).
    attrs = [0]*16+[0,0,1,0,1,1,0,0]+[0]*16+[0,0,1,1,0,1,0,0]
    (directory/"attributes.bin").write_bytes(floats(attrs))
    (directory/"texels.bin").write_bytes(struct.pack("<4I",2,1,0x00ffffff,0xffffffff))
    funcs=shader_constants()["V2_COMPUTE_TRACE"].split("#else\nvec4 info;",1)[1].split("#endif\nvec3 swatch",1)[0]
    source="""#version 450
#define CAGE_V2 1
layout(local_size_x=64) in;
layout(set=0,binding=0,std430) readonly buffer BVH {uvec4 data[];} tree;
layout(set=0,binding=1,std430) readonly buffer Faces {vec4 albedo[];} face;
struct Query {vec4 origin; vec4 direction; uvec4 flags;};
layout(set=0,binding=2,std430) readonly buffer Input {Query data[];} queries;
layout(set=0,binding=3,std430) writeonly buffer Output {vec4 data[];} results;
layout(set=0,binding=4,std430) readonly buffer Frames {vec4 normal[];} geom;
layout(set=0,binding=5,std430) readonly buffer Atlas {uint rgba[];} tex;
"""+shader_constants()["V2_MASK"]+"""
uint record_base;
vec4 info;
"""+funcs+"""
void main(){
 uint i=gl_GlobalInvocationID.x;if(i>=COUNT)return;
 Query q=queries.data[i];
 scene_query(q.origin.xyz,q.direction.xyz,q.origin.w,q.direction.w,q.flags.x!=0u,true,q.flags.z);
 results.data[i]=vec4(info.x<0.?-1.:2.*float(record_base/10u)+info.x,info.yzw);
}
""".replace("COUNT",str(len(cases))+"u")
    (directory/"query.glsl").write_text(source)
    (directory/"project.godot").write_text("config_version=5\n[display]\nwindow/size/viewport_width=64\nwindow/size/viewport_height=64\n")
    shutil.copy(Path(__file__).with_name("query.gd"),directory)
    subprocess.run([str(Path(sys.argv[1]).resolve()),"--path",str(directory),"--rendering-method","forward_plus",
                    "--rendering-driver","vulkan","--audio-driver","Dummy","--script","res://query.gd"],
                   env=dict(os.environ,CAGE_QUERY_DIR=str(directory)),timeout=180,check=True)
    observed=struct.iter_unpack("<4f",(directory/"observed.bin").read_bytes())
    errors=[0.,0.,0.]
    for got,(o,d,shadow,mask) in zip(observed,cases,strict=True):
        hits={}
        for k,t in enumerate(vertices):
            slot=k//2
            layer,mode=rows[40*slot+4:40*slot+6]
            if (mode==0 or layer&mask==0) if shadow else mode==3:continue
            val=intersect(t,o,d,.001,50)
            if val is not None:
                if masked and slot<12 and (val[1]+(val[2] if k%2==0 else 0))<.5:continue
                hits[k]=val
        if not hits:
            assert got[0]==-1,(o,d,got)
            continue
        key=int(got[0])
        assert key in hits,(o,d,got,hits)
        if not shadow:assert key==min(hits,key=lambda k:(hits[k][0],k)),(o,d,got,hits)
        for j,(x,y) in enumerate(zip(got[1:],hits[key])):
            errors[j]=max(errors[j],abs(x-y))
            assert abs(x-y)<=1e-4*max(1,abs(y)),(o,d,got,hits)
    print("V2 QUERY PASS","masked" if masked else "opaque",len(cases),"rays, 18 placements, max |t,u,v| errors",errors)


with tempfile.TemporaryDirectory() as tmp:
    run(Path(tmp))
    RNG.seed(93210735)
    run(Path(tmp),True)
