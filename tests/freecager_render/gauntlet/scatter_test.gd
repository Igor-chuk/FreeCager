extends SceneTree
# Static split must preserve the complete resource buffer bit for bit, even
# for a mirrored basis, negative cells and user-defined per-instance channels.
func _initialize():
	var api:=Engine.get_singleton("CageGraphicsSettings")
	var source:=MultiMesh.new()
	source.transform_format=MultiMesh.TRANSFORM_3D
	source.use_colors=true
	source.use_custom_data=true
	source.mesh=BoxMesh.new()
	source.instance_count=7
	for i in 7:
		var x:float=[-4.1,-4.,-.01,0.,.5,4.,4.1][i]
		var basis:=Basis(Vector3.UP,i*.7).scaled(Vector3(-2,.5,1.3))
		source.set_instance_transform(i,Transform3D(basis,Vector3(x,i,0)))
		source.set_instance_color(i,Color(.11*i,.3,.2,1.))
		source.set_instance_custom_data(i,Color(.03,.07,.07*i,.2))
	var bytes:=source.buffer.to_byte_array()
	var split:Dictionary=api.partition_static_multimesh(source,4.,.06)
	assert(split.reason=="" and split.cells.size()==4)
	var seen:=[]
	for cell in split.cells:
		var mm:MultiMesh=cell.multimesh
		assert(mm.mesh==source.mesh and mm.use_colors and mm.use_custom_data)
		var data:=mm.buffer.to_byte_array()
		for j in mm.instance_count:
			var i:int=cell.source_indices[j]
			assert(not seen.has(i))
			seen.append(i)
			assert(bytes.slice(i*80,i*80+80)==data.slice(j*80,j*80+80))
			var tx:=source.get_instance_transform(i)
			assert(cell.coord.x==floori(tx.origin.x/4.))
			var padded:=tx*source.mesh.get_aabb().grow(.06)
			for k in 8:assert(mm.custom_aabb.grow(.0001).has_point(padded.get_endpoint(k)))
	assert(seen.size()==7 and source.buffer.to_byte_array()==bytes)
	assert(api.partition_static_multimesh(source,0.).reason=="parameters")
	assert(api.partition_static_multimesh(source,4.,0.,3).reason=="cell_budget")
	source.visible_instance_count=3
	assert(api.partition_static_multimesh(source,4.).reason=="prefix_or_custom_bounds")
	source.visible_instance_count=-1
	source.custom_aabb=source.mesh.get_aabb()
	assert(api.partition_static_multimesh(source,4.).cells.is_empty())
	print("STATIC PLACEMENT PASS")
	quit()
