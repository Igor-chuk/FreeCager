#include "fcrt.h"
#include <stdio.h>
int main(void){
  fcrt_config cfg={sizeof cfg,FCRT_ABI_VERSION,FCRT_GL_COMPUTE,FCRT_ALLOW_SOFTWARE_COMPUTE};
  fcrt_device *a=0,*b=0,*c=0; fcrt_scene *s=0; char msg[512];
  fcrt_triangle t={{0,0,1},{1,0,1},{0,1,1},123};
  fcrt_ray r={{.2f,.2f,0},0,{0,0,1},10}; fcrt_hit h;
  if(fcrt_device_create(&cfg,&a,msg,sizeof msg)!=FCRT_OK){puts(msg);return 1;}
  if(fcrt_device_create(&cfg,&b,msg,sizeof msg)!=FCRT_OK){puts(msg);return 2;}
  if(fcrt_scene_create(b,&t,1,&s)!=FCRT_OK)return 3;
  fcrt_device_destroy(a);
  if(fcrt_trace(s,&r,1,&h)!=FCRT_OK||h.user_id!=123)return 4;
  if(fcrt_device_create(&cfg,&c,msg,sizeof msg)!=FCRT_OK){puts(msg);return 5;}
  if(fcrt_trace(s,&r,1,&h)!=FCRT_OK||h.user_id!=123)return 6;
  fcrt_device_destroy(c); fcrt_device_destroy(b);
  if(fcrt_trace(s,&r,1,&h)!=FCRT_OK||h.user_id!=123)return 7;
  fcrt_scene_destroy(s);
  puts("Two concurrent explicit compute devices, one after another destroyed and third created: PASS");
  return 0;
}
