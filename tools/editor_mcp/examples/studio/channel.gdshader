shader_type spatial;
render_mode cull_disabled, unshaded;
uniform sampler2D planar : filter_linear,repeat_disable;
uniform bool polished = true;
uniform float time = 0.;
uniform vec2 vessel;
uniform vec3 glint[16];
uniform vec3 dye[16];
varying vec3 world;

float h(vec2 p){
	vec3 q=fract(p.xyx*vec3(.1031,.1030,.0973));
	q+=dot(q,q.yzx+33.33);
	return fract((q.x+q.y)*q.z);
}
float n(vec2 p){
	vec2 i=floor(p); vec2 f=fract(p); f=f*f*(3.-2.*f);
	return mix(mix(h(i),h(i+vec2(1.,0.)),f.x),mix(h(i+vec2(0.,1.)),h(i+1.),f.x),f.y);
}
float ripple(vec2 p){
	float t=time;
	vec2 q=vec2(dot(p,vec2(.55,.35)),dot(p,vec2(-.34,1.58)));
	return n(q+vec2(t*.28,t*.54))+.4*n(q*2.7-vec2(.24*t,.4*t))+.19*n(q*6.4+vec2(.33*t,.68*t))+.11*n(q*10.1+vec2(-.65*t,.51*t));
}
void vertex(){
	world = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	VERTEX.y+=sin(world.x*.67+time*.87+world.z*.64)*.028+sin(world.z*1.9-time*1.56+world.x*.39)*.033;
}
void fragment(){
	vec2 p=world.xz;
	float a=ripple(p);
	float dx=ripple(p+vec2(.026,0.))-a;
	float dz=ripple(p+vec2(0.,.026))-a;
	vec2 wave=vec2(dx,dz);
	vec2 d=p-vessel;
	vec2 uv=vec2(SCREEN_UV.x,1.-SCREEN_UV.y);
	vec3 sky=textureLod(planar,clamp(uv+wave*vec2(.25,.68)+vec2(.0,(a-.68)*.12),vec2(.005),vec2(.995)),0.).rgb;
	if(OUTPUT_IS_SRGB){sky=pow(max(sky,vec3(0.)),vec3(2.2));}
	vec2 sight=world.xz-CAMERA_POSITION_WORLD.xz;
	vec2 aim=normalize(sight);
	float dist=length(sight);
	float fr=clamp(1.0-CAMERA_POSITION_WORLD.y/max(dist,.01),0.,1.);
	float fresnel=fr*fr;
	vec3 deep=vec3(.122,.129,.229);
	vec3 water=deep*(.72+a*.47)+vec3(.10,.10,.163)*smoothstep(-.075,.061,dz);
	if(polished) {
		vec3 streak=vec3(0.);
		for(int j=0;j<16;j++) {
			vec2 local=glint[j].xz-CAMERA_POSITION_WORLD.xz;
			float span=length(local);
			vec2 heading=local/max(span,.01);
			float wide=dot(aim,vec2(heading.y,-heading.x));
			float bend=.065*dx+.008*(a-.7);
			float incidence=(CAMERA_POSITION_WORLD.y/(glint[j].y+CAMERA_POSITION_WORLD.y));
			float proj=abs(dist/span-incidence);
			float damp=1.-smoothstep(.0,.56,proj);
			float core=abs(wide+bend);
			float rim=1.-smoothstep(.0,.008+.01*proj,core);
			float glow=1.-smoothstep(.0,.044+.022*proj,core);
			float facet=smoothstep(.011,.097,abs(dz+dx*.74)-proj*.032);
			streak+=dye[j]*damp*(rim*(.25+3.1*facet)+glow*.23);
		}
		vec3 reflected=sky*vec3(.66,.62,.79)*(.39+.26*fresnel);
		water=mix(water*.76+reflected+streak,deep*.29, .72*(1.-smoothstep(.42,1.67,abs(d.y)))*(1.-smoothstep(2.35,3.8,abs(d.x))));
		float aft=clamp(1.68-d.x,0.,20.);
		float lines=abs(d.y)-(.83+.215*aft);
		float surf=n(p*vec2(6.6,13.)+vec2(-time*3.1,time*.3))+.48*n(27.*p+time)+.35*a;
		float wake=(1.-smoothstep(.04,.44+.1*aft,abs(lines+(a-.65)*.32)))*smoothstep(.0,1.77,aft);
		float undertow=smoothstep(3.9,5.4,aft)*(1.-smoothstep(.7,1.17+.293*aft,abs(d.y)));
		float froth=max(wake,undertow*.81)*(1.-smoothstep(7.,15.,aft));
		float spume=smoothstep(.1,1.53,froth*surf);
		float edge=smoothstep(.31,.47,froth)*smoothstep(.9,1.41,surf);
		water=mix(water,vec3(.402,.495,.702),spume*.758);
		water+=vec3(.23,.31,.47)*edge;
		water+=vec3(.052,.09,.16)*smoothstep(.076,.137,dz)*smoothstep(.5,.8,a);
	}
	water=mix(water,vec3(.364,.291,.421),.23*(1.-smoothstep(3.,26.,dist)));
	ALBEDO=water;
}

