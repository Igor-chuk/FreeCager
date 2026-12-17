@tool
extends RefCounted
## Pooled particles. A seeded birth schedule plus closed-form trajectories
## allow frame jumps in either direction without warming up a simulation.
const SPRITE = """
shader_type spatial;
render_mode cull_disabled, unshaded, depth_draw_never, blend_mix;
uniform int kind = 0;
uniform sampler2D depth_map : hint_depth_texture, repeat_disable, filter_nearest;
varying vec4 tint;
void vertex() {
	tint=COLOR;
	float angle=INSTANCE_CUSTOM.x;
	vec2 p=VERTEX.xy * vec2(INSTANCE_CUSTOM.y,INSTANCE_CUSTOM.z);
	p=mat2(vec2(cos(angle),sin(angle)),vec2(-sin(angle),cos(angle))) * p;
	MODELVIEW_MATRIX=mat4(vec4(1.,0.,0.,0.),vec4(0.,1.,0.,0.),vec4(0.,0.,1.,0.),MODELVIEW_MATRIX[3]);
	VERTEX.xy=p;
}
void fragment() {
	vec2 p=UV*2.0-1.0;
	float l=length(p);
	float a=1.-smoothstep(0.15,1.,l);
	if(kind==1){
		float d=length(vec2(p.x*1.1,p.y*(1.+abs(p.x)*0.45)));
		a=(1.-smoothstep(.75,1.,d))*(.84+.16*smoothstep(.04,.1,abs(p.x)));
	}
	if(kind==2){ a=1.-smoothstep(.46,1.,l); }
	if(kind==3){ a=smoothstep(.42,.75,l)*(1.-smoothstep(.74,1.,l)); }
	float z=textureLod(depth_map,SCREEN_UV,0.).x;
	vec3 ndc=vec3(SCREEN_UV*2.-1.,z);
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ndc.z=ndc.z*2.-1.;
	#endif
	vec4 view=INV_PROJECTION_MATRIX*vec4(ndc,1.);
	float fade=smoothstep(0.,.09,VERTEX.z-view.z/view.w);
	ALBEDO=tint.rgb;
	ALPHA=tint.a*a*fade;
}
"""
const TYPES = ["dust","leaves","spray","foam"]
var config
var cloud
var batch
var slots = []
var shader_material
var source
var wind
var rng = RandomNumberGenerator.new()
var kind


func _init(parent, settings):
	config = settings
	kind = TYPES.find(settings.kind)
	var shader = Shader.new()
	shader.code = SPRITE
	shader_material = ShaderMaterial.new()
	shader_material.shader = shader
	shader_material.set_shader_parameter("kind",kind)
	var quad = QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = shader_material
	batch = MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.use_colors = true
	batch.mesh = quad
	batch.instance_count = int(config.count)
	cloud = MultiMeshInstance3D.new()
	cloud.name = "Flow_"+settings.kind
	cloud.multimesh = batch
	cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(cloud,true)
	source = Vector3(config.origin[0],config.origin[1],config.origin[2])
	wind = Vector3(config.wind[0],config.wind[1],config.wind[2])
	rng.seed = int(config.seed)
	for i in batch.instance_count:
		var az = rng.randf_range(-PI,PI)
		var d = Vector3(cos(az),0,sin(az))*sqrt(rng.randf())
		var v = d*rng.randf_range(0.3,1.3)+Vector3.UP*rng.randf_range(0.5,1.4)
		var color = Color(config.color).srgb_to_linear()
		var tint = rng.randf_range(0.6,1.15)
		color = Color(color.r*tint,color.g*tint,color.b*tint)
		slots.append({"d":d,"v":v,"phase":rng.randf(),"spin":rng.randf_range(-4.5,4.5),"tint":color,"size":rng.randf_range(0.55,1.55)})


func sample(t, view = null, ratio = 1.0):
	var time = t-config.start
	cloud.visible = time >= 0 and (not config.burst or time <= config.life)
	if not cloud.visible:
		return
	var count = clampi(int(slots.size()*ratio),0,slots.size())
	var sort_axis = view.global_basis.z if view else Vector3.BACK
	var local_to_camera = view.global_basis.transposed() if view else Basis.IDENTITY
	if view and cloud.is_inside_tree():
		sort_axis = cloud.global_basis.transposed()*sort_axis
		local_to_camera *= cloud.global_basis
	var points = []
	for i in count:
		var s = slots[i]
		var u = time/config.life
		u = (u-s.phase*0.2)*1.25 if config.burst else fposmod(u+s.phase,1.0)
		if u <= 0 or u >= 1:
			continue
		var age = u*config.life
		var p = source+s.d*config.radius
		var width = config.size*s.size
		var height = width
		var alpha = config.opacity*smoothstep(0,0.12,u)*(1-smoothstep(0.55,1,u))
		var angle = s.phase*TAU+s.spin*age
		var gust = sin(time*1.35+s.d.dot(Vector3.ONE))*0.22+1.0
		p += wind*age*gust
		p += Vector3(-s.d.z,0,s.d.x)*config.swirl*sin(PI*u)*age
		match kind:
			0:
				p += s.v*config.speed*sqrt(age)
				width *= 1+2*u
				height = width
			1:
				p.y -= config.speed*age
				p += Vector3(sin(angle),0,cos(angle))*width*1.6
				width *= 0.4+0.35*cos(angle)
				angle *= 0.45
			2:
				p += s.v*config.speed*age
				p.y -= 4.905*age*age
				# Short shutter streaks align with projected velocity. Do
				# not leave a picket of vertical marks as the camera pans.
				var velocity = wind*gust+s.v*config.speed-Vector3.UP*9.81*age
				var plane = local_to_camera*velocity
				angle = atan2(-plane.x,plane.y) if plane.length_squared()>.000001 else .0
				width *= .57
				height *= clampf(.6+Vector2(plane.x,plane.y).length()*.119,.65,1.65)
				if p.y<config.floor_y:
					continue
			3:
				p += s.d*config.speed*age
				height *= 0.24
				width *= 1.0+2.5*u
				angle = s.spin*0.018
		p.y = maxf(config.floor_y,p.y)
		points.append([p.dot(sort_axis),p,Color(s.tint,alpha),Color(angle,width,height,1)])
	points.sort_custom(func(a,b): return a[0]<b[0])
	batch.visible_instance_count = points.size()
	for i in points.size():
		var a = points[i]
		batch.set_instance_transform(i,Transform3D(Basis.IDENTITY,a[1]))
		batch.set_instance_color(i,a[2])
		batch.set_instance_custom_data(i,a[3])
