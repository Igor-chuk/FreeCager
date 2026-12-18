extends SceneTree
## Explicit single-frame offline job for saved scenes. Does not edit project settings.
var stopping:=false

func _initialize():
	auto_accept_quit=false
	root.close_requested.connect(func():stopping=true)
	run.call_deferred()

func fail(reason:String):
	printerr("Final: ",reason)
	quit(2)

func run():
	var args:={}
	for raw in OS.get_cmdline_user_args():
		var pair:=raw.trim_prefix("--").split("=",true,1)
		args[pair[0]]=pair[1] if pair.size()==2 else true
	if not args.has("scene") or not args.has("out"):
		fail("Required --scene=res://path.tscn and --out=/absolute/empty/directory")
		return
	var path:=str(args.out)
	if not path.is_absolute_path() or DirAccess.make_dir_recursive_absolute(path)!=OK:
		fail("Cannot create output directory")
		return
	var checkpoint:=path.path_join("frame.fcfilm")
	var marker:=path.path_join("STOP")
	if FileAccess.file_exists(marker):
		fail("Remove STOP before continuing")
		return
	if FileAccess.file_exists(checkpoint) and not args.has("resume"):
		fail("Existing checkpoint. Pass --resume or choose another folder")
		return
	if FileAccess.file_exists(path.path_join("beauty.exr")) and not args.has("replace"):
		fail("Existing output. Pass --replace or use a new directory")
		return
	seed(int(args.get("seed",7450)))
	var packed:=load(str(args.scene)) as PackedScene
	if not packed:
		fail("Scene load failed")
		return
	var scene:=packed.instantiate()
	root.add_child(scene)
	current_scene=scene
	for frame in maxi(1,int(args.get("settle",3))):
		await process_frame
	var cam:=scene.get_node_or_null(str(args.camera)) as Camera3D if args.has("camera") else root.get_camera_3d()
	if not cam:
		fail("No active camera. Pass --camera=path/relative/to/scene")
		return
	var options:={"width":int(args.get("width",1920)),"height":int(args.get("height",1080)),
		"depth":int(args.get("depth",6)),"samples":int(args.get("samples",256)),"seed":int(args.get("seed",7450)),
		"noise":float(args.get("noise",.02)),"aperture":float(args.get("aperture",0.)),"focus":float(args.get("focus",5.)),
		"parallel":not args.has("serial")}
	var job:=CageFinalRenderer.new()
	var result:=job.begin(scene,cam,options)
	if result!=OK:
		fail("Capture failed with "+error_string(result))
		return
	if args.has("resume") and job.resume(checkpoint)!=OK:
		fail("Checkpoint incompatible or damaged. No output changed")
		return
	print("CAPTURE ",job.get_status())
	# Pause live simulation once the immutable snapshot is ready.
	paused=true
	var interval:=maxi(1,int(args.get("interval",60)))*1000
	var last:=Time.get_ticks_msec()
	while not job.step(128):
		var now:=Time.get_ticks_msec()
		stopping=stopping or FileAccess.file_exists(marker) or Input.is_key_pressed(KEY_ESCAPE)
		if stopping or now-last>=interval or args.has("pause-after-batch"):
			if job.checkpoint(checkpoint)!=OK:
				fail("Checkpoint write failed")
				return
			print("CHECKPOINT ",job.get_status())
			if stopping or args.has("pause-after-batch"):
				quit()
				return
			last=now
		await process_frame
	for layer in ["beauty","denoised","error","samples","depth","albedo","normal"]:
		var dest:=path.path_join(layer+".exr")
		if job.save_exr(dest+".writing.exr",layer)!=OK or DirAccess.rename_absolute(dest+".writing.exr",dest)!=OK:
			job.checkpoint(checkpoint)
			fail("Cannot write "+dest)
			return
	var report:=job.get_status()
	report["options"]=options
	var output:=FileAccess.open(path.path_join("report.json"),FileAccess.WRITE)
	if not output:
		fail("Cannot write report")
		return
	output.store_string(JSON.stringify(report,"  "))
	output.close()
	print("FINAL ",report)
	quit()
