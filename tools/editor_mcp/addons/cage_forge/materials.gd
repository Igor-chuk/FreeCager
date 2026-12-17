@tool
extends RefCounted
## Local material presets. The procedural shader is shipped with Forge; MCP
## supplies only bounded values. No paths, downloaded images or source code.
const Maps = preload("maps.gd")
const LIMIT = 32
const TYPES = ["PBR", "Brushed", "Lacquer", "Pearlcoat"] + Maps.TYPES
const KEYS = [
	"type", "color", "metallic", "roughness", "emission", "energy", "grain", "grain_scale"
]
const DEFAULT = {
	"type": "PBR",
	"color": "4a4b4d",
	"metallic": 0.45,
	"roughness": 0.42,
	"emission": "000000",
	"energy": 0.0,
	"grain": 0.25,
	"grain_scale": 92.0
}
const UNIFORMS = ["base_tint", "metal", "rough", "glow_tint", "glow_power", "grain", "density"]
const ANISO = """
shader_type spatial;
uniform vec4 base_tint : source_color;
uniform float metal : hint_range(0, 1);
uniform float rough : hint_range(0, 1);
uniform vec4 glow_tint : source_color;
uniform float glow_power : hint_range(0, 6);
uniform float grain : hint_range(0, 1);
uniform float density : hint_range(4, 240);
varying vec3 local;
void vertex() { local = VERTEX; }
void fragment() {
	vec3 axis = normalize(vec3(0.13, 0.91, 0.4));
	float w = dot(local, axis);
	float aa = max(fwidth(w * density), 0.015);
	float detail = sin(w * density + sin(dot(local, vec3(26.0, 3.0, 47.0))) * 0.22);
	float fade = 1.0 - smoothstep(0.3, 1.8, aa);
	ALBEDO = base_tint.rgb * (1.0 + detail * fade * grain * 0.24);
	METALLIC = metal;
	ROUGHNESS = clamp(rough + detail * fade * grain * 0.18, 0.035, 1.0);
	EMISSION = glow_tint.rgb * glow_power;
}
"""

# Opaque longitudinal lacquer. Authored code only; no custom shader injection.
const LACQUER = """
shader_type spatial;
uniform vec4 base_tint : source_color;
uniform float metal : hint_range(0, 1);
uniform float rough : hint_range(0, 1);
uniform vec4 glow_tint : source_color;
uniform float glow_power : hint_range(0, 6);
uniform float grain : hint_range(0, 1);
uniform float density : hint_range(4, 240);
varying vec3 local;
void vertex(){ local=VERTEX; }
void fragment(){
	float x=local.x, y=local.y;

	vec3 stern=vec3(.48,.608,.785);
	vec3 coat=mix(vec3(.049,.379,.556),vec3(.114,.242,.415),smoothstep(.2,2.4,x));
	coat=mix(coat,vec3(.72,.249,.36),smoothstep(1.7,3.8,x));
	vec2 p=local.xy*vec2(2.07,2.1)*density/92.;
	p.x-=p.y*.4;
	p.y+=sin(p.x*.62)*.42;
	vec2 q=fract(p)-.5;
	float ring=length(q);
	float leaf=sin(atan(q.y,q.x)*6.+ring*17.);
	float stars=(1.-smoothstep(.027,.058,abs(ring-.27-leaf*.096)))*smoothstep(.006,.053,.5-ring);
	float script=smoothstep(-2.87,-.25,x+(y-.45)*4.);
	vec3 col=mix(stern,coat+vec3(.211,.16,.212)*stars*grain,script);
	float seam=abs(y-.24-.095*x-.032*max(0.,x-1.)*max(0.,x-1.));
	col=mix(col,vec3(.014,.023,.079),1.-smoothstep(.012,.024,seam));
	col+=vec3(.34,.38,.53)*(1.-smoothstep(.004,.012,abs(seam-.034)));
	col=mix(vec3(.006,.032,.066),col,smoothstep(-.17,-.135,y));
	col*=base_tint.rgb;
	ALBEDO=col;
	float rim=pow(1.-clamp(dot(NORMAL,VIEW),0.,1.),3.);
	EMISSION=col*vec3(.16,.24,.34)+vec3(.22,.38,.53)*rim+glow_tint.rgb*glow_power;
	METALLIC=metal;
	ROUGHNESS=clamp(rough,.035,1.);
}
"""

# Metallic pigment under a dielectric coat. This separate preset keeps
# previously serialized Lacquer ShaderMaterials fully editable.
const PEARLCOAT = """
shader_type spatial;
uniform vec4 base_tint : source_color;
uniform float metal : hint_range(0,1);
uniform float rough : hint_range(0,1);
uniform vec4 glow_tint : source_color;
uniform float glow_power : hint_range(0,6);
uniform float grain : hint_range(0,1);
uniform float density : hint_range(4,240);
varying vec3 local;
void vertex(){local=VERTEX;}
float ink_hash(vec2 p){
	vec3 q=fract(p.xyx*vec3(.1031,.1030,.0973));
	q+=dot(q,q.yzx+33.33);
	return fract((q.x+q.y)*q.z);
}
void fragment(){
	float x=local.x, y=local.y;
	float facing=clamp(dot(NORMAL,VIEW),0.,1.);
	float fresnel=pow(1.-facing,3.8);
	vec3 teal=vec3(.116,.272,.314);
	vec3 ink=vec3(.205,.159,.248);
	vec3 copper=vec3(.454,.242,.289);
	vec3 pigment=mix(teal,ink,smoothstep(-1.3,1.7,x));
	pigment=mix(pigment,copper,smoothstep(1.25,4.,x));
	float glancing=pow(1.-facing,2.);
	pigment=mix(pigment,vec3(.452,.513,.664),glancing*.81);
	vec2 wave=vec2(x+y*1.63,y-x*.15)*density*.153;
	float speck=ink_hash(floor(wave));
	float print=(1.-smoothstep(.028,.12,abs(fract(wave.y+.32*sin(wave.x*.32))-.50)))*smoothstep(.59,.87,speck);
	print*=1.-smoothstep(.41,1.2,length(fwidth(wave)));
	float boot=y+.178-x*.015;
	float topcoat=y-(.31+.073*x+.032*max(0.,x-1.)*max(0.,x-1.));
	vec3 hue=mix(pigment,vec3(.401,.435,.521),smoothstep(.025,.19,topcoat));
	hue+=vec3(.16,.18,.22)*print*grain;
	float pinstripe=1.-smoothstep(.011,.026,abs(topcoat));
	hue=mix(hue,vec3(.025,.038,.06),pinstripe*.82);
	hue+=vec3(.15,.202,.24)*(1.-smoothstep(.004,.012,abs(topcoat-.058)));
	hue=mix(vec3(.016,.043,.063),hue,smoothstep(-.018,.07,boot));
	ALBEDO=hue*base_tint.rgb;
	METALLIC=metal;
	ROUGHNESS=clamp(rough+.16*(1.-smoothstep(-.092,.147,boot))-.083*fresnel,.055,.96);
	SPECULAR=.64;
	EMISSION=hue*vec3(.087,.15,.235)+fresnel*vec3(.11,.155,.235)+glow_tint.rgb*glow_power;
}
"""


static func scalar(n, lo, hi):
	return (n is float or n is int) and is_finite(n) and n >= lo and n <= hi


static func color(c):
	return c is String and c.length() in [6, 7] and Color.html_is_valid(c)


static func canonical(input):
	if not input is Dictionary:
		return {}
	var m = DEFAULT.duplicate()
	for k in input:
		if k not in KEYS:
			return {}
		m[k] = input[k]
	if m.type not in TYPES or not color(m.color) or not color(m.emission):
		return {}
	for k in ["metallic", "roughness", "grain"]:
		if not scalar(m[k], 0, 1):
			return {}
	if not scalar(m.energy, 0, 6) or not scalar(m.grain_scale, 4, 240):
		return {}
	m.color = Color.html(m.color).to_html(false)
	m.emission = Color.html(m.emission).to_html(false)
	return m


static func built_in(data):
	return {
		"type": "PBR",
		"color": data[0],
		"metallic": data[1],
		"roughness": data[2],
		"emission": data[0] if data.size() == 4 else "000000",
		"energy": data[3] if data.size() == 4 else 0.0,
		"grain": 0.0,
		"grain_scale": 92.0,
	}


static func make(name_, d, use_shader):
	if d.type in ["Brushed", "Lacquer", "Pearlcoat"] and use_shader:
		var s = Shader.new()
		s.code = LACQUER if d.type == "Lacquer" else (PEARLCOAT if d.type == "Pearlcoat" else ANISO)
		var m = ShaderMaterial.new()
		m.resource_name = name_
		m.shader = s
		var v = [
			Color.html(d.color),
			d.metallic,
			d.roughness,
			Color.html(d.emission),
			d.energy,
			d.grain,
			d.grain_scale
		]
		for i in UNIFORMS.size():
			m.set_shader_parameter(UNIFORMS[i], v[i])
		return m
	var m = StandardMaterial3D.new()
	m.resource_name = name_
	m.albedo_color = Color.html(d.color)
	m.metallic = d.metallic
	m.roughness = d.roughness
	if d.type in Maps.TYPES:
		Maps.assign(m, d)
	if d.energy > 0:
		m.emission_enabled = true
		m.emission = Color.html(d.emission)
		m.emission_energy_multiplier = d.energy
	return m


static func same(a, b):
	if a is ImageTexture and b is ImageTexture:
		if a.get_script() or a.get_size() != b.get_size():
			return false
		var x = a.get_image()
		var y = b.get_image()
		return x and y and x.get_format() == y.get_format() and x.get_data() == y.get_data()
	if a is float and b is float:
		return is_equal_approx(a, b)
	if a is Color and b is Color:
		return a.is_equal_approx(b)
	return a == b


static func matches(actual, expected):
	if (
		not actual
		or not expected
		or actual.get_class() != expected.get_class()
		or actual.get_script()
		or actual.next_pass
	):
		return false
	if actual is ShaderMaterial:
		if not actual.shader or actual.shader.get_script() or actual.shader.code != expected.shader.code:
			return false
		for k in UNIFORMS:
			if not same(actual.get_shader_parameter(k), expected.get_shader_parameter(k)):
				return false
		return true
	for p in expected.get_property_list():
		var k = p.name
		if (
			not (p.usage & PROPERTY_USAGE_STORAGE)
			or k in ["resource_name", "resource_path", "resource_local_to_scene", "script"]
		):
			continue
		if not same(actual.get(k), expected.get(k)):
			return false
	return true
