"""Design-source for a static decorative game model. Stdlib only.

All parts go through Forge's bounded solid authoring operations. No imported
mesh, simulation, inferred internal engineering, textures, or Blender API.
Coordinates are art units, not a mechanical specification.
"""
from math import asin, atan2, cos, degrees, hypot, radians, sin
import json
from pathlib import Path

out=[]

def put(op,id,finish,**kw):
    out.append(dict(op=op,part=id,finish=finish,**kw))

def pair(id):
    out.append(dict(op="duplicate",part=id,mirror="z",**{"as":id+"_R"}))

def cube(id,at,size,finish="carbon",ch=.27,rot=(0,0,0)):
    put("box",id,finish,at=at,size=size,chamfer=ch,rotate=rot)

def loft(id,sec,finish="carbon",ch=.32):
    put("loft",id,finish,rings=sec,chamfer=ch)

def lathe(id,y,z,radial,finish="gunmetal",sides=48,bands=(),rot=(0,0,0),x=0):
    put("lathe",id,finish,radial=radial,sides=sides,bands=bands,at=[x,y,z],rotate=rot)

def cylinder(id,at,radius,length,finish="gunmetal",rot=(0,0,0),sides=24):
    put("cylinder",id,finish,at=at,radius=radius,length=length,rotate=rot,sides=sides)

def strut(id,a,b,radius,finish="gunmetal",sides=16):
    x,y,z=(j-i for i,j in zip(a,b))
    length=hypot(x,y,z)
    cylinder(id,[(i+j)/2 for i,j in zip(a,b)],radius,length,finish,(0,degrees(atan2(-z,x)),degrees(asin(y/length))),sides)

def plate(id,xy,z,depth,finish="carbon",sweep=(0,0),rot=(0,0,0),pos=(0,0)):
    area=sum(xy[i-1][0]*y-xy[i-1][1]*x for i,(x,y) in enumerate(xy))
    put("profile",id,finish,outline=xy if area>0 else xy[::-1],depth=depth,sweep=sweep,rotate=rot,at=[*pos,z])

# Real front geometry first: broad dark assembled nose, not a bright hood decal.
loft("Nose__Cowl",[[-2.56,.51,0,.121,.267],[-2.34,.563,0,.177,.394],[-1.63,.655,0,.357,.493],[-1.12,.782,0,.462,.476],[-.93,.596,0,.266,.386]],"carbon",.37)
loft("Nose__UpperDeck",[[-2.54,.644,0,.023,.191],[-2.12,.842,0,.019,.244],[-1.13,1.238,0,.021,.258],[-1.026,1.188,0,.029,.239]],"panel",.29)
loft("Nose__Underside",[[-2.523,.393,0,.048,.221],[-2.17,.324,0,.137,.335],[-1.5,.283,0,.113,.402],[-.93,.22,0,.08,.35]],"void",.43)
cube("Nose__LampInset",(-2.569,.507,0),(.031,.125,.482),"void",.34)
cube("Nose__Lamp",(-2.592,.507,0),(.019,.072,.408),"whiteled",.17)
for i in range(2,9):
    cube(f"Nose__Slot{i}",(-2.608,.507,(i-5)*.039),(.011,.082,.0045),"carbon",0)
loft("Body__Spine",[[-2.12,.135,0,.143,.256],[-1.66,.106,0,.282,.351],[-.85,.252,0,.379,.414],[.46,.148,0,.424,.422],[1.37,.425,0,.192,.366],[1.92,.79,0,.089,.274]],"void")
loft("Body__Console",[[-1.19,.808,0,.213,.428],[-.89,.789,0,.215,.449],[-.35,.722,0,.199,.420],[.224,.633,0,.159,.334]],"carbon",.44)
loft("Body__Belly",[[-1.66,-.592,0,.097,.251],[-1.28,-.59,0,.228,.371],[-.17,-.579,0,.122,.383],[1.11,-.615,0,.116,.268],[1.59,-.55,0,.085,.239]],"carbon",.46)
plate("Body__Cheek",[(-2.22,.412),(-1.62,.36),(-.94,.478),(-1.05,.72),(-1.56,.744)],.405,.091,"panel",sweep=(.04,-.047));pair("Body__Cheek")
plate("Body__VentBed",[(-.894,.84),(-.667,.464),(.134,.325),(-.043,.698)],.406,.056,"carbon");pair("Body__VentBed")
plate("Body__Vent",[(-.799,.774),(-.623,.517),(.009,.412),(-.117,.66)],.439,.024,"void");pair("Body__Vent")
for i in range(4):
    #[upper & lower ends trace the bezel inside the recess]
    x=-.675+i*.125
    strut("Body__VentRib"+str(i),(x,.725-i*.022,.454),(x+.109,.564-i*.03,.454),.009,"gunmetal",6)
    pair("Body__VentRib"+str(i))
plate("Body__ArmourKnee",[(-1.662,.399),(-1.064,.459),(-.394,.166),(.358,-.294),(.328,-.494),(-.214,-.479)],.437,.097,"carbon",sweep=(.027,-.045));pair("Body__ArmourKnee")
plate("Body__ArmourRail",[(-.13,.325),(.337,.48),(1.274,.688),(1.681,.642),(1.295,.377),(.588,.186),(.281,.065)],.371,.092,"panel",sweep=(.062,-.03));pair("Body__ArmourRail")
plate("Body__Insulator",[(-.198,-.409),(.335,-.473),(1.059,-.3),(1.332,.044),(.813,.011)],.396,.041,"void");pair("Body__Insulator")
for i,(x,y,z) in enumerate([(-1.62,.38,.462),(-.544,.193,.489),(.261,-.37,.489),(.321,.373,.423)]):
    cylinder(f"Body__Rivet{i}",(x,y,z),.013,.014,"gunmetal",rot=(0,-90,0),sides=8);pair(f"Body__Rivet{i}")

# Seat crest, upholstered rounded sections and narrow separate grabrail.
loft("Seat__Pan",[[.092,.585,0,.103,.292],[.52,.56,0,.097,.329],[1.132,.64,0,.088,.346],[1.554,.93,0,.061,.325]],"carbon",.42)
loft("Seat__Welt",[[.15,.694,0,.029,.254],[.30,.678,0,.033,.304],[.91,.697,0,.038,.315],[1.264,.754,0,.055,.33],[1.591,1.011,0,.022,.315]],"gunmetal",.51)
loft("Seat__Pad",[[.151,.737,0,.079,.245],[.33,.744,0,.092,.296],[.896,.756,0,.089,.308],[1.208,.804,0,.096,.331],[1.385,.926,0,.115,.328],[1.542,1.092,0,.096,.318]],"leather",.59)
loft("Seat__Tail",[[1.378,.813,0,.17,.343],[1.563,1.014,0,.167,.378],[1.987,.988,0,.111,.321],[2.438,.918,0,.062,.262],[2.533,.874,0,.039,.224]],"carbon",.29)
loft("Seat__Kamm",[[1.55,.819,0,.046,.337],[1.76,.777,0,.07,.327],[2.491,.804,0,.051,.248]],"void",.40)
cube("Seat__RearLamp",(2.506,.828,0),(.049,.044,.474),"redled",.25,(0,0,18))

# Round external housing and deep cosmetic pockets. Coordinates are for shape only.
lathe("Pod__IntakeCowl",-.14,0,[[-1.8,.385],[-1.99,.414],[-2.033,.448],[-2.005,.48],[-1.86,.513],[-1.6,.506],[-1.43,.466]],"void",56,["void","carbon","satin","gunmetal","carbon","gunmetal"])
lathe("Pod__FrontFlange",-.14,0,[[-1.75,.471],[-1.725,.519],[-1.664,.518],[-1.623,.482]],"gunmetal",56,["gunmetal","panel","gunmetal"])
for i in range(16):
    a=i*360/16
    cube(f"Pod__Vane{i:02}",(-1.91,-.14+.276*cos(radians(a)),.276*sin(radians(a))),(.074,.249,.046),"void",.16,(a,23,0))
lathe("Pod__Spinner",-.14,0,[[-1.99,.041],[-1.974,.09],[-1.931,.15],[-1.862,.177],[-1.759,.176]],"carbon",40)
lathe("Pod__CentralSleeve",-.13,0,[[-1.48,.401],[-.84,.463],[-.27,.44],[.15,.378],[.74,.376],[1.01,.422],[1.13,.462]],"void",48,["carbon","carbon","void","void","gunmetal","gunmetal"])
lathe("Pod__RearBarrel",-.14,0,[[.87,.443],[1.018,.482],[1.39,.474],[1.591,.455],[1.66,.473],[1.843,.48],[1.943,.452],[2.05,.462]],"gunmetal",56,["satin","gunmetal","gunmetal","satin","gunmetal","panel","carbon"])
lathe("Pod__NozzleLip",-.14,0,[[1.94,.439],[2.011,.477],[2.212,.47],[2.503,.406],[2.568,.363],[2.542,.324],[2.335,.309],[2.15,.271],[2.018,.26]],"void",64,["gunmetal","carbon","gunmetal","panel","satin","gunmetal","carbon","void"])
for i,(x,l,r,mat) in enumerate([(.58,.033,.407,"satin"),(.672,.025,.415,"gunmetal"),(.77,.035,.419,"gunmetal"),(.887,.027,.46,"satin"),(1.438,.022,.478,"satin"),(1.624,.016,.481,"void"),(1.688,.03,.497,"gunmetal"),(1.887,.033,.498,"gunmetal"),(1.981,.032,.483,"satin")]):
    cylinder(f"Pod__Rim{i}",(x,-.14,0),r,l,mat,sides=48)
for i in [-2,-1,0,1,2]:
    a=radians(i*17)
    cylinder(f"Pod__SleeveRib{i+2}",(.436,-.14+.402*sin(a),.402*cos(a)),.014,.75,"gunmetal",sides=8)
    pair(f"Pod__SleeveRib{i+2}")
for n,a,b,r in [
    ("Stay",(-1.45,.285,.42),(-1.219,-.34,.54),.052),
    ("ReturnPipe",(-.446,-.602,.446),(.561,-.593,.433),.038),
    ("PipeBend",(.56,-.593,.433),(.813,-.436,.43),.038),
]:
    strut("Pod__"+n,a,b,r);pair("Pod__"+n)

# Side marker blocks with four opaque reflectors (no holes or functional innards).
loft("Markers__Housing",[[-1.705,-.191,.605,.199,.184],[-1.64,-.19,.618,.241,.193],[-.77,-.19,.618,.222,.194],[-.616,-.19,.579,.172,.158]],"carbon",.33)
pair("Markers__Housing")
cube("Markers__DarkBezel",(-1.726,-.191,.617),(.046,.391,.345),"void",.23);pair("Markers__DarkBezel")
for i,(y,z) in enumerate([(-.095,.541),(-.095,.694),(-.281,.541),(-.281,.694)]):
    lathe(f"Markers__Reflector{i}",y,z,[[0,.028],[.011,.057],[.032,.062],[.05,.054]],"reflector",24,rot=(0,180,0),x=-1.718)
    pair(f"Markers__Reflector{i}")
cube("Markers__Rib",(-1.235,-.183,.818),(.771,.062,.014),"panel",.17);pair("Markers__Rib")

# Four swept, asymmetric vanes; front pair sits lower and ahead. Thin side tabs.
loft("Fins__Shoulder",[[-1.932,.332,.402,.027,.053],[-1.528,.291,.536,.095,.145],[-1.24,.256,.638,.037,.223],[-.977,.253,.588,.021,.159]],"carbon",.21)
pair("Fins__Shoulder")
# Build profile in x/y and swing around X: broad planform and bounded taper, not blocks.
plate("Fins__FrontRunner",[(-2.106,-1.43),(-1.871,-1.392),(-.706,-.719),(-.518,-.48),(-.817,-.448),(-1.912,-1.071)],0,.094,"carbon",rot=(48,0,0),pos=(0,-.286))
# Adjust origin and sweep to place broad thin runners laterally outside the pod.
# Positive local y maps to positive z; this authored profile flares to negative z.
pair("Fins__FrontRunner")
plate("Fins__RearRunner",[(1.018,-.537),(1.378,-.55),(2.23,-1.357),(1.955,-1.347),(.987,-.927),(.777,-.739)],.08,.092,"carbon",rot=(44,0,0),pos=(0,-.292))
pair("Fins__RearRunner")

# Tubular steering assembly; four visible fastenings and slim drop levers.
strut("Controls__Stem",(-1.08,1.048,.104),(-.894,1.42,.175),.043,"gunmetal");pair("Controls__Stem")
strut("Controls__Bar",(-.961,1.433,.155),(-.818,1.543,.395),.038,"carbon");pair("Controls__Bar")
strut("Controls__Grip",(-.836,1.516,.403),(-.69,1.395,.917),.063,"leather",24);pair("Controls__Grip")
strut("Controls__Lever",(-.787,1.44,.446),(-.683,1.296,.853),.017,"gunmetal",10);pair("Controls__Lever")
cube("Controls__Clamp",(-.832,1.525,.37),(.139,.12,.174),"carbon",.23,(0,12,9));pair("Controls__Clamp")
cube("Controls__Instrument",(-.995,1.415,0),(.188,.132,.341),"void",.30,(0,0,31))
cube("Controls__Glass",(-.939,1.472,0),(.129,.034,.26),"panel",.25,(0,0,31))

def round_tree(x):
    if isinstance(x,dict): return {k:round_tree(v) for k,v in x.items()}
    if isinstance(x,(tuple,list)): return [round_tree(v) for v in x]
    return round(x,6) if isinstance(x,float) else x

if __name__=="__main__":
    assert len(out)<=128,len(out)
    Path(__file__).with_name("vanta.json").write_text("[\n"+",\n".join("  "+json.dumps(round_tree(op),separators=(",",":")) for op in out)+"\n]\n")
    print(len(out),"Forge operations")
