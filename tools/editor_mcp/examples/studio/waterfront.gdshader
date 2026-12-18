shader_type spatial;
render_mode cull_disabled, unshaded;
uniform sampler2D planar : filter_linear, repeat_disable;
uniform bool polished = true;
uniform bool economy = false;
uniform bool reflect_enabled = true;
uniform float time = 0.;
uniform vec2 vessel;
uniform vec2 heading=vec2(1.,0.);
uniform vec3 glint[16];
uniform vec3 dye[16];
varying vec3 world;

float hash(vec2 p) {
	vec3 v=fract(p.xyx*vec3(.1031,.1030,.0973));
	v+=dot(v,v.yzx+33.33);
	return fract((v.x+v.y)*v.z);
}
vec3 cell_noise(vec2 p) {
	vec2 i=floor(p), f=fract(p), u=f*f*(3.-2.*f), du=6.*f*(1.-f);
	float a=hash(i), b=hash(i+vec2(1.,0.)), c=hash(i+vec2(0.,1.)), d=hash(i+1.);
	float k=a-b-c+d;
	return vec3(a+(b-a)*u.x+(c-a)*u.y+k*u.x*u.y,du*(vec2(b-a,c-a)+k*u.yx));
}
// Convex crests separated by softer troughs. h and dh/dxz share the same phases.
vec3 wave(vec2 p, vec2 k, float speed, float weight, float t) {
	float angle=dot(p,k)-speed*t;
	float c=cos(angle), s=sin(angle);
	return vec3(weight*(s+.24*(1.-2.*c*c)),weight*c*(1.+.96*s)*k);
}
vec3 rolling(vec2 p,float t) {
	return wave(p,vec2(.82,2.4),1.81,.049,t)
		+wave(p,vec2(-1.04,3.8),2.39,.031,t)
		+wave(p,vec2(2.46,6.12),3.7,.014,t);
}
float glint_lobe(vec2 ray,float aspect,float variance) {
	float x=ray.x*ray.x/aspect;
	float y=ray.y*ray.y/variance;
	return 1./(1.+6.*(x+y)*(x+y));
}
void vertex() {
	world=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	VERTEX.y+=rolling(world.xz,time).x;
}
void fragment() {
	vec2 p=world.xz;
	vec2 d=vec2(dot(p-vessel,heading),dot(p-vessel,vec2(-heading.y,heading.x)));
	vec2 sight=world.xz-CAMERA_POSITION_WORLD.xz;
	float dist=length(sight);
	vec2 aim=sight/max(dist,.001);
	vec2 cross_axis=vec2(aim.y,-aim.x);
	float height=max(CAMERA_POSITION_WORLD.y,.06);
	float elevation=height/max(dist,.1);
	float pixel=length(fwidth(p));
	vec3 swell=rolling(p,time);
	float warble=cell_noise(p*vec2(.62,1.31)-time*vec2(.21,.13)).x;
	vec3 ripples=cell_noise(vec2(dot(p,vec2(.47,.37)),dot(p,vec2(-3.1,7.621)))+time*vec2(.44,-1.92)+warble*1.14);
	vec2 micro=vec2(.37*ripples.y-1.6*ripples.z, .34*ripples.y+3.89*ripples.z);
	float visible=1.-smoothstep(.085,.35,pixel);
	vec2 slopes=swell.yz*vec2(.48,.43)+micro*.018*visible;
	if(!economy){
		vec3 braid=cell_noise(p*vec2(4.09,12.11)+vec2(-.83*time,1.67*time)+.79*warble);
		slopes+=braid.yz*vec2(.020,.044)*(1.-smoothstep(.043,.144,pixel));
		vec3 small=cell_noise(p*vec2(6.54,16.3)+time*vec2(1.43,-2.61));
		slopes+=small.yz*vec2(.024,.031)*(1.-smoothstep(.046,.13,pixel));
	}
	float forward=dot(slopes,aim);
	float lateral=dot(slopes,cross_axis);
	float f0=.025;
	float fresnel=f0+(1.-f0)*pow(1.-clamp(elevation+forward,.009,1.),5.);
	vec3 deep=vec3(.162,.221,.275);
	vec3 mid=vec3(.287,.349,.416);
	vec3 water=mix(deep,mid,.29+.34*ripples.x+.29*warble);
	if(polished) {
		// In the planar sample a normal tilt multiplies the view tilt by
		// two. Fading the higher octaves with the pixel footprint is
		// important on a grazing, moving waterline.
		vec2 uv=vec2(SCREEN_UV.x,1.-SCREEN_UV.y);
		vec2 at=clamp(uv+vec2(.096*lateral,.149*forward),vec2(.01),vec2(.99));
		vec3 horizon=mix(vec3(.275,.258,.388),vec3(.50,.423,.572),smoothstep(.02,.36,-forward+elevation*.31));
		vec3 refl=horizon;
		if(reflect_enabled){
			refl=textureLod(planar,at,0.).rgb;
			if(!economy){
				vec2 spread=vec2(.005+.022*abs(lateral),.009+.037*abs(forward));
				refl=.64*refl+.18*textureLod(planar,clamp(at-spread,vec2(.01),vec2(.99)),0.).rgb
					+.18*textureLod(planar,clamp(at+spread,vec2(.01),vec2(.99)),0.).rgb;
			}
			if(OUTPUT_IS_SRGB){refl=pow(max(refl,vec3(0.)),vec3(2.2));}
			refl=mix(horizon,refl,.55);
		}
		water=mix(water,refl*vec3(.79,.82,.955),.43+fresnel*.35);
		vec3 lights=vec3(0.);
		for(int j=0;j<16;j++) {
			vec2 lamp=glint[j].xz-p;
			float ahead=dot(lamp,aim);
			float side=dot(lamp,cross_axis);
			if(ahead<.12 || abs(side)>.37*ahead+1.) continue;
			float range2=dot(lamp,lamp);
			float lamp_angle=glint[j].y/sqrt(range2+.01);
			float tilt=(elevation-lamp_angle)*.5;
			float error=tilt-forward;
			float cross=side/ahead-lateral*1.32;
			float blend=smoothstep(.03,.17,ripples.x+.37*warble+forward);
			float width=.017+min(ahead,25.)*.00075+glint[j].y*.002;
			float main=glint_lobe(vec2(cross,error),width*width,.0051);
			float halo=1./(1.+.11*pow(abs(cross)/(width*.4),2.)+.5*error*error/.0051);
			float breakup=smoothstep(.20,.83,ripples.x+.25*warble);
			float tone=main*(.17+1.49*blend)*mix(.4,1.2,breakup)+.064*halo;
			lights+=dye[j]*tone*clamp(31./sqrt(range2+.2),.08,1.1);
		}
		water+=min(lights,vec3(1.7))*vec3(.714,.695,.836);
		float ridged=smoothstep(.045,.15,-forward)*smoothstep(.29,.64,ripples.x);
		water+=vec3(.192,.181,.227)*ridged*(.6+.4*fresnel)*visible;
		// Transom trail: expanding turbulence, interrupted by liquid
		// windows; strength is zero ahead of the boat and at the tail.
		float aft=max(0.,-d.x-2.04);
		float arms=abs(d.y)-(.493+aft*.247);
		float trail=(1.-smoothstep(.35,1.13+aft*.09,abs(arms)))*smoothstep(0.,1.8,aft)
			*(1.-smoothstep(5.,16.,aft));
		float air=ripples.x*.67+cell_noise(vec2(p.x*3.1,p.y*11.7)-time*vec2(4.5,-1.2)).x*.51;
		float brew=smoothstep(.41,.94,air+trail*.075);
		float edge=smoothstep(.46,.86,ripples.x)*smoothstep(.045,.127,abs(forward));
		float churn=trail*(brew*.73+edge*.35);
		water=mix(water,vec3(.443,.601,.742),churn*.84);
		// The dark band directly beneath the hull always stays attached,
		// never darkens the empty wake or repeats as a billboard.
		float under=(1.-smoothstep(.53,1.58,abs(d.y)))*(1.-smoothstep(2.2,3.6,abs(d.x)));
		water=mix(water,water*.38,under*.83);
	}
	ALBEDO=water;
}

