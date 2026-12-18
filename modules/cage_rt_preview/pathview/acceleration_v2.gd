extends RefCounted
## Owned exclusively by the effect's render thread. A successful generation
## replaces one scene at a time. RenderingDevice defers in-flight RID deletion.
var bottom:Dictionary={}
var local_trees:Dictionary={}
var last:Dictionary={}
var resident:=PackedByteArray()
const RECORD_BYTES:=160
var native:=false
var totals:={"blas_builds":0,"local_bvh_builds":0,"top_builds":0,"uploads":0,"uploaded_bytes":0}

func clear(fx)->void:
	# The owner releases its TLAS before any of the referenced BLAS.
	for pair in bottom.values():fx._free(pair)
	bottom.clear()
	local_trees.clear()
	last.clear()
	resident=PackedByteArray()

func _storage(fx,next:Dictionary,name:String,bytes:PackedByteArray)->bool:
	if bytes.is_empty():return false
	var buffer:RID=fx._rd.storage_buffer_create(bytes.size(),bytes)
	if not buffer.is_valid():return false
	next[name]=buffer
	totals.uploads+=1
	totals.uploaded_bytes+=bytes.size()
	return true

func _native(fx,next:Dictionary,p:Dictionary)->bool:
	for proto in p.prototypes:
		if bottom.has(proto.key):continue
		var pair:Dictionary={}
		bottom[proto.key]=pair
		var v:PackedFloat32Array=proto.positions
		var vb:RID=fx._rd.vertex_buffer_create(v.size()*4,v.to_byte_array(),RenderingDevice.BUFFER_CREATION_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT)
		if not vb.is_valid():return false
		pair["vb"]=vb
		var geom:=RDAccelerationStructureGeometry.new()
		geom.vertex_count=int(v.size()/3.0)
		geom.vertex_stride=12
		geom.vertex_format=RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT
		geom.vertex_buffer=vb
		geom.flags=RenderingDevice.ACCELERATION_STRUCTURE_GEOMETRY_OPAQUE_BIT
		var blas:RID=fx._rd.blas_create([geom],0)
		if not blas.is_valid():return false
		pair["blas"]=blas
		if fx._rd.blas_build(blas)!=OK:return false
		totals.blas_builds+=1
	var sbt:RID=fx._rd.hit_sbt_create(fx._global.rt_pipe,1)
	if not sbt.is_valid():return false
	next["sbt"]=sbt
	var slot:int=fx._rd.hit_sbt_range_alloc(sbt,1)
	if slot==0 or fx._rd.hit_sbt_range_update(sbt,slot,0,[0])!=OK:return false
	var instances:Array[RDAccelerationStructureInstance]=[]
	for i in p.transforms.size():
		var rec:=RDAccelerationStructureInstance.new()
		rec.blas=bottom[p.keys[p.layout[i]]].blas
		rec.id=i
		rec.mask=255 # Full layer bits stay in binding 1 for any-hit filtering.
		rec.transform=p.transforms[i]
		rec.hit_sbt_range=slot
		instances.append(rec)
	var tlas:RID=fx._rd.tlas_create(instances.size(),0)
	if not tlas.is_valid():return false
	next["tlas"]=tlas
	return fx._rd.tlas_build(tlas,instances)==OK

func _compute(fx,next:Dictionary,p:Dictionary,geometry_changed:bool)->bool:
	var start:=Time.get_ticks_usec() if fx._profiling else 0
	# Each top-level input consists of min, max and centre. The existing
	# builder produces their exact union and stores the original slot ID.
	var top:PackedByteArray=CageGraphicsSettings.build_compute_bvh(p.bounds)
	if top.is_empty():return false
	if not geometry_changed and last.records==p.stats.records and fx._scene.has("bvh"):
		# The median builder's node count depends only on the leaf count.
		# Keep the entire static suffix resident for rigid updates.
		if fx._profiling:fx._render_us.cpu_bvh=Time.get_ticks_usec()-start
		if fx._rd.buffer_update(fx._scene.bvh,0,top.size(),top)!=OK:return false
		totals.uploads+=1
		totals.uploaded_bytes+=top.size()
		return true
	var table:=top.size()
	top.resize(table+p.keys.size()*16)
	for i in p.keys.size():
		var key:int=p.keys[i]
		if not local_trees.has(key):
			var bytes:PackedByteArray=CageGraphicsSettings.build_compute_bvh(p.prototypes[i].positions)
			if bytes.is_empty():return false
			local_trees[key]=bytes
			totals.local_bvh_builds+=1
		top.encode_u32(table+i*16,int(top.size()/16.0))
		top.append_array(local_trees[key])
	if fx._profiling:fx._render_us.cpu_bvh=Time.get_ticks_usec()-start
	return _storage(fx,next,"bvh",top)

# Compare against the last successful render-thread upload, even if the
# producer has published (and superseded) intermediate packets. A single
# aligned span bounds submission overhead for scattered edits.
func _bindings(fx,next:Dictionary,bytes:PackedByteArray)->bool:
	if resident.size()!=bytes.size() or not fx._scene.has("colors"):
		if not _storage(fx,next,"colors",bytes):return false
		resident=bytes
		return true
	var lo:=0
	var hi:=bytes.size()
	for step in [256*RECORD_BYTES,RECORD_BYTES]:
		while lo+step<=hi and resident.slice(lo,lo+step)==bytes.slice(lo,lo+step):lo+=step
		while hi-step>=lo and resident.slice(hi-step,hi)==bytes.slice(hi-step,hi):hi-=step
	if hi==lo:return true
	if fx._rd.buffer_update(fx._scene.colors,lo,hi-lo,bytes.slice(lo,hi))!=OK:return false
	totals.uploads+=1
	totals.uploaded_bytes+=hi-lo
	resident=bytes
	return true

func prepare(fx,state:Dictionary,use_native:bool)->bool:
	var p:Dictionary=state.packet
	var s:Dictionary=p.stats
	if native!=use_native:
		fx._free(fx._scene)
		clear(fx)
		native=use_native
	var geometry_changed:bool=last.get("geometry",-1)!=s.geometry
	var top_changed:bool=geometry_changed or last.get("transform",-1)!=s.transform
	var next:Dictionary={}
	var ok:bool=s.records>0 and s.records<=131072 and p.rows.size()==s.records*40 and p.attributes.size()==s.prototype_triangles*24
	if ok and (last.get("bindings",-1)!=s.bindings or last.get("lights",-1)!=state.light_version):
		var bytes:PackedByteArray=p.rows.to_byte_array()
		if not state.light_table.is_empty():bytes.append_array(state.light_table.to_byte_array())
		ok=_bindings(fx,next,bytes)
	if ok and last.get("attributes",-1)!=s.attributes:ok=_storage(fx,next,"normals",p.attributes.to_byte_array())
	if ok and last.get("atlas",-1)!=s.atlas:
		var texels:PackedByteArray=state.texels
		if texels.is_empty():texels=PackedByteArray([255,255,255,255])
		ok=_storage(fx,next,"texels",texels)
	if ok and top_changed:
		ok=_native(fx,next,p) if native else _compute(fx,next,p,geometry_changed)
		if ok:totals.top_builds+=1
	if not ok:
		fx._free(next)
		fx._free(fx._scene)
		clear(fx)
		return false
	var retired:Dictionary={}
	for k in next:
		if fx._scene.has(k):retired[k]=fx._scene[k]
		fx._scene[k]=next[k]
	fx._free(retired)
	if geometry_changed:
		var keep:Dictionary={}
		for key in p.keys:keep[key]=true
		for key in bottom.keys():
			if not keep.has(key):
				fx._free(bottom[key])
				bottom.erase(key)
		for key in local_trees.keys():
			if not keep.has(key):local_trees.erase(key)
	last=s.duplicate()
	last["lights"]=state.light_version
	return true
