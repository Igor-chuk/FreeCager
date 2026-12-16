@tool
extends MeshInstance3D
## Optional screen-space sun scatter, for cameras looking through the canopy.
## Attach to a Camera3D. Set point_at_sun() after changing the sun transform.
## This samples the actual current opaque sky mask; offscreen light is unsupported.
const Scatter="""
shader_type spatial;
render_mode cull_disabled, unshaded, blend_add, depth_draw_never, depth_test_disabled, fog_disabled;
uniform sampler2D opaque : hint_screen_texture, repeat_disable, filter_linear;
uniform sampler2D depth_map : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec3 sun_axis=vec3(0.,1.,0.);
uniform vec3 tint : source_color=vec3(1.,.865,.62);
uniform float gain=0.54;
uniform int samples=20;
varying vec3 source;
void vertex(){
	POSITION=vec4(VERTEX.xy,1.,1.);
	vec4 q=PROJECTION_MATRIX*VIEW_MATRIX*vec4(normalize(sun_axis),0.);
	source=vec3(q.xy/max(.001,q.w)*.5+.5,q.w);
}
void fragment(){
	vec2 d=source.xy-SCREEN_UV;
	float span=length(d*vec2(VIEWPORT_SIZE.x/VIEWPORT_SIZE.y,1.));
	float weight=clamp(1.0-span*.79,0.,1.)*smoothstep(.23,.73,source.z);
	if(weight<.003){discard;}
	float jitter=fract(52.982*fract(dot(FRAGCOORD.xy,vec2(.06711,.005837))));
	float mask=0.;
	for(int i=0;i<samples;i++){
		float t=(float(i)+jitter)/float(samples);
		vec2 uv=SCREEN_UV+d*t*.92;
		float depth=textureLod(depth_map,uv,0.).x;
		vec3 col=textureLod(opaque,uv,0.).rgb;
		float luminous=smoothstep(.45,.86,dot(col,vec3(.23,.66,.11)));
		mask+=luminous*(1.-t*.58)*mix(.22,1.,1.-smoothstep(.0001,.004,depth));
	}
	mask/=float(samples);
	ALBEDO=tint;
	ALPHA=min(.78,gain*weight*(mask*2.41+.082*exp(-span*3.)));
}
"""


func _init():
	cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var panel=QuadMesh.new()
	panel.size=Vector2(2,2)
	var effect=ShaderMaterial.new()
	effect.shader=Shader.new()
	effect.shader.code=Scatter
	effect.render_priority=11
	panel.material=effect
	mesh=panel
	extra_cull_margin=16384.
	ignore_occlusion_culling=true
	position=Vector3.FORWARD


func point_at_sun(sun: DirectionalLight3D, intensity: float=0.54, steps: int=20):
	var effect=mesh.material
	effect.set_shader_parameter("sun_axis",sun.global_basis.z)
	effect.set_shader_parameter("gain",clampf(intensity,0.,2.))
	effect.set_shader_parameter("samples",clampi(steps,4,48))

