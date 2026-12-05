#pragma once

namespace BrutoRTShaders {
inline constexpr char PREFIX[] = "#version 460\n#extension GL_EXT_ray_tracing : require\n";
inline constexpr char GEN[] = R"glsl(
layout(set=0,binding=0) uniform accelerationStructureEXT scene;
layout(set=0,binding=1,std430) buffer Results { ivec4 values[]; } result;
layout(set=0,binding=2,std430) readonly buffer SurfaceMetadata { vec4 normals[]; } data;
layout(set=0,binding=3,std140) uniform Camera {
    vec4 right; // xyz unit right, w horizontal half extent (at near plane for perspective).
    vec4 up;    // xyz unit up, w vertical half extent.
    vec4 front; // xyz unit facing, w maximum distance (along front axis).
    vec4 clip;  // x near, y 1 if perspective, z origin offset.
} frame;
layout(location=0) rayPayloadEXT vec2 info;
void main() {
    vec2 sample_uv = (vec2(gl_LaunchIDEXT.xy)+0.5)/vec2(gl_LaunchSizeEXT.xy);
    vec2 uv = vec2(2.0*sample_uv.x-1.0,1.0-2.0*sample_uv.y);
    vec3 screen = uv.x * frame.right.w * frame.right.xyz + uv.y * frame.up.w * frame.up.xyz;
    vec3 origin = frame.clip.y == 1.0 ? vec3(0) : screen;
    vec3 dir = frame.clip.y == 1.0 ? normalize(screen + frame.clip.x * frame.front.xyz) : frame.front.xyz;
    float plane_div = dot(dir, frame.front.xyz);
    info = vec2(-9.0);
    traceRayEXT(scene,gl_RayFlagsOpaqueEXT,255,0,0,0,origin,frame.clip.x / plane_div,dir,frame.front.w / plane_div,0);
    int first = int(info.x);
    int second = -2;
    if (first >= 0 && data.normals[first].w > 0.5) {
        vec3 hit = origin + dir * info.y;
        vec3 normal = data.normals[first].xyz;
        vec3 bounced = reflect(dir, normal);
        info = vec2(-9.0);
        traceRayEXT(scene,gl_RayFlagsOpaqueEXT,255,0,0,0,
                    hit+frame.clip.z*bounced,frame.clip.z,bounced,frame.front.w,0);
        second = int(info.x);
    }
    result.values[gl_LaunchIDEXT.y * gl_LaunchSizeEXT.x + gl_LaunchIDEXT.x] = ivec4(first,second,1234567,0);
}
)glsl";
inline constexpr char MISS[] = R"glsl(
layout(location=0) rayPayloadInEXT vec2 info;
void main() { info = vec2(-1.0); }
)glsl";
inline constexpr char HIT[] = R"glsl(
layout(location=0) rayPayloadInEXT vec2 info;
void main() { info = vec2(float(gl_PrimitiveID),gl_HitTEXT); }
)glsl";
} // namespace BrutoRTShaders
