extends Node3D
const G = preload("geometry.gd")
const FX = preload("res://addons/cage_forge/take_builder.gd")
const water = preload("waterfront.gdshader")
const max_water = preload("channel.gdshader")
var city
var sea
var mirror
var ocean:MeshInstance3D
var lens
var launch
var spray = []
var bright
var fast
var water_ab
var close_shot


func generate(economy):
	fast = economy
	water_ab = "--quay-water-max" in OS.get_cmdline_user_args()
	close_shot = "--quay-close" in OS.get_cmdline_user_args()
	boat()
	wave()
	sea = ShaderMaterial.new()
	sea.shader = max_water if water_ab else water
	# Trace the displaced mesh without sampling a live planar viewport.
	var liquid:=StandardMaterial3D.new()
	liquid.albedo_color=Color(.024,.081,.109).linear_to_srgb()
	liquid.roughness=.12
	liquid.metallic_specular=.36
	sea.set_meta("cage_rt_material",liquid)
	sea.set_meta("cage_final_waves",PackedFloat32Array([
		.67,.64,.87,0,.022,0,0,0, .39,1.9,-1.56,0,.03,0,0,0]) if water_ab else PackedFloat32Array([
		.82,2.4,-1.81,0,.049,0,.24,0, -1.04,3.8,-2.39,0,.031,0,.24,0, 2.46,6.12,-3.7,0,.014,0,.24,0]))
	if not water_ab:
		sea.set_shader_parameter("economy",fast)
		sea.set_shader_parameter("reflect_enabled","--quay-no-mirror" not in OS.get_cmdline_user_args())
	city=preload("harbor.gd").new()
	add_child(city)
	city.build(sea,fast)
	ocean = MeshInstance3D.new()
	ocean.mesh = PlaneMesh.new()
	ocean.mesh.size = Vector2(220,95)
	ocean.mesh.subdivide_width = 94 if fast else 166
	ocean.mesh.subdivide_depth = 70 if fast else 137
	ocean.mesh.material = sea
	ocean.position = Vector3(0,0,-32)
	ocean.layers=2
	ocean.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ocean)
	mirror = SubViewport.new()
	mirror.size = Vector2i(448,252) if fast else Vector2i(960,540)
	mirror.world_3d = get_world_3d()
	mirror.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(mirror)
	lens = Camera3D.new()
	lens.cull_mask=1
	lens.current=true
	mirror.add_child(lens)
	sea.set_shader_parameter("planar",mirror.get_texture())


func toggle_close():
	close_shot = not close_shot


func boat():
	launch = preload("launch.gd").new()
	launch.name = "Linnet"
	add_child(launch)
	if fast:
		for id in ["Registration0","Registration2","Gaskets","Fasteners"]:
			launch.get_node(id).layers = 4
	var recipe={"flows":[]}
	for s in [-1,1]:
		recipe.flows.append({"kind":"spray","origin":[1.16,.037,s*1.176],"wind":[-4.9,0,s*1.81],"speed":1.84,
			"radius":.227,"count":432,"life":.479,"floor_y":0,"size":.047,"opacity":.69,"color":"b7ceee","seed":51+s})
		recipe.flows.append({"kind":"foam","origin":[.14,.085,s*1.29],"wind":[-3.15,0,s*.7],"speed":.24,
			"radius":.43,"count":178,"life":1.57,"floor_y":0,"size":.262,"opacity":.41,"color":"c5ddff","seed":30+s})
		recipe.flows.append({"kind":"spray","origin":[-3.62,.028,s*.682],"wind":[-4.86,0,s*1.91],"speed":1.42,
			"radius":.32,"count":167,"life":.46,"floor_y":0,"size":.061,"opacity":.56,"color":"b2d8fa","seed":33+s})
	FX.response(recipe,{})
	for layer in recipe.flows:
		var f = FX.Effects.Flow.new(launch,layer)
		f.cloud.layers = 2
		spray.append(f)


## Continuous circuit. Pose derives from analytic derivatives at the exact
## clock used by input and Movie Maker rather than a reset at 12 seconds.
static func route(t):
	var a = TAU*t/33.0
	return Vector3(-2.0+25.8*sin(a),.073+.056*sin(t*2.1),-10.0+10.0*cos(a))


static func heading_at(t):
	var a = TAU*t/33.0
	return Vector2(25.8*cos(a),-10.0*sin(a)).normalized()


# The harbour supplies light parameters. Only the ocean samples this viewport.
# Check the consumer every frame, including a change of active camera or uniform.
func update_mirror(camera:Camera3D,polished:bool)->bool:
	var enabled:=polished and is_instance_valid(ocean) and ocean.is_visible_in_tree() and (camera.cull_mask&ocean.layers)!=0
	enabled=enabled and ocean.mesh!=null and ocean.get_active_material(0)==sea and sea.get_shader_parameter("planar")==mirror.get_texture()
	if enabled and sea.shader==water:
		enabled=bool(sea.get_shader_parameter("reflect_enabled"))
	elif enabled:
		enabled=sea.shader==max_water
	var mode:=SubViewport.UPDATE_ALWAYS if enabled else SubViewport.UPDATE_DISABLED
	if mirror.render_target_update_mode!=mode:
		mirror.render_target_update_mode=mode
	return enabled


func advance(t,camera,offset,after):
	if bright!=after:
		bright = after
		sea.set_shader_parameter("polished",after)
	var draw_mirror:=update_mirror(camera,after)
	sea.set_shader_parameter("time",t)
	launch.position = route(t)
	var heading = heading_at(t)
	var yaw = -atan2(heading.y, heading.x)
	launch.rotation_degrees = Vector3(-2.+sin(t*2.7)*1.34,rad_to_deg(yaw),4.08+cos(t*1.61)*1.16)
	sea.set_shader_parameter("vessel",Vector2(launch.position.x,launch.position.z))
	if not water_ab:
		sea.set_shader_parameter("heading",heading)
	var track_x = launch.position.x+2.0
	var track_z = launch.position.z*.71
	if close_shot:
		camera.position=Vector3(3.21+track_x,2.14+.16*sin(t*.47),8.16+track_z-.34*sin(t*.3))+offset
		camera.look_at(Vector3(-1.22+track_x,1.48,-.5+track_z)+offset)
		camera.fov=40.
	else:
		camera.position=Vector3(-6.34+track_x,1.42+.18*sin(t*.47),10.57+track_z+.20*sin(t*.29))+offset
		camera.look_at(Vector3(.94+track_x,2.243,-1.36+track_z)+offset)
		camera.fov=41.
	surf.set_shader_parameter("time",t)
	crest.position=Vector3(launch.position.x,0,launch.position.z)
	crest.visible=after
	crest.rotation.y=yaw
	city.tick(t)
	for f in spray:
		f.cloud.global_transform=Transform3D(Basis(Vector3.UP,yaw),Vector3(launch.position.x,0,launch.position.z))
		f.sample(t,camera,.4 if fast else 1.)
		f.cloud.visible = after
	if not draw_mirror:return
	lens.environment = camera.environment
	lens.fov = camera.fov
	lens.far = camera.far
	lens.position = camera.position*Vector3(1,-1,1)
	lens.look_at(lens.position-camera.basis.z*Vector3(1,-1,1))


const Crest = """
shader_type spatial;
render_mode cull_disabled, unshaded, blend_mix, depth_draw_never;
uniform float time;
varying vec3 world_pos;
float hash(vec2 p) {
	vec3 q=fract(p.xyx*vec3(.1031,.1030,.0973));
	q+=dot(q,q.yzx+33.33);
	return fract((q.x+q.y)*q.z);
}
float n(vec2 p) {
	vec2 i=floor(p), f=fract(p);
	f=f*f*(3.-2.*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+1.),f.x),f.y);
}
float roll(vec2 p,vec2 k,float speed,float weight) {
	float angle=dot(p,k)-speed*time;
	float c=cos(angle), s=sin(angle);
	return weight*(s+.24*(1.-2.*c*c));
}
void vertex() {
	world_pos=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	vec2 p=world_pos.xz;
	float aft=UV.x, flank=UV.y;
	float crest=pow(sin(3.1416*flank),2.);
	float runoff=smoothstep(.02,.17,aft)*(1.-smoothstep(.48,1.,aft));
	float swell=roll(p,vec2(.82,2.4),1.81,.049)+roll(p,vec2(-1.04,3.8),2.39,.031)
		+roll(p,vec2(2.46,6.12),3.7,.014);
	VERTEX.y+=swell+crest*runoff*(.041+.138*n(vec2(31.*aft-time*9.,flank*.7)));
}
void fragment() {
	vec2 uv=UV;
	vec2 p=vec2(47.*uv.x-time*6.79,4.91*uv.y);
	float age=uv.x;
	float plume=1.-smoothstep(.31,1.,age);
	float crests=n(p)*.604+n(p*vec2(3.12,2.27)+vec2(.141*time,0.))*.39;
	float holes=n(p*vec2(2.4,6.3)+vec2(-.76*time,3.2));
	float veins=1.-smoothstep(.053,.169,abs(holes-.445));
	float milk=smoothstep(.5,.91,crests)*(.411+.589*veins);
	float edge=smoothstep(.014,.22,uv.y)*(1.-smoothstep(.41,.98,uv.y));
	float splash=smoothstep(.034,.12,age)*plume;
	float alpha=edge*splash*milk;
	vec3 reflection=vec3(.266,.402,.547)+vec3(.261,.199,.221)*holes;
	vec3 foam=mix(reflection,vec3(.82,.888,.946),smoothstep(.58,.91,crests));
	ALBEDO=foam;
	ALPHA=min(.949,alpha*1.78);
}
"""
var surf=G.shader(Crest)
var crest


func wave():
	var trail=G.new()
	for s in [-1,1]:
		for i in 83:
			var u=i/82.
			var x=2.14-10.24*u
			for j in 8:
				var v=j/7.
				var z=.887+.65*u+.91*v*(.38+u*1.46)
				var idx=trail.vertex(Vector3(x,.038,z*s),Vector3.UP,Color.WHITE,Vector2(u,v))
				if i and j:
					trail.face(idx-9,idx-8,idx)
					trail.face(idx-9,idx,idx-1)
	crest=trail.mount(self,surf,"BowWave",false)
	crest.layers=2
