extends RefCounted
## Analytic Scots pine branch masks. A pair of independently grown, mipmapped
## silhouettes replaces per-needle triangles for the middle and far canopy.
const Cutout="""
shader_type spatial;
render_mode cull_disabled,specular_disabled;
uniform sampler2D spray_mask : filter_linear_mipmap,repeat_disable;
uniform float time;
uniform bool polished=true;
void vertex(){
	vec3 w=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	float gust=sin(.61*w.x+.31*w.z+time*1.28)+.28*sin(w.z*.86+2.7*time);
	VERTEX.xz+=gust*UV.y*UV.y*vec2(.039,.021);
}
void fragment(){
	vec4 fg=texture(spray_mask,UV);
	ALPHA=fg.a;
	ALPHA_SCISSOR_THRESHOLD=.345;
	vec3 leaf=COLOR.rgb*(.72+.75*fg.g)*mix(.75,1.,UV.y);
	ALBEDO=leaf;
	ROUGHNESS=.88;
	if(polished){
		BACKLIGHT=leaf*vec3(.31,.38,.14);
		EMISSION=leaf*.125;
	}
}
"""
var rng=RandomNumberGenerator.new()


func stroke(img,pt,tip,rad,tone):
	var steps=ceili(pt.distance_to(tip)*1.3)
	for j in steps+1:
		var u=j/float(maxi(1,steps))
		var p=pt.lerp(tip,u)
		var radius=rad*(1.-u*.54)
		var bound=ceili(radius)
		for y in range(-bound,bound+1):
			for x in range(-bound,bound+1):
				var i=roundi(p.x)+x
				var k=roundi(p.y)+y
				if i<0 or k<0 or i>=img.get_width() or k>=img.get_height():
					continue
				var fade=clampf(radius+.57-p.distance_to(Vector2(i,k)),0.,1.)
				if fade>img.get_pixel(i,k).a:
					img.set_pixel(i,k,Color(tone,tone,tone,fade))


func mask():
	rng.seed=160
	var pixels=Image.create(128,192,false,Image.FORMAT_RGBA8)
	for s in [-1,1]:
		for i in 12:
			var u=(i+rng.randf_range(.15,.83))/13.
			var root_pos=Vector2(64,2.+u*179.)
			var tip=root_pos+Vector2(s*(.29+sin(u*3.1+.36)*.66)*rng.randf_range(42.,64.),rng.randf_range(17.,41.)*(1.-u*.44))
			stroke(pixels,root_pos,tip,1.91,.73)
			for k in 13:
				var p=root_pos.lerp(tip,rng.randf_range(.11,.96))
				var end=p+Vector2(s*rng.randf_range(-6.,9.),rng.randf_range(5.5,17.4))
				stroke(pixels,p,end,1.42,rng.randf_range(.41,.89))
				for m in 6:
					var v=p.lerp(end,rng.randf())
					stroke(pixels,v,v+Vector2(rng.randf_range(-5.,5.),rng.randf_range(2.,7.)),.78,rng.randf_range(.45,.94))
	stroke(pixels,Vector2(64,0),Vector2(64,189),2.52,.411)
	pixels.generate_mipmaps()
	return ImageTexture.create_from_image(pixels)


func card(g,base,tip,width,tint):
	var n=width.cross(tip-base).normalized()
	if n.y<0.:n=-n
	n=(n+Vector3.UP*.38).normalized()
	var i=g.vertex(base-width,n,tint*.72,Vector2.ZERO)
	g.vertex(base+width,n,tint*.72,Vector2.RIGHT)
	g.vertex(tip+width,n,tint,Vector2.ONE)
	g.vertex(tip-width,n,tint,Vector2.DOWN)
	g.face(i,i+1,i+2)
	g.face(i,i+2,i+3)
