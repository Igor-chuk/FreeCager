shader_type spatial;
render_mode cull_disabled;
uniform sampler2D planar : filter_linear_mipmap,repeat_disable;
uniform bool polished = true;
uniform float time = 0.;
uniform vec2 vessel;
varying vec3 world;
float h(vec2 p){return fract(sin(dot(mod(p,vec2(512.)),vec2(127.1,311.7)))*4375.5453);}
float n(vec2 p){vec2 i=floor(p); vec2 f=fract(p); f=f*f*(3.-2.*f); return mix(mix(h(i),h(i+vec2(1.,0.)),f.x),mix(h(i+vec2(0.,1.)),h(i+1.),f.x),f.y);}
float ripple(vec2 p){
	float t=time;
	vec2 q=p*vec2(.65,1.9);
	return n(q+vec2(t*.28,t*.54))+.4*n(q*2.7-vec2(.24*t,.4*t))+.19*n(q*6.4+vec2(.33*t,.68*t))+.14*n(q*11.1+vec2(-.65*t,.51*t));
}
void vertex(){
	world = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	VERTEX.y+=sin(world.x*.67+time*.87+world.z*.64)*.04+sin(world.z*1.9-time*1.56+world.x*.39)*.032;
}
void fragment(){
	vec2 p=world.xz;
	float a=ripple(p);
	float dx=ripple(p+vec2(.035,0.))-a;
	float dz=ripple(p+vec2(0.,.035))-a;
	vec2 wave=vec2(dx,dz);
	vec2 d=p-vessel;
	float wake=abs(d.y)-max(.0,1.2-d.x*.24);
	float foam=(1.-smoothstep(.0,.44,abs(wake+.38*(a-.6))))*smoothstep(-10.,-1.,d.x)*(1.-smoothstep(.7,3.8,d.x));
	foam+=smoothstep(.91,1.17,a)*smoothstep(-10.,-3.,d.x)*(1.-smoothstep(.8,2.4,d.x))*(1.-smoothstep(.5,2.1,abs(d.y)));
	vec2 uv=vec2(SCREEN_UV.x,1.-SCREEN_UV.y);
	vec3 sky=textureLod(planar,clamp(uv+wave*vec2(.28,.29)+vec2(.0,(a-.68)*.044),vec2(.005),vec2(.995)),0.).rgb;
	if(OUTPUT_IS_SRGB){sky=pow(max(sky,vec3(0.)),vec3(2.2));}
	float fresnel=pow(1.-clamp(dot(NORMAL,VIEW),0.,1.),3.);
	vec3 deep=vec3(.011,.026,.076);
	NORMAL=normalize(NORMAL + vec3(dx*.87,dz*.46,dz*.91));
	ALBEDO=deep*(.52+a*.56);
	METALLIC=.15;
	ROUGHNESS=.12+abs(dz);
	if(polished){
		EMISSION=sky*vec3(.72,.94,1.1)*(.36+fresnel*.37)+vec3(.68,.77,.94)*foam*smoothstep(.35,.91,a);
	}
}
