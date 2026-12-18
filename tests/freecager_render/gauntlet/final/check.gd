extends SceneTree
var stage:=Node3D.new()
var camera:=Camera3D.new()
var out:=OS.get_environment("FILM_DIR")
var options:={"width":64,"height":40,"samples":16,"depth":4,"seed":97,"noise":0.,
	"sky":Color(.23,.36,.6),"ground":Color(.04,.04,.05)}
var failures:Array=[]

func _initialize():
	run.call_deferred()

func check(ok:bool,what:String):
	if not ok:
		failures.append(what)
		printerr("FAIL ",what)

func shape(at:Vector3,size:Vector3,c:Color,metal:=0.,power:=0.,ball:=false):
	var obj:=MeshInstance3D.new()
	if ball:
		var b:=SphereMesh.new()
		b.rings=10
		b.radial_segments=18
		obj.mesh=b
		obj.scale=size
	else:
		var b:=BoxMesh.new()
		b.size=size
		obj.mesh=b
	obj.position=at
	var mat:=StandardMaterial3D.new()
	mat.albedo_color=c
	mat.roughness=.35
	mat.metallic=metal
	if power>0:
		mat.emission_enabled=true
		mat.emission=c
		mat.emission_energy_multiplier=power
	obj.material_override=mat
	stage.add_child(obj)
	return obj

func new_job():
	var job:=CageFinalRenderer.new()
	var result:=job.begin(stage,camera,options)
	if result!=OK:
		printerr("Cannot start ",result)
		quit(3)
		return null
	return job

func finish(job:CageFinalRenderer):
	while not job.step(256):pass

func run():
	root.add_child(stage)
	stage.add_child(camera)
	camera.position=Vector3(0,1.3,4)
	camera.look_at(Vector3(0,.96,0))
	camera.fov=39.
	shape(Vector3(0,-.05,0),Vector3(9,.1,9),Color(.74,.7,.62))
	shape(Vector3(0,1,-1.7),Vector3(5,3,.1),Color(.74,.77,.85))
	shape(Vector3(.83,.66,-.3),Vector3.ONE*1.32,Color(.96,.69,.32),.93,0.,true)
	shape(Vector3(-.72,.47,.03),Vector3.ONE*.94,Color(.11,.47,.85),0.,0.,true)
	var lamp=shape(Vector3(-.5,2.1,-.82),Vector3(1,.15,.65),Color(1,.82,.59),0.,14.)
	var file:=out+"/frame.fcfilm"
	var job:CageFinalRenderer=new_job()
	if not job:return
	if "--interrupt" in OS.get_cmdline_user_args():
		job.step(61)
		check(job.checkpoint(file)==OK,"first checkpoint")
		job.step(12)
		check(job.checkpoint(file)==OK,"replace checkpoint")
		print("PAUSED ",job.get_status())
		quit(int(not failures.is_empty()))
		return
	check(job.resume(file)==OK and job.get_status().tile==33,"resume across processes")
	finish(job)
	var original:=job.get_image()
	var result:=job.get_status()
	print("FINAL ",result)
	check(result.linear_samples==64*40*16 and result.sampled_emitter_triangles==12,"sample and emitter counts")
	options.parallel=false
	var other=new_job()
	finish(other)
	check(original.get_data()==other.get_image().get_data(),"raw identity")
	options.parallel=true
	var bad:=FileAccess.get_file_as_bytes(file)
	bad[117]^=1
	FileAccess.open(file+".bad",FileAccess.WRITE).store_buffer(bad)
	check(other.resume(file+".bad")!=OK and other.get_image().get_data()==original.get_data(),"corruption and atomic load")
	camera.position.x+=.1
	check(new_job().resume(file)!=OK,"changed camera")
	camera.position.x-=.1
	lamp.material_override.emission_energy_multiplier=10
	check(new_job().resume(file)!=OK,"changed emission")
	lamp.material_override.emission_energy_multiplier=14
	for layer in ["beauty","denoised","error","samples","depth","normal","albedo"]:
		check(job.save_exr(out+"/"+layer+".exr",layer)==OK,"save "+layer)
	var loaded:=Image.load_from_file(out+"/beauty.exr")
	var maximum:=0.
	if loaded:
		for y in 40:
			for x in 64:maximum=maxf(maximum,loaded.get_pixel(x,y).r)
	check(loaded!=null and maximum>1 and loaded.get_data()==original.get_data(),"linear EXR round trip")
	print("HDR MAX ",maximum)
	options.samples=128
	options.seed=1111
	var reference=new_job()
	finish(reference)
	var ref:Image=reference.get_image()
	var filtered:=job.get_image("denoised")
	check(reference.save_exr(out+"/reference.exr")==OK,"reference EXR")
	var errors:=[]
	for im in [original,filtered]:
		var acc:=0.
		for y in 40:
			for x in 64:
				var d:Color=im.get_pixel(x,y)-ref.get_pixel(x,y)
				acc+=d.r*d.r+d.g*d.g+d.b*d.b
		errors.append(sqrt(acc/(64*40*3)))
		var preview:Image=im.duplicate()
		preview.convert(Image.FORMAT_RGBA8)
		preview.linear_to_srgb()
		preview.save_png(out+"/preview%d.png"%errors.size())
	print("LINEAR RMSE ",errors)
	check(errors[1]<errors[0],"denoised linear RMSE")
	options.noise=.05
	options.samples=48
	var adaptive=new_job()
	finish(adaptive)
	var st:Dictionary=adaptive.get_status()
	check(st.converged_pixels>0 and st.linear_samples<48*64*40,"adaptive convergence")
	print("ADAPTIVE ",st)
	# Freeze built-in water with an arbitrary object transform.
	var pool:=CageWaterSurface3D.new()
	pool.set_animate(false)
	pool.set_surface_size(Vector2(4,4))
	pool.set_wave_amplitude(.19)
	pool.set_wave_time(.45)
	pool.position=Vector3(0,.27,1)
	pool.rotation.y=.72
	stage.add_child(pool)
	options.samples=2
	var first=new_job()
	finish(first)
	check(first.get_status().wave_bindings==1 and first.get_status().wave_triangles>0,"built-in water captured")
	pool.set_wave_time(1.48)
	var second=new_job()
	finish(second)
	check(first.get_image("depth").get_data()!=second.get_image("depth").get_data(),"animated water geometry")
	check(first.get_status().fingerprint!=second.get_status().fingerprint,"frozen wave time in checkpoint key")
	print("WATER ",second.get_status().wave_triangles)
	var report={"fixed":result,"adaptive":st,"failures":failures,"raw_rmse":errors[0],"denoised_rmse":errors[1],"exr_max":maximum}
	FileAccess.open(out+"/report.json",FileAccess.WRITE).store_string(JSON.stringify(report,"  "))
	print("FINAL CHECK ",failures)
	quit(int(not failures.is_empty()))
