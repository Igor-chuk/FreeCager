#include "fcrt.h"
#include <stdio.h>
#include <stddef.h>
#include <math.h>
#define C(x) do{if(!(x)){fprintf(stderr,"C client failed at %d: %s\n",__LINE__,#x);return 1;}}while(0)
int main(void){
 _Static_assert(sizeof(fcrt_hit)==20 && offsetof(fcrt_hit,user_id)==16,"hit layout");
 _Static_assert(sizeof(fcrt_triangle)==40 && offsetof(fcrt_ray,t_max)==28,"input layout");
 char msg[256]; fcrt_config cfg={sizeof(cfg),FCRT_ABI_VERSION,FCRT_AUTO,0}; fcrt_device*d=NULL; fcrt_scene*s=NULL;
 C(fcrt_abi_version()==1 && fcrt_device_create(&cfg,&d,msg,sizeof(msg))==FCRT_OK);printf("C11: %s\n",msg);
 fcrt_triangle t={{0,0,1},{1,0,1},{0,1,1},731}; C(fcrt_scene_create(d,&t,1,&s)==FCRT_OK);t.user_id=2;fcrt_device_destroy(d);
 fcrt_ray r={{.25f,.3f,0},0,{0,0,2},1};fcrt_hit h;uint8_t blocked=42;
 C(fcrt_trace(s,&r,1,&h)==FCRT_OK && h.primitive_id==0 && h.user_id==731 && h.t==.5f && h.u==.25f && fabsf(h.v-.3f)<1e-6f);
 C(fcrt_occluded(s,&r,1,&blocked)==FCRT_OK && blocked==1);
 r.t_max=.49f;C(fcrt_trace(s,&r,1,&h)==FCRT_OK && h.primitive_id==FCRT_MISS_ID && h.t==.49f);
 C(fcrt_occluded(s,&r,1,&blocked)==FCRT_OK && blocked==0);
 fcrt_scene_destroy(s); fcrt_scene_destroy(NULL); fcrt_device_destroy(NULL);puts("C11: header, ABI layout, copied input, independent scene lifetime, hit, clipped miss, occlusion PASS");return 0;
}
