extends RefCounted
const Cloud = """
shader_type sky;
uniform bool dusk = false;
uniform vec3 sun = vec3(-0.2,0.35,-0.9);
float hash(vec2 p){return fract(sin(dot(mod(p,vec2(512.)),vec2(127.1,311.7)))*4375.5453);}
float n(vec2 p){
	vec2 i=floor(p); vec2 f=fract(p); f=f*f*(3.-2.*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+1.),f.x),f.y);
}
void sky(){
	vec3 ray=EYEDIR;
	float elevation=max(0.,ray.y);
	vec3 horizon=dusk?vec3(1.0,.38,.31):vec3(1.12,1.08,.94);
	vec3 zenith=dusk?vec3(.11,.11,.44):vec3(.17,.43,.75);
	vec3 sky=mix(horizon,zenith,smoothstep(.0,.65,elevation));
	vec2 p=ray.xz/(elevation+.1)*.86;
	float noise=.54*n(p)+.25*n(p*2.15+1.)+.13*n(4.5*p)+.06*n(9.3*p)+.03*n(21.*p);
	float clouds=smoothstep(.41,.70,noise)*smoothstep(.0,.1,elevation);
	sky=mix(sky,dusk?mix(vec3(.72,.36,.48),vec3(.16,.10,.27),clouds):vec3(1.04,1.08,1.2),clouds);
	float peak=max(0.,dot(normalize(sun),ray));
	sky+=vec3(1.0,.78,.46)*(pow(peak,9.)*.3+pow(peak,320.)*.98+pow(peak,6800.)*4.);
	COLOR = mix(vec3(.035,.044,.054),sky,smoothstep(-.25,0.,ray.y));
}
"""


static func make(dusk):
	var shader = Shader.new()
	shader.code = Cloud
	var material = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("dusk",dusk)
	material.set_shader_parameter("sun",Vector3(-0.42,0.28,-1.0) if not dusk else Vector3(-0.93,0.02,-1))
	var sky = Sky.new()
	sky.sky_material = material
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	return sky

