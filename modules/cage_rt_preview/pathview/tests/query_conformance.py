#!/usr/bin/env python3
"""GPU queries versus independent float64 brute-force oracle. Requires a visible Vulkan/Metal/D3D12 Godot 4.7 window.
Run: python3 query_conformance.py /path/to/FreeCager --driver vulkan [--require-integrated-builder].
This test alone is not a test of the camera composition or of hardware ray units.
"""
import argparse
import collections
import os
from pathlib import Path
import random
import struct
import subprocess
import tempfile
from compile_stages import shader_constants

def vsub(a,b): return tuple(x-y for x,y in zip(a,b))
def dot(a,b): return sum(x*y for x,y in zip(a,b))
def cross(a,b): return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def f32(x): return struct.unpack('<f',struct.pack('<f',x))[0]
def vec(*x): return tuple(map(f32,x))

def intersect(tri,o,d,tmin,tmax):
    a,b,c=tri; e1,e2=vsub(b,a),vsub(c,a)
    p=cross(d,e2); det=dot(e1,p)
    if abs(det)<1e-14: return None
    t=vsub(o,a); u=dot(t,p)/det
    q=cross(t,e1); v=dot(d,q)/det
    dist=dot(e2,q)/det
    if u<0 or v<0 or u+v>1 or not tmin<=dist<=tmax: return None
    return (dist,u,v)

def pack_reference_tree(tris):
    # Independent reference builder: alternate split axes rather than engine heuristic.
    nodes=[]; order=[]
    def emit(ids,depth):
        i=len(nodes);nodes.append(None)
        vs=[v for j in ids for v in tris[j]]; lo=tuple(map(min,zip(*vs)));hi=tuple(map(max,zip(*vs)))
        leaf=0
        if len(ids)<=4:
            leaf=(len(ids)<<29)|len(order);order.extend(ids)
        else:
            axis=depth%3
            ids=sorted(ids, key=lambda j: sum(v[axis] for v in tris[j]))
            mid=len(ids)//2;emit(ids[:mid],depth+1);emit(ids[mid:],depth+1)
        nodes[i]=struct.pack('<3fI3fI',*lo,len(nodes),*hi,leaf)
    emit(list(range(len(tris))),0)
    return struct.pack('<4I',len(nodes),1+2*len(nodes),len(tris),1)+b''.join(nodes)+b''.join(struct.pack('<3fI',*v,j if k==0 else 0) for j in order for k,v in enumerate(tris[j]))

def prepare(p):
    rng=random.Random(93210735)
    center=lambda z: (vec(-1,-1,z),vec(1,-1,z),vec(0,1,z))
    tris=[center(4),center(1),center(2),center(1),center(3)]
    # At (0,0): nearest geometry is id 1, shadows-only; 2 cannot cast; 3 is same distance, non-shadow-only.
    layers=[1,4,8,2,1];modes=[1,3,0,1,1]
    for i in range(111):
        x=rng.choice((-1,1))*rng.uniform(1.8,9.0); y=rng.uniform(-6.,6.); z=rng.uniform(1.,8.)
        a=vec(x-.8,y-.5,z-.15); b=vec(x+.9,y-.43,z+.11); c=vec(x+.15,y+.84,z+.31)
        tris.append((a,c,b) if i%2 else (a,b,c));layers.append(1<<(i%4));modes.append(i%4)
    rays=[]
    def ray(o,d,tmin=0,tmax=100,shadow=False,filtered=False,mask=15):
        rays.append((vec(*o),vec(*d),f32(tmin),f32(tmax),shadow,filtered,mask))
    for origin in ((0,0,0),(0,0,6),(0,1,0),(-1,-1,0),(0,-1,0),(19,0,0)):
        for direction in ((0,0,1),(0,0,-1),(-0.,1.,0.)):
            for mode in ((False,False,15),(False,True,15),(True,True,1),(True,True,2),(True,True,4),(True,True,8),(True,True,0)):
                for low,high in ((0,100),(1,1),(1.2,2.9),(5,30)):
                    ray(origin,direction,low,high,*mode)
    for i in range(3072):
        o=vec(rng.uniform(-10,10),rng.uniform(-7,7),rng.choice((-.25,11)))
        d=vec(rng.uniform(-.35,.35),rng.uniform(-.35,.35),1 if o[2]<0 else -1)
        ray(o,d,0,9 if i%5 else 3,i%3==0,i%5!=0,1<<(i%4) if i%2 else 15)
    p.joinpath('verts.bin').write_bytes(b''.join(struct.pack('<3f',*v) for t in tris for v in t))
    p.joinpath('tree.bin').write_bytes(pack_reference_tree(tris))
    p.joinpath('rays.bin').write_bytes(b''.join(struct.pack('<3ff3ff4I',*o,a,*d,b,int(s),int(f),m,0) for o,d,a,b,s,f,m in rays))
    frames=bytearray(len(tris)*128)
    for i,(l,m) in enumerate(zip(layers,modes)):struct.pack_into('<f',frames,128*i+12,l);struct.pack_into('<f',frames,128*i+28,m)
    p.joinpath('frames.bin').write_bytes(frames)
    funcs=shader_constants()['COMPUTE_TRACE'].split('#else\nvec4 info;',1)[1].split('#endif\nvec3 swatch',1)[0]
    p.joinpath('query.glsl').write_text("""#version 450
layout(local_size_x=64) in;
layout(set=0,binding=0,std430) readonly buffer BVH {uvec4 data[];} tree;
layout(set=0,binding=1,std430) readonly buffer Frames {vec4 normal[];} geom;
struct Query {vec4 origin; vec4 direction; uvec4 flags;};
layout(set=0,binding=2,std430) readonly buffer Input {Query data[];} queries;
layout(set=0,binding=3,std430) writeonly buffer Output {vec4 data[];} results;
vec4 info;
"""+funcs+"""
void main() {uint id=gl_GlobalInvocationID.x;if(id>=TEST_RAY_COUNT)return;
 Query q=queries.data[id];scene_query(q.origin.xyz,q.direction.xyz,q.origin.w,q.direction.w,q.flags.x!=0u,q.flags.y!=0u,q.flags.z);
 results.data[id]=info;}
""".replace("TEST_RAY_COUNT",str(len(rays))+"u"))
    return tris,layers,modes,rays

def evaluate(p,tris,layers,modes,rays):
    out=list(struct.iter_unpack('<4f',p.joinpath('observed.bin').read_bytes()))
    assert len(out)==len(rays)
    counts=collections.Counter();maxerr=[0,0,0]
    for j,((o,d,a,b,shadow,filtered,mask),got) in enumerate(zip(rays,out)):
        hits={}
        for i,tri in enumerate(tris):
            if filtered and ((modes[i]==0 or (layers[i]&mask)==0) if shadow else modes[i]==3):continue
            val=intersect(tri,o,d,a,b)
            if val is not None:hits[i]=val
        got_id=int(got[0])
        if not hits: assert got_id==-1,(j,got,'expected miss')
        else:
            assert got_id in hits,(j,got,hits)
            if not shadow:assert got_id==min(hits,key=lambda i:(hits[i][0],i)),(j,got,hits)
            for k,(g,e) in enumerate(zip(got[1:],hits[got_id])):
                err=abs(g-e);maxerr[k]=max(maxerr[k],err);assert err<=2e-5,(j,got,hits)
        counts[('shadow' if shadow else 'closest')+('_hit' if hits else '_miss')]+=1
    print('GPU QUERY PASS:',len(tris),'triangles,',len(rays),'rays;',dict(counts),'; max abs errors(t,u,v) =',maxerr)

if __name__=='__main__':
    args=argparse.ArgumentParser(description=__doc__)
    args.add_argument('engine',type=Path);args.add_argument('--driver',default='vulkan')
    args.add_argument('--require-integrated-builder',action='store_true')
    a=args.parse_args()
    with tempfile.TemporaryDirectory(prefix='cage-query-') as tmp:
        p=Path(tmp);data=prepare(p)
        p.joinpath('project.godot').write_text('config_version=5\n[application]\nconfig/name="Compute RT conformance"\n[display]\nwindow/size/viewport_width=64\nwindow/size/viewport_height=64\n')
        p.joinpath('query.gd').write_bytes(Path(__file__).with_name('query.gd').read_bytes())
        proc=subprocess.run([str(a.engine.resolve()),'--path',tmp,'--rendering-method','forward_plus','--rendering-driver',a.driver,'--audio-driver','Dummy','--script','res://query.gd'],env={**os.environ,'CAGE_QUERY_DIR':tmp},text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=90)
        print(proc.stdout,flush=True)
        if proc.returncode or 'CAGE_QUERY_DISPATCH' not in proc.stdout: raise SystemExit('RD dispatch failed')
        if a.require_integrated_builder and 'builder=integrated' not in proc.stdout:raise SystemExit('Engine does not include required integrated BVH builder')
        evaluate(p,*data)
