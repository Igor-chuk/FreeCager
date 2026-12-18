extends RefCounted
## Compact batched surfaces shared by both environments. All dimensions in metres.
var points = PackedVector3Array()
var normals = PackedVector3Array()
var colors = PackedColorArray()
var uv = PackedVector2Array()
var indices = PackedInt32Array()


func vertex(p, n, c, tex = Vector2.ZERO):
	points.append(p)
	normals.append(n)
	colors.append(c)
	uv.append(tex)
	return points.size()-1


func face(a,b,c):
	indices.append_array(PackedInt32Array([a,c,b]))


func tri(a,b,c,color):
	var n = (b-a).cross(c-a).normalized()
	var i = vertex(a,n,color)
	vertex(b,n,color)
	vertex(c,n,color)
	face(i,i+1,i+2)


func quad(a,b,c,d,color):
	var n = (b-a).cross(c-a).normalized()
	var i = vertex(a,n,color,Vector2(0,0))
	vertex(b,n,color,Vector2(1,0))
	vertex(c,n,color,Vector2(1,1))
	vertex(d,n,color,Vector2(0,1))
	face(i,i+1,i+2)
	face(i,i+2,i+3)


func box(p, extent, tint):
	var x = Vector3.RIGHT*extent.x*0.5
	var y = Vector3.UP*extent.y*0.5
	var z = Vector3.BACK*extent.z*0.5
	for k in [1,-1]:
		var a = x*k
		var b = y*k
		var c = z*k
		quad(p-a-y+c,p+a-y+c,p+a+y+c,p-a+y+c,tint)
		quad(p+a-y+c,p+a-y-c,p+a+y-c,p+a+y+c,tint)
		quad(p-x+b+c,p+x+b+c,p+x+b-c,p-x+b-c,tint)


func tube(a,b,r,s,tint,segments=8):
	var line = (b-a).normalized()
	var x = line.cross(Vector3.RIGHT if absf(line.x)<0.92 else Vector3.UP).normalized()
	var y = line.cross(x)
	var start = points.size()
	for i in segments:
		var theta = TAU*i/segments
		var n = x*cos(theta)+y*sin(theta)
		vertex(a+n*r,n,tint,Vector2(float(i)/segments,0))
		vertex(b+n*s,n,tint,Vector2(float(i)/segments,1))
		var j = start+i*2
		var k = start+((i+1)%segments)*2
		face(j,k,j+1)
		face(k,k+1,j+1)


func sprig(a, b, side, bottom, top, amount = 0.7):
	var n = side.cross(b-a).normalized()
	if n.y<0:
		n = -n
	n = n.lerp(Vector3.UP,0.28).normalized()
	var i = vertex(a-side,n,bottom,Vector2(0,0))
	vertex(a+side,n,bottom,Vector2(1,0))
	vertex(b,n,top,Vector2(0.5,amount))
	face(i,i+1,i+2)


func bake(mat):
	var mesh = ArrayMesh.new()
	var a = []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = points
	a[Mesh.ARRAY_NORMAL] = normals
	a[Mesh.ARRAY_COLOR] = colors
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,a)
	mesh.surface_set_material(0,mat)
	return mesh


func mount(parent,mat,id,shadow=true):
	if not points:
		return null
	var obj = MeshInstance3D.new()
	obj.name = id
	obj.mesh = bake(mat)
	if not shadow:
		obj.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(obj)
	return obj


func scatter(parent,mat,id,instances,shadow=true,cell_size=0.,displacement=0.):
	if not instances:
		return
	var mm = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = bake(mat)
	mm.instance_count = instances.size()
	for i in instances.size():
		mm.set_instance_transform(i,instances[i][0])
		mm.set_instance_color(i,instances[i][1])
	# Keep the original PRNG order. Split the fully built static buffer only
	# when requested, falling back atomically on unsupported editors or data.
	if cell_size>0. and Engine.has_singleton("CageGraphicsSettings"):
		var api=Engine.get_singleton("CageGraphicsSettings")
		if api.has_method("partition_static_multimesh"):
			var result=api.partition_static_multimesh(mm,cell_size,displacement)
			if not result.cells.is_empty():
				for group in result.cells:
					var tag="%s_%d_%d"%[id,group.coord.x,group.coord.y]
					_mount_group(parent,tag,group.multimesh,shadow,group.source_indices)
				return
			push_warning("Static scatter retained original batch: "+result.reason)
	_mount_group(parent,id,mm,shadow,PackedInt32Array())


func _mount_group(parent,id,mm,shadow,indices):
	var item = MultiMeshInstance3D.new()
	item.name = id
	item.multimesh = mm
	if not indices.is_empty():item.set_meta("cage_source_indices",indices)
	if not shadow:
		item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(item)


static func standard(rough = 0.8, metal = 0.0, glow = 0.0):
	var mat = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = rough
	mat.metallic = metal
	if glow > 0:
		mat.emission_enabled = true
		mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
		mat.emission = Color.WHITE
		mat.emission_energy_multiplier = glow
	return mat


static func shader(text):
	var m = ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = text
	return m
