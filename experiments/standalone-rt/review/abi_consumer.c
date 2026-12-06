/*
 * Independent ABI acceptance test: C11 caller, no internal project headers.
 * Oracle: for parallel right triangles, solve t with one division, then
 * test x/y analytically. Does not use production intersection or BVH code.
 */
#include "fcrt.h"
#include <inttypes.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(p) do { if (!(p)) { fprintf(stderr,"assertion at %d: %s\n",__LINE__,#p); return 1; } } while (0)
#define NTRI 160u
#define NRAY 511u

static uint32_t rnd_state=0x5ca1ab1eu;
static uint32_t rnd(void) {
    rnd_state^=rnd_state<<13; rnd_state^=rnd_state>>17; rnd_state^=rnd_state<<5;
    return rnd_state;
}
static void make_corner(fcrt_triangle *t, float x, float y, float z, uint32_t i) {
    *t=(fcrt_triangle){{x,y,z},{x+1,y,z},{x,y+1,z},i%23};
}
static uint32_t oracle(const fcrt_triangle *tri, const fcrt_ray *ray, float *t_out, float *u_out, float *v_out) {
    double closest=ray->t_max;
    uint32_t index=FCRT_MISS_ID;
    for (uint32_t i=0;i<NTRI;++i) {
        double t=(tri[i].a.z-ray->origin.z)/(double)ray->direction.z;
        if(t<ray->t_min||t>closest||(t==closest&&index!=FCRT_MISS_ID)) continue;
        double u=ray->origin.x+t*ray->direction.x-tri[i].a.x;
        double v=ray->origin.y+t*ray->direction.y-tri[i].a.y;
        if (u<0||v<0||u+v>1) continue;
        index=i; closest=t; *u_out=(float)u; *v_out=(float)v;
    }
    *t_out=(float)closest;
    return index;
}
int main(int argc, char **argv) {
    const int use_gl=argc==2&&!strcmp(argv[1],"gl");
    CHECK(fcrt_abi_version()==FCRT_ABI_VERSION);
    fcrt_config conf={sizeof conf,FCRT_ABI_VERSION+1,FCRT_CPU,0};
    fcrt_device *device=NULL;
    char diagnostic[512]={0};
    CHECK(fcrt_device_create(&conf,&device,diagnostic,sizeof diagnostic)==FCRT_BAD_ABI && !device);
    conf.abi_version=FCRT_ABI_VERSION;
    conf.backend=FCRT_DXR;
    CHECK(fcrt_device_create(&conf,&device,diagnostic,sizeof diagnostic)==FCRT_UNSUPPORTED && !device);
    conf.backend=FCRT_METAL;
    CHECK(fcrt_device_create(&conf,&device,diagnostic,sizeof diagnostic)==FCRT_UNSUPPORTED && !device);
    conf.backend=use_gl?FCRT_GL_COMPUTE:FCRT_AUTO;
    conf.flags=use_gl?FCRT_ALLOW_SOFTWARE_COMPUTE:0;
    fcrt_status status=fcrt_device_create(&conf,&device,diagnostic,sizeof diagnostic);
    if(status!=FCRT_OK) fprintf(stderr,"Device error: %s (%s)\n",diagnostic,fcrt_status_name(status));
    CHECK(status==FCRT_OK && device);
    fcrt_info info;
    CHECK(fcrt_device_info(device,&info)==FCRT_OK && info.selected== (use_gl?FCRT_GL_COMPUTE:FCRT_CPU));
    CHECK(info.native_rt==0);

    fcrt_triangle triangles[NTRI], original[NTRI];
    fcrt_ray rays[NRAY];
    fcrt_hit hits[NRAY];
    uint8_t blocked[NRAY];
    for(uint32_t i=0;i<NTRI;++i) make_corner(&triangles[i],(float)(3*(i%20)),(float)(3*(i/20)),(float)(5+i%13),(i+1)*17);
    /* Coincident triangles pin down distance and occlusion; tie ID may legitimately vary. */
    triangles[1]=triangles[0];
    triangles[1].user_id=81;
    memcpy(original,triangles,sizeof original);
    fcrt_scene *scene=NULL;
    CHECK(fcrt_scene_create(device,triangles,NTRI,&scene)==FCRT_OK);
    memset(triangles,0,sizeof triangles);
    for(uint32_t i=0;i<NRAY;++i) {
        uint32_t k=2+rnd()%(NTRI-2);
        float dx=(float)((int32_t)(rnd()%3)-1)/64;
        float dy=(float)((int32_t)(rnd()%3)-1)/64;
        float z=i%7==0?24.f:0.f;
        float dz=i%7==0?-2.f:(i%4==0?0.5f:2.f);
        float tx=(original[k].a.z-z)/dz;
        rays[i]=(fcrt_ray){{original[k].a.x+0.25f-tx*dx,original[k].a.y+0.25f-tx*dy,z},0,{dx,dy,dz},100.f};
        if(i%5==1) rays[i].origin.x+=1.25f;
        if(i%5==2) rays[i].t_max=tx*0.5f;
        if(i%5==3) rays[i].t_min=tx;
        if(i%5==4) rays[i].t_min=rays[i].t_max=tx;
    }
    CHECK(fcrt_trace(scene,rays,NRAY,hits)==FCRT_OK);
    CHECK(fcrt_occluded(scene,rays,NRAY,blocked)==FCRT_OK);
    unsigned total_hits=0, total_misses=0;
    for(uint32_t i=0;i<NRAY;++i){
        float t, u=0, v=0;
        uint32_t expected=oracle(original,&rays[i],&t,&u,&v);
        CHECK(blocked[i]==(expected!=FCRT_MISS_ID));
        CHECK(fabsf(hits[i].t-t)<1e-5f && fabsf(hits[i].u-u)<1e-5f && fabsf(hits[i].v-v)<1e-5f);
        if(expected==0 && hits[i].primitive_id==1) expected=1;
        CHECK(hits[i].primitive_id==expected);
        if(expected==FCRT_MISS_ID) { ++total_misses; CHECK(hits[i].user_id==FCRT_MISS_ID); }
        else { ++total_hits; CHECK(hits[i].user_id==original[expected].user_id); }
    }
    fcrt_ray bad=rays[0];
    bad.direction.x=NAN;
    CHECK(fcrt_trace(scene,&bad,1,hits)==FCRT_INVALID);
    fcrt_scene_destroy(scene);
    fcrt_device_destroy(device);
    printf("C11 analytical acceptance: %u rays, %u hits / %u misses, nearest + occlusion; %s (software=%" PRIu32 ")\n",
           NRAY,total_hits,total_misses,info.name,info.software);
    return 0;
}
