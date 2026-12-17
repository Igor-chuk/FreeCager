extends SceneTree
## Real-window pixel test: authored display values, opt-out linear values,
## standard source_color uniform/texture, and untouched emission and alpha.
const TEST := Color(0.48, 0.28, 0.72)
const LITERAL := "vec3(0.48, 0.28, 0.72)"
var cam: Camera3D
var env: Environment
var checks := 0
var failures := 0
var centers: Array[Vector2i] = []

func _initialize() -> void:
    call_deferred("_test")

func check(ok: bool, label: String) -> void:
    checks += 1
    if not ok:
        failures += 1
        printerr("FAIL ", label)

func near(a: Color, b: Color, label: String, e := 0.023) -> void:
    check(maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b))) <= e, label+" observed="+str(a)+" expected="+str(b))

func pane(body: String, authored := false, lit := false, uniforms := "") -> ShaderMaterial:
    var mesh := MeshInstance3D.new()
    var quad := QuadMesh.new()
    quad.size = Vector2(0.78,1.3)
    mesh.position = Vector3((centers.size()-4.0)*0.87,0,0)
    var mat := ShaderMaterial.new()
    var shader := Shader.new()
    var modes := "cull_disabled" + ("" if lit else ", unshaded") + (", authored_srgb" if authored else "")
    shader.code = "shader_type spatial;\nrender_mode "+modes+";\n"+uniforms+"\nvoid fragment() { "+body+" }"
    mat.shader = shader
    quad.material = mat
    mesh.mesh = quad
    current_scene.add_child(mesh)
    centers.append(Vector2i(cam.unproject_position(mesh.global_position)))
    return mat

func sky(annotated: bool, half_pass := false) -> void:
    var sky_shader := Shader.new()
    var modes := "disable_fog" + (", authored_srgb" if annotated else "") + (", use_half_res_pass" if half_pass else "")
    var body := ("AT_HALF_RES_PASS ? "+LITERAL+" : HALF_RES_COLOR.rgb") if half_pass else LITERAL
    sky_shader.code = "shader_type sky;\nrender_mode "+modes+";\nvoid sky(){ COLOR = "+body+"; }"
    var sky_material := ShaderMaterial.new()
    sky_material.shader = sky_shader
    var dome := Sky.new()
    dome.sky_material = sky_material
    dome.radiance_size = Sky.RADIANCE_SIZE_32
    env.sky = dome

func capture(label: String) -> Array[Color]:
    for i in 6:
        await RenderingServer.frame_post_draw
    var image := root.get_texture().get_image()
    var values: Array[Color] = []
    for c in centers:
        values.append(image.get_pixelv(c))
    values.append(image.get_pixel(image.get_width()/2, image.get_height()/8))
    print("AUTHORED_SRGB ", label," ",values)
    var path := OS.get_environment("CAGE_PROOF")
    if not path.is_empty():
        check(image.save_png(path.path_join(label+".png"))==OK, "save "+label)
    return values

func _test() -> void:
    var method:=RenderingServer.get_current_rendering_method()
    print("OUTPUT ",method," ",RenderingServer.get_video_adapter_name())
    if DisplayServer.get_name()=="headless" or method not in ["gl_compatibility","forward_plus","mobile"]:
        printerr("A real GL or RenderingDevice window is required")
        quit(2)
        return
    var stage := Node3D.new()
    root.add_child(stage)
    current_scene = stage
    stage.set_meta("_cage_scene_trace",2)
    cam = Camera3D.new()
    stage.add_child(cam)
    cam.position.z = 3.0
    cam.current = true
    cam.projection = Camera3D.PROJECTION_ORTHOGONAL
    cam.size = 4.8
    env = Environment.new()
    env.background_mode = Environment.BG_SKY
    env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
    env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
    env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
    cam.environment = env
    sky(false)
    pane("ALBEDO="+LITERAL+";")
    pane("ALBEDO="+LITERAL+";",true)
    pane("ALBEDO=tint.rgb;",false,false,"uniform vec4 tint:source_color;").set_shader_parameter("tint", TEST)
    var im:=Image.create(2,2,false,Image.FORMAT_RGBA8)
    im.fill(TEST)
    pane("ALBEDO=texture(paint, UV).rgb;",false,false,"uniform sampler2D paint:source_color;").set_shader_parameter("paint",ImageTexture.create_from_image(im))
    for annotated in [false,true]:
        pane("ALBEDO=vec3(0.0); EMISSION=vec3(0.23,0.65,2.1);",annotated,true)
    pane("ALBEDO=tint.rgb; ALPHA=0.36;",false,false,"uniform vec4 tint:source_color;").set_shader_parameter("tint",Color(0.85,0.40,0.21))
    pane("ALBEDO=vec3(0.85,0.40,0.21); ALPHA=0.36;",true)
    pane("ALBEDO=vec3(0.04045,0.019,1.0);",true)
    var plain:=await capture("plain-sky")
    var unmarked := TEST if method=="gl_compatibility" else TEST.linear_to_srgb()
    near(plain[0],unmarked,"opt-out spatial contract")
    near(plain[9],unmarked,"opt-out sky contract")
    near(plain[1],TEST,"annotated spatial")
    near(plain[2],TEST,"source_color uniform contract")
    near(plain[3],TEST,"source_color texture contract")
    near(plain[1],plain[2],"annotated constant vs tagged input")
    near(plain[4],plain[5],"do not modify emission")
    near(plain[6],plain[7],"do not modify alpha")
    near(plain[8],Color(0.04045,0.019,1.0),"transfer toe",.04)
    sky(true)
    var tagged:=await capture("authored-sky")
    near(tagged[9],TEST,"annotated sky")
    near(tagged[0],plain[0],"unchanged opt-out")
    near(tagged[6],tagged[7],"transparent over authored sky")
    env.tonemap_exposure=0.25
    var hdr:=await capture("emission")
    near(hdr[4],hdr[5],"do not modify HDR emission")
    if method=="forward_plus":
        near(hdr[4],Color(.23*.25,.65*.25,2.1*.25).linear_to_srgb(),"HDR emission at quarter exposure",.035)
    if method!="gl_compatibility":
        env.tonemap_exposure=1.0
        sky(true,true)
        var half_color:=await capture("half")
        near(half_color[9],TEST,"half-res intermediate must not decode twice",.035)
    print("AUTHORED_SRGB checks=",checks," failures=",failures)
    quit(1 if failures else 0)
