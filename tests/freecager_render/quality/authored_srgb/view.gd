extends SceneTree
# Diagnostic only. Verify whether an untagged SDR ViewportTexture already
# reaches a forward shader as linear RGB. Source/destination share no world.
const VALUE=Color(.48,.28,.72)
func _initialize():
    call_deferred("_test")
func build(vp,body:String="",tex=null):
    var stage=Node3D.new()
    stage.set_meta("_cage_scene_trace",2)
    vp.add_child(stage)
    var cam=Camera3D.new()
    stage.add_child(cam)
    cam.current=true
    cam.position.z=2
    cam.environment=Environment.new()
    cam.environment.background_mode=Environment.BG_COLOR
    cam.environment.background_color=VALUE
    cam.environment.tonemap_mode=Environment.TONE_MAPPER_LINEAR
    cam.environment.ambient_light_source=Environment.AMBIENT_SOURCE_DISABLED
    if tex:
        for i in 3:
            var a=MeshInstance3D.new()
            a.mesh=QuadMesh.new()
            a.mesh.size=Vector2(1.35,1.8)
            a.position.x=(i-1)*1.5
            var mat=ShaderMaterial.new()
            mat.shader=Shader.new()
            var hint="source_color, " if i==1 else ""
            var decode="c=mix(c/12.92,pow((c+.055)/1.055,vec3(2.4)),greaterThan(c,vec3(.04045)));" if i==2 else ""
            mat.shader.code="shader_type spatial;render_mode unshaded;uniform sampler2D planar : "+hint+"filter_linear_mipmap,repeat_disable;void fragment(){vec3 c=textureLod(planar,vec2(.5),2.).rgb;"+decode+"ALBEDO=c;}"
            mat.set_shader_parameter("planar",tex)
            a.mesh.material=mat
            stage.add_child(a)
    return cam
func _test():
    var vp=SubViewport.new()
    vp.size=Vector2i(128,72)
    vp.own_world_3d=true
    vp.render_target_update_mode=SubViewport.UPDATE_ALWAYS
    root.add_child(vp)
    build(vp)
    var cam=build(root,"",vp.get_texture())
    for i in 7:await RenderingServer.frame_post_draw
    var im=root.get_texture().get_image()
    var colors=[]
    for i in 3:colors.append(im.get_pixelv(Vector2i(cam.unproject_position(Vector3((i-1)*1.5,0,0)))))
    print("SAMPLE source=",vp.get_texture().get_image().get_pixel(64,36)," untagged/source_color/manual-decode=",colors," expected(display)=",VALUE," expected(as-linear)=",VALUE.linear_to_srgb())
    quit()
