@tool
extends RefCounted
## Each contact creates a relative, continuous displacement over the authored
## mesh, including its new cut faces. Gradients transform normals & tangents.
## All points at the same XY receive the same displacement on both sides of
## a seam, unlike rigid translations of attached fragments.
static func attach(source,cell,events,box,settings):
	if events.is_empty() or settings.flex<=0.:return source
	var result=ArrayMesh.new()
	result.blend_shape_mode=Mesh.BLEND_SHAPE_MODE_RELATIVE
	for i in events.size():
		result.add_blend_shape("Pulse"+str(i))
	var radius=settings.radius*minf(box.size.x,box.size.y)
	var inv=1./(radius*radius)
	var bound=0.
	for i in source.get_surface_count():
		var data=source.surface_get_arrays(i)
		var shapes:Array[Array]=[]
		for event in events:
			var shape=[]
			shape.resize(Mesh.ARRAY_MAX)
			var vertices=PackedVector3Array()
			var normals=PackedVector3Array()
			var tangents=PackedFloat32Array()
			var point=box.position+Vector3(event.u,event.v,0)*box.size
			var amplitude=minf(event.force*settings.flex,radius*.61)
			bound=maxf(bound,amplitude)
			for k in data[Mesh.ARRAY_VERTEX].size():
				var p=data[Mesh.ARRAY_VERTEX][k]+cell.origin-point
				var d=Vector2(p.x,p.y)
				var offset=-amplitude*exp(-d.length_squared()*inv)
				var slope=-2.*d*offset*inv
				vertices.append(Vector3(0,0,offset))
				var n=data[Mesh.ARRAY_NORMAL][k]
				normals.append((n-Vector3(slope.x,slope.y,0)*n.z).normalized()-n)
				if data[Mesh.ARRAY_TANGENT]!=null:
					var f=data[Mesh.ARRAY_TANGENT]
					var t=Vector3(f[4*k],f[4*k+1],f[4*k+2])
					var tangent=(t+Vector3.BACK*slope.dot(Vector2(t.x,t.y))).normalized()-t
					tangents.append_array(PackedFloat32Array([tangent.x,tangent.y,tangent.z,0.]))
			shape[Mesh.ARRAY_VERTEX]=vertices
			shape[Mesh.ARRAY_NORMAL]=normals
			if tangents:shape[Mesh.ARRAY_TANGENT]=tangents
			shapes.append(shape)
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data,shapes)
		result.surface_set_material(i,source.surface_get_material(i))
	result.custom_aabb=source.get_aabb().grow(bound*events.size())
	return result


static func animate(node,events,seconds,fps):
	for i in node.get_blend_shape_count():
		var age=maxf(.0,seconds-float(events[i].frame)/fps)
		node.set_blend_shape_value(i,exp(-age*5.)*sin(age*22.))
