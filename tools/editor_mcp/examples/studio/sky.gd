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
	vec3 horizon=dusk?vec3(.88,.616,.801):vec3(.671,.778,.803);
	vec3 zenith=dusk?vec3(.33,.289,.567):vec3(.17,.43,.75);
	vec3 sky=mix(horizon,zenith,smoothstep(.0,.65,elevation));
	vec2 p=ray.xz/(elevation+.1)*.86;
	float noise=.54*n(p)+.25*n(p*2.15+1.)+.13*n(4.5*p)+.06*n(9.3*p)+.03*n(21.*p);
	float clouds=smoothstep(.41,.70,noise)*smoothstep(.0,.1,elevation);
	sky=mix(sky,dusk?mix(vec3(.557,.44,.68),vec3(.274,.19,.498),clouds):vec3(.897,.914,.934),clouds);
	if(dusk){
		vec2 col=vec2(atan(ray.x,-ray.z)-.59,elevation);
		float eld=smoothstep(.02,.46,elevation);
		vec3 near_horizon=mix(vec3(.77,.514,.523),vec3(.9,.642,.648),smoothstep(-.47,.38,col.x));
		vec3 dusk_sky=mix(near_horizon,vec3(.416,.435,.693),pow(eld,.62));
		vec2 puffs=col*vec2(4.8,5.9)+vec2(.13,-.41);
		float fb=.53*n(puffs)+.28*n(puffs*2.35+3.1)+.14*n(puffs*4.47+vec2(.17,4.7));
		float fractal=.52*n(25.*col)+.28*n(57.*col+1.4)+.14*n(114.*col);
		float ragged=(fb-.5)*.49+(fractal-.5)*.13;
		float canopy=exp(-pow((col.x+.382)/.393,2.0)-pow((elevation-.372)/.174,2.0))
			+.22*exp(-pow((col.x+.122)/.16,2.0)-pow((elevation-.48)/.115,2.0));
		float coast=exp(-pow((col.x-.047)/.216,2.0)-pow((elevation-.117)/.12,2.0))
			+exp(-pow((col.x-.286)/.214,2.0)-pow((elevation-.17)/.171,2.0))*.774;
		float storm=max(canopy+ragged,coast*.77+ragged*.96);
		float cover=smoothstep(.354,.537,storm);
		float rim=1.-smoothstep(.435,.587,storm);
		float core_shade=.68*fb+.22*fractal+.1*n(col*vec2(27.5,48.1)+4.8);
		vec3 inside=vec3(.274,.265,.409)+.199*vec3(core_shade)*(.62+.53*elevation);
		vec3 rosy=mix(vec3(.588,.402,.541),vec3(.785,.548,.682),smoothstep(.31,.77,core_shade));
		vec3 pigment=mix(inside,rosy,rim*.43);
		sky=mix(dusk_sky,pigment,cover*.93);
		sky=mix(sky,near_horizon,.57*(1.-smoothstep(.018,.19,elevation)));
	}
	float peak=max(0.,dot(normalize(sun),ray));
	if(!dusk) sky+=vec3(1.0,.78,.46)*(pow(peak,9.)*.046+pow(peak,320.)*.19+pow(peak,6800.)*.84);
	COLOR = mix(vec3(.035,.044,.054),sky,smoothstep(-.25,0.,ray.y));
}
"""


static func make(dusk):
	var shader = Shader.new()
	shader.code = Cloud
	var material = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("dusk",dusk)
	material.set_shader_parameter("sun",Vector3(-.268,.356,-1.0) if not dusk else Vector3(-0.93,0.02,-1))
	var sky = Sky.new()
	sky.sky_material = material
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	return sky
