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
// Value and analytic gradient in one lookup. Filtering out subpixel
// octaves stops the horizon turning into a row of flashing pinpricks.
vec3 n(vec2 p){
	vec2 i=floor(p);
	vec2 f=fract(p);
	vec2 u=f*f*(3.-2.*f);
	vec2 du=6.*f*(1.-f);
	float a=h(i), b=h(i+vec2(1.,0.)), c=h(i+vec2(0.,1.)), d=h(i+1.);
	float k=a-b-c+d;
	return vec3(a+(b-a)*u.x+(c-a)*u.y+k*u.x*u.y,du*(vec2(b-a,c-a)+k*u.yx));
}
vec3 swell(vec2 p,float t){
	vec2 wind=vec2(.855,.519);
	vec2 side=vec2(-wind.y,wind.x);
	vec2 q=vec2(dot(p,wind),dot(p,side));
	float pixel=length(fwidth(q));
	vec3 a=n(q*vec2(.69,2.1)+vec2(.24,-.63)*t);
	vec3 b=n(q*vec2(1.7,4.8)+vec2(-.5,-1.7)*t+a.x*.46);
	vec3 c=n(q.yx*vec2(7.9,3.8)+vec2(1.,-.3)*t+b.x*.4);
	vec3 d=n(q*vec2(9.,19.)+vec2(-1.,2.)*t);
	vec2 grad=a.yz*vec2(.026,.079)+b.yz*vec2(.029,.069)*(1.-smoothstep(.043,.26,pixel));
	grad+=c.zy*vec2(.025,.049)*(1.-smoothstep(.03,.13,pixel));
	grad+=d.yz*vec2(.018,.034)*(1.-smoothstep(.016,.09,pixel));
	return vec3(.6*a.x+.27*b.x+.13*c.x,wind*grad.x+side*grad.y);
}
void vertex(){
	world = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	float phase=world.z*1.9-time*1.56+world.x*.39;
	VERTEX.y+=sin(world.x*.67+time*.87+world.z*.64)*.022+sin(phase)*.03;
}
void fragment(){
	vec2 p=world.xz;
	vec3 profile=swell(p,time);
	float a=profile.x;
	vec2 wave=profile.yz;
	// Out-of-phase cross seas and their companion wavelets.
	float peak=sin(dot(p,vec2(2.7,4.2))+.66*time+a*1.63);
	float chop=sin(dot(p,vec2(-3.2,8.1))-1.4*time+a*3.3);
	float near_field=1.-smoothstep(.049,.24,length(fwidth(p)));
	wave+=near_field*(peak*vec2(.014,.028)+chop*vec2(-.009,.024));
	vec2 d=p-vessel;
	vec2 sight=world.xz-CAMERA_POSITION_WORLD.xz;
	vec2 aim=normalize(sight);
	float dist=length(sight);
	vec2 across=vec2(-aim.y,aim.x);
	float slope=dot(wave,aim);
	float cross_slope=dot(wave,across);
	float incidence=CAMERA_POSITION_WORLD.y/max(dist,.01);
	float fresnel=pow(1.-clamp(incidence*.9-slope,.0,1.),3.);
	vec3 deep=vec3(.159,.153,.269);
	vec3 water=deep*(.79+a*.41)+vec3(.109,.109,.191)*smoothstep(-.044,.059,slope);
	if(polished) {
		// Mirror disturbance follows the local wave normal, not a row
		// on the screen. Small glints below are tied to the same slope.
		vec2 uv=vec2(SCREEN_UV.x,1.-SCREEN_UV.y);
		float noise=mix(.56,1.32,smoothstep(.07,.38,incidence));
		vec2 lookup=uv+vec2(-cross_slope*.66,slope*1.05+(a-.5)*.084)*noise;
		vec3 sky=textureLod(planar,clamp(lookup,vec2(.005),vec2(.995)),0.).rgb;
		if(OUTPUT_IS_SRGB){sky=sky*sky;}
		vec3 streak=vec3(0.);
		for(int j=0;j<16;j++) {
			vec2 local=glint[j].xz-world.xz;
			float span=max(.1,length(local));
			float lateral=dot(local,across)/span;
			if(abs(lateral)>.27 || dot(local,aim)<.0) continue;
			float tilt=.5*(incidence-glint[j].y/span);
			float error=tilt-slope;
			float bend=2.*cross_slope+(.5-a)*.064;
			float side=lateral-bend;
			float rough=.021+.015*abs(tilt);
			float r=side*side/(rough*rough)+error*error/.005;
			float lobe=1./(1.+r*r);
			float halo=1./(2.+r*.24);
			streak+=dye[j]*(1.65*lobe+.53*halo)*min(1.,23./span);
		}
		vec3 reflected=sky*vec3(.81,.8,.97)*(.14+.24*fresnel);
		water=mix(water+reflected+streak,deep*.27,.81*(1.-smoothstep(.58,1.81,abs(d.y)))*(1.-smoothstep(2.35,3.8,abs(d.x))));
		float horizon=smoothstep(.02,.23,incidence);
		water*=1.+near_field*(.083*peak-.077*chop);
		float edge_lobe=smoothstep(.046,.124,-slope)*smoothstep(.13,.41,a);
		water+=horizon*(vec3(.058,.093,.162)*cross_slope*4.+vec3(.172,.144,.171)*edge_lobe);
		water=mix(water,vec3(.123,.092,.146),.39*(1.-horizon));
		float aft=clamp(1.68-d.x,0.,20.);
		float lines=abs(d.y)-(.83+.215*aft);
		float surf=n(p*vec2(5.2,11.)+vec2(-time*3.1,time*.3)+wave).x+.48*n(27.*p+time).x+.4*a;
		float wake=(1.-smoothstep(.04,.44+.1*aft,abs(lines+(a-.5)*.45)))*smoothstep(.0,1.57,aft);
		float undertow=smoothstep(3.9,5.4,aft)*(1.-smoothstep(.7,1.17+.293*aft,abs(d.y)));
		float froth=max(wake,undertow*.81)*(1.-smoothstep(7.,15.,aft));
		float spume=smoothstep(.03,1.45,froth*surf);
		float edge=smoothstep(.31,.47,froth)*smoothstep(.8,1.41,surf);
		water=mix(water,vec3(.417,.519,.719),spume*.89);
		water+=vec3(.27,.34,.51)*edge;
		water+=vec3(.049,.094,.142)*smoothstep(.066,.14,slope)*smoothstep(.35,.8,a);
	}
	ALBEDO=mix(water,vec3(.418,.323,.517),.29*(1.-smoothstep(3.,25.,dist)));
}
