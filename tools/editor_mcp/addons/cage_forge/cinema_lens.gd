@tool
extends MeshInstance3D
## An opt-in depth-aware lens for opaque 3D surfaces. Instantiate on a
## Camera3D. Set the camera's FOV first, then call expose() in metres.
## GL Compatibility and Forward+ use different depth ranges and gamma.
## Transparent geometry, UI and particles are composited after this pass.
const Lens="""
shader_type spatial;
render_mode cull_disabled,unshaded,depth_draw_never,depth_test_disabled,fog_disabled;
uniform sampler2D opaque : hint_screen_texture,repeat_disable,filter_linear;
uniform sampler2D depth_map : hint_depth_texture,repeat_disable,filter_nearest;
uniform float focus=12.;
uniform float aperture_pixels=18.;
uniform float max_radius=3.;
uniform float halation=.1;
uniform float falloff=.25;
float distance_m(vec2 uv, mat4 inv) {
	vec3 v=vec3(uv*2.-1.,textureLod(depth_map,uv,0.).x);
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	v.z=v.z*2.-1.;
	#endif
	vec4 q=inv*vec4(v,1.);
	return -q.z/max(q.w,.000001);
}
vec3 read_linear(vec2 uv){
	vec3 c=textureLod(opaque,uv,0.).rgb;
	return OUTPUT_IS_SRGB?c*c:c;
}
void vertex(){POSITION=vec4(VERTEX.xy,1.,1.);}
void fragment(){
	vec2 uv=SCREEN_UV;
	float z=distance_m(uv,INV_PROJECTION_MATRIX);
	float coc=clamp(aperture_pixels*abs(1./z-1./focus),0.,max_radius);
	vec2 pixel=1./VIEWPORT_SIZE;
	vec3 centre=read_linear(uv);
	vec3 rgb=centre;
	vec3 glow=vec3(0.);
	float weight=1.;
	vec2 dir=vec2(1.,0.);
	for(int i=0;i<12;i++){
		dir=mat2(vec2(-.73737,.67549),vec2(-.67549,-.73737))*dir;
		float r=sqrt((float(i)+.5)/12.);
		vec2 delta=r*dir*pixel;
		if(coc>.19){
			vec2 at=uv+delta*coc;
			// A far light must not leak on top of a nearer silhouette.
			float sample_z=distance_m(at,INV_PROJECTION_MATRIX);
			float w=smoothstep(.70,.94,min(sample_z,z)/max(sample_z,z));
			w=max(w,smoothstep(1.2,2.,min(sample_z,z)/focus));
			vec3 sample_col=read_linear(at);
			w*=1.+dot(sample_col,vec3(.5,.8,.2));
			rgb+=w*sample_col;
			weight+=w;
		}
		if(halation>0.){
			vec3 high=read_linear(uv+delta*(4.+12.*r*r)*VIEWPORT_SIZE.y/720.);
			glow+=high*smoothstep(.44,.91,max(high.r,max(high.g,high.b)));
		}
	}
	vec2 corner=uv-.5;
	float transmission=1./(1.+falloff*dot(corner,corner));
	vec3 c=(rgb/weight+glow*halation/12.)*transmission;
	ALBEDO=OUTPUT_IS_SRGB?sqrt(max(c,vec3(0.))):c;
	ALPHA=1.;
}
"""


func _init():
	cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pane=QuadMesh.new()
	pane.size=Vector2(2,2)
	var effect=ShaderMaterial.new()
	effect.shader=Shader.new()
	effect.shader.code=Lens
	effect.render_priority=-126
	pane.material=effect
	mesh=pane
	extra_cull_margin=16384.
	ignore_occlusion_culling=true
	position=Vector3.FORWARD


## focus (m), entrance pupil diameter (mm), max blur radius (px).
## Thin-lens approximation: radius ≈ aperture / 2 * f_px * |1/z - 1/focus|.
func expose(camera: Camera3D, focus_m: float, diameter_mm: float, maximum_px=3.0, scatter=.12, edge=.25):
	var height=camera.get_viewport().get_visible_rect().size
	var extent=height.y if camera.keep_aspect==Camera3D.KEEP_HEIGHT else height.x
	var focal_px=extent*.5/tan(deg_to_rad(camera.fov)*.5)
	var effect=mesh.material
	effect.set_shader_parameter("focus",maxf(camera.near,focus_m))
	effect.set_shader_parameter("aperture_pixels",clampf(diameter_mm,0.,200.)*.0005*focal_px)
	effect.set_shader_parameter("max_radius",clampf(maximum_px,0.,5.))
	effect.set_shader_parameter("halation",clampf(scatter,0.,1.))
	effect.set_shader_parameter("falloff",clampf(edge,0.,2.))
