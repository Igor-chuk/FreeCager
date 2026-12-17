extends Node3D
const G = preload("geometry.gd")
const FX = preload("res://addons/cage_forge/take_builder.gd")
const water = preload("channel.gdshader")
var city
var sea
var mirror
var lens
var launch
var spray = []
var bright
var fast


func generate(economy):
	fast = economy
	boat()
	wave()
	sea = ShaderMaterial.new()
	sea.shader = water
	city=preload("harbor.gd").new()
	add_child(city)
	city.build(sea)
	var ocean = MeshInstance3D.new()
	ocean.mesh = PlaneMesh.new()
	ocean.mesh.size = Vector2(220,95)
	ocean.mesh.subdivide_width = 170
	ocean.mesh.subdivide_depth = 145
	ocean.mesh.material = sea
	ocean.position = Vector3(0,0,-32)
	ocean.layers=2
	ocean.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ocean)
	mirror = SubViewport.new()
	mirror.size = Vector2i(640,360) if fast else Vector2i(1120,630)
	mirror.world_3d = get_world_3d()
	mirror.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(mirror)
	lens = Camera3D.new()
	lens.cull_mask=1
	lens.current=true
	mirror.add_child(lens)
	sea.set_shader_parameter("planar",mirror.get_texture())


func boat():
	launch = preload("launch.gd").new()
	launch.name = "Linnet"
	add_child(launch)
	var recipe={"flows":[]}
	for s in [-1,1]:
		recipe.flows.append({"kind":"spray","origin":[1.16,.037,s*1.147],"wind":[-5.5,0,s*1.38],"speed":1.72,
			"radius":.227,"count":524,"life":.443,"floor_y":0,"size":.037,"opacity":.61,"color":"b7ceee","seed":51+s})
		recipe.flows.append({"kind":"foam","origin":[.14,.085,s*1.29],"wind":[-3.15,0,s*.7],"speed":.24,
			"radius":.43,"count":150,"life":1.68,"floor_y":0,"size":.262,"opacity":.41,"color":"c5ddff","seed":30+s})
		recipe.flows.append({"kind":"spray","origin":[-3.62,.028,s*.682],"wind":[-4.86,0,s*1.91],"speed":1.42,
			"radius":.32,"count":167,"life":.46,"floor_y":0,"size":.061,"opacity":.56,"color":"b2d8fa","seed":33+s})
	FX.response(recipe,{})
	for layer in recipe.flows:
		var f = FX.Effects.Flow.new(launch,layer)
		f.cloud.layers = 2
		spray.append(f)


func advance(t,camera,offset,after):
	if bright!=after:
		bright = after
		sea.set_shader_parameter("polished",after)
		mirror.render_target_update_mode = SubViewport.UPDATE_ALWAYS if after else SubViewport.UPDATE_DISABLED
	sea.set_shader_parameter("time",t)
	launch.position = Vector3(-2.0+t*2.99,.034+.043*sin(t*2.1),0)
	launch.rotation_degrees = Vector3(-2.+sin(t*2.7)*1.34,0.,4.12+cos(t*1.61)*1.16)
	sea.set_shader_parameter("vessel",Vector2(launch.position.x,launch.position.z))
	camera.position = Vector3(-7.9+t*3.27,1.91+.23*sin(t*.47),11.73+.25*sin(t*.29))+offset
	camera.look_at(Vector3(.95+t*2.88,2.631,-1.36)+offset)
	surf.set_shader_parameter("time",t)
	crest.position=Vector3(launch.position.x,0,launch.position.z)
	crest.visible=after
	city.tick(t)
	for f in spray:
		f.cloud.global_transform=Transform3D(Basis.IDENTITY,Vector3(launch.position.x,0,launch.position.z))
		f.sample(t,camera,.4 if fast else 1.)
		f.cloud.visible = after
	lens.environment = camera.environment
	lens.fov = camera.fov
	lens.far = camera.far
	lens.position = camera.position*Vector3(1,-1,1)
	lens.look_at(lens.position-camera.basis.z*Vector3(1,-1,1))


const Crest="""
shader_type spatial;
render_mode cull_disabled, unshaded, blend_mix, depth_draw_never;
uniform float time;
float hash(vec2 p){
	vec3 q=fract(p.xyx*vec3(.1031,.1030,.0973));
	q+=dot(q,q.yzx+33.33);
	return fract((q.x+q.y)*q.z);
}
float n(vec2 p){
	vec2 i=floor(p); vec2 f=fract(p); f=f*f*(3.-2.*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+1.),f.x),f.y);
}
void vertex(){
	float t=UV.x;
	float v=UV.y;
	float choppy=n(vec2(t*32.-time*6.,v*4.+time));
	float curl=sin(v*3.141)*(.02+.123*choppy+.062*sin(3.14*t));
	float fall=smoothstep(.0,.11,t)*(1.-smoothstep(.59,1.,t));
	VERTEX.y+=curl*fall;
}
void fragment(){
	vec2 p=vec2(52.*UV.x-time*9.,7.*UV.y+time);
	float f=n(p)+.57*n(p*2.7)+.21*n(p*5.3);
	float fold=smoothstep(.0,.44,UV.y)*(1.-smoothstep(.41,1.,UV.y));
	float fall=smoothstep(.0,.1,UV.x)*(1.-smoothstep(.67,1.,UV.x));
	float foam=smoothstep(.51,1.4,f);
	ALBEDO=mix(vec3(.29,.393,.698),vec3(.895,.883,1.),foam);
	ALPHA=clamp(1.36*fold*fall*foam*(1.-UV.x*.4),0.,.86);
}
"""
var surf=G.shader(Crest)
var crest


func wave():
	var trail=G.new()
	for s in [-1,1]:
		for i in 83:
			var u=i/82.
			var x=1.89-8.75*u
			for j in 8:
				var v=j/7.
				var z=.756+.61*u+.84*v*(.39+u*1.45)
				var idx=trail.vertex(Vector3(x,.029,z*s),Vector3.UP,Color.WHITE,Vector2(u,v))
				if i and j:
					trail.face(idx-9,idx-8,idx)
					trail.face(idx-9,idx,idx-1)
	crest=trail.mount(self,surf,"BowWave",false)
	crest.layers=2
