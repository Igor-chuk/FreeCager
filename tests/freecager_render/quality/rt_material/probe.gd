extends SceneTree
# Reference patches: geometry wholly behind the camera, directly visible
# only through an ideal, neutral reflector. Colors are generated per corner,
# including one gradient. No raster replacement or manually drawn pixels.
var out:String
var direct:=false
var stage
var camera
var checks := 0
var failures := 0
const TINT:=Color(0.82,0.22,0.36)
const GREEN:=Color(0.24,0.83,0.32)

func _initialize():
    ProjectSettings.set_setting("rendering/cage/studio/play_status",false)
    ProjectSettings.set_setting("rendering/cage/studio/trace_edge_aa",false)
    out=OS.get_environment("CAGE_PROOF")
    CageGraphicsSettings.set_reflections_policy(CageGraphicsSettings.ON)
    CageGraphicsSettings.set_path_policy(CageGraphicsSettings.OFF)
    CageGraphicsSettings.set_quality(CageGraphicsSettings.PERFORMANCE)
    call_deferred("_test")

func register_tint(x:float,y:float,source:Color,srgb:bool,enabled:bool,emit:int=0,gradient:bool=false):
    var m=MeshInstance3D.new()
    var a=[]
    a.resize(Mesh.ARRAY_MAX)
    a[Mesh.ARRAY_VERTEX]=PackedVector3Array([Vector3(-1.33,-.83,0),Vector3(-1.33,.83,0),Vector3(1.33,.83,0),Vector3(1.33,-.83,0)])
    var r=GREEN if gradient else source
    a[Mesh.ARRAY_COLOR]=PackedColorArray([source,source,r,r])
    a[Mesh.ARRAY_NORMAL]=PackedVector3Array([Vector3.FORWARD,Vector3.FORWARD,Vector3.FORWARD,Vector3.FORWARD])
    a[Mesh.ARRAY_INDEX]=PackedInt32Array([0,2,1,2,0,3])
    a[Mesh.ARRAY_TEX_UV]=PackedVector2Array([Vector2(0,0),Vector2(0,1),Vector2(1,1),Vector2(1,0)])
    var material=StandardMaterial3D.new()
    material.vertex_color_use_as_albedo=enabled
    material.vertex_color_is_srgb=srgb
    material.cull_mode=BaseMaterial3D.CULL_DISABLED
    if emit:
        material.emission_enabled=true
        material.emission_operator=BaseMaterial3D.EMISSION_OP_MULTIPLY if emit==1 else BaseMaterial3D.EMISSION_OP_ADD
        material.emission_energy_multiplier=.19
        material.emission=Color.WHITE
    m.mesh=ArrayMesh.new()
    m.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,a)
    m.material_override=material
    stage.add_child(m)
    m.position=Vector3(x,y,4.0)
    return material

func probe_scene():
    stage=Node3D.new()
    stage.set_meta("_cage_scene_trace",2)
    root.add_child(stage)
    current_scene=stage
    camera=Camera3D.new()
    camera.current=true
    stage.add_child(camera)
    camera.position=Vector3(0,0,3)
    camera.fov=43
    var e=Environment.new()
    e.background_mode=Environment.BG_COLOR
    e.background_color=Color.BLACK
    e.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
    e.ambient_light_color=Color.WHITE
    e.ambient_light_energy=.55
    e.reflected_light_source=Environment.REFLECTION_SOURCE_DISABLED
    e.tonemap_mode=Environment.TONE_MAPPER_LINEAR
    camera.environment=e
    var surface=MeshInstance3D.new()
    surface.mesh=QuadMesh.new()
    surface.mesh.size=Vector2(5.,3.)
    surface.name="Mirror"
    surface.material_override=StandardMaterial3D.new()
    stage.add_child(surface)
    var control=register_tint(-3.13,1.05,TINT,true,true)
    register_tint(0.,1.05,TINT,false,true)
    register_tint(3.13,1.05,TINT,true,false)
    register_tint(-3.13,-1.05,TINT,true,true,0,true)
    register_tint(0.,-1.05,TINT,true,true,1)
    register_tint(3.13,-1.05,TINT,true,true,2)
    return control

func diff(a:Color,b:Color)->float:
    return maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))

func check(test:bool,label:String):
    checks+=1
    if not test:
        failures+=1
        printerr("FAIL ",label)

func image_after(label:String,frames:int):
    for i in frames:
        await RenderingServer.frame_post_draw
    var im=root.get_texture().get_image()
    var status=CageGraphicsSettings.get_status().get("runtime",{})
    print("RT ",label," ",status)
    if not direct:
        check(status.get("camera_color_composed",false) and status.get("scope",0)==3 and status.get("skipped_surfaces",1)==0,label+" Scene RT composed")
    if not out.is_empty():
        check(im.save_png(out.path_join(label+".png"))==OK,label+" save")
    return im

func sample(im:Image,x:float,y:float):
    var screen=camera.unproject_position(Vector3(x,y,4.0 if direct else -4.0))
    screen *= Vector2(im.get_size())/root.get_visible_rect().size
    return im.get_pixelv(Vector2i(screen))

func samples(im:Image):
    var values=[]
    for y in [1.05,-1.05]:
        for x in [-3.13,0.,3.13]:
            values.append(sample(im,x,y))
    print("SAMPLES ",values)
    var expected=[TINT.srgb_to_linear()*.55,TINT*.55,Color.WHITE*.55,TINT.srgb_to_linear().lerp(GREEN.srgb_to_linear(),.5)*.55,TINT.srgb_to_linear()*.55,TINT.srgb_to_linear()*.55+Color.WHITE*.19]
    for i in values.size():
        check(diff(values[i],expected[i].linear_to_srgb())<.041,"swatch %d: %s vs %s" % [i,values[i],expected[i].linear_to_srgb()])

    return values

func _test():
    if RenderingServer.get_current_rendering_method()!="forward_plus" or DisplayServer.get_name()=="headless":
        printerr("Requires a real Forward+ viewport (pass -- --allow-software-lab for explicit software testing)")
        quit(2)
        return
    var control=probe_scene()
    # Direct raster reference: turn around and hide the mirror, so the two
    # camera paths have the same object distances and opposite handedness.
    direct=true
    stage.get_node("Mirror").visible=false
    camera.position=Vector3(0,0,-3)
    camera.rotation.y=PI
    var reference=samples(await image_after("raster",6))
    direct=false
    camera.position=Vector3(0,0,3)
    camera.rotation.y=0.0
    stage.get_node("Mirror").visible=true
    stage.set_meta("_cage_scene_trace",3) # Scene RT
    var reflected=samples(await image_after("reflection",10))
    for j in reflected.size():
        check(diff(reference[j],reflected[j])<.04,"direct and reflected swatch %d"%j)
    control.vertex_color_use_as_albedo=false
    var plain=await image_after("uncolored",5)
    check(diff(sample(plain,-3.13,1.05),(Color.WHITE*.55).linear_to_srgb())<.04,"live toggle to uncolored")
    control.vertex_color_use_as_albedo=true
    control.vertex_color_is_srgb=false
    var linear=await image_after("linear",5)
    check(diff(sample(linear,-3.13,1.05),(TINT*.55).linear_to_srgb())<.04,"live toggle linear")
    # Repeat/clamp and albedo multiplication must survive the packed RGB
    # payload, including the offset first corner and negative clamp marker.
    var tex=Image.create(8,8,false,Image.FORMAT_RGBA8)
    var a=Color(.92,.56,.11)
    var b=Color(.17,.61,.8)
    tex.fill(b)
    tex.fill_rect(Rect2i(0,0,4,8),a)
    control.albedo_texture=ImageTexture.create_from_image(tex)
    control.albedo_color=Color(.86,.64,.90)
    control.uv1_offset=Vector3(.75,0.,0.)
    var base=TINT*control.albedo_color.srgb_to_linear()*.55
    for repeat in [false,true]:
        control.texture_repeat=repeat
        var coat=await image_after("repeat" if repeat else "clamp",6)
        var correct=(base*(a if repeat else b).srgb_to_linear()).linear_to_srgb()
        var observed=sample(coat,-3.13,1.05)
        check(diff(observed,correct)<.045,"textured repeat=%s: %s vs %s"%[repeat,observed,correct])
    print("CAGE_VERTEX_RT checks=",checks," failures=",failures)
    quit(1 if failures else 0)
