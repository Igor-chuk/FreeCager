"""CAGE scene behaviour authoring. Never executes project files on create or while inspecting."""
import contextlib, hashlib, json, math, os, re, sys, tempfile, zipfile
from pathlib import Path
KEY=re.compile(r'[a-z][A-Za-z0-9_]{0,62}\Z')
TYPES={'float','int','bool','String','NodePath','Vector2','Vector3','Color'}
RESERVED=set('and as assert await break breakpoint class class_name const continue elif else enum extends false for func if in is match namespace not null or pass preload return self signal static super trait true var void when while yield name owner script position rotation scale visible process_mode process_priority process_physics_priority process_thread_group process_thread_group_order process_thread_messages physics_interpolation_mode auto_translate_mode editor_description unique_name_in_owner scene_file_path multiplayer authority native_source _ready _process _physics_process _exit_tree class_db'.split())
def ensure(x,m):
    if not x: raise ValueError(m)
def user_source(project,path):
    ensure(isinstance(path,str) and path.startswith('res://'),'Choose a path inside res:// in this project.')
    rel=path[6:]; parts=rel.split('/')
    ensure(rel and len(rel)<=500 and all(p not in ('','.','..') and not p.startswith('.') and not any(ord(c)<32 or c in '\\:"*?<>|\x7f' for c in p) for p in parts),'Invalid project path or filename.')
    ensure(parts[0]!='native','native/ is reserved for generated registration. Choose a gameplay folder such as scripts/.')
    dest=project
    for part in parts:
        dest=dest/part; ensure(not dest.is_symlink(),'Symlink not permitted: '+str(dest))
    ensure(dest.parent.is_dir(),'Choose an existing project folder.')
    ensure(dest.suffix in ('.rs','.cpp'),'Choose a .rs or .cpp source file.')
    return dest
def ident(path):return 'cb_'+hashlib.sha256(path.encode()).hexdigest()[:20]
def assets():
    if zipfile.is_zipfile(sys.argv[0]):
        with zipfile.ZipFile(sys.argv[0]) as z: return {n[10:]:z.read(n) for n in z.namelist() if n.startswith('behaviour/') and not n.endswith('/')}
    return {f.name:f.read_bytes() for f in (Path(__file__).parent/'behaviour').iterdir() if f.is_file()}
def encoded(mods):return (json.dumps({'schema':1,'modules':mods},ensure_ascii=False,indent=2)+'\n').encode()
def lang_for(path):return 'rust' if path.endswith('.rs') else 'cpp'
def adapter_file(project,mod):
    from cage_native import under
    n=under(project,'native/bindings/'+mod['id'])
    dst=n/(Path(mod['behaviour']).name+'.gd')
    ensure(len(dst.name.encode('utf8'))<=255 and not dst.is_symlink(),'Invalid binding filename.')
    return dst
def lines(code):
    fields=[]; seen=set()
    for no,raw in enumerate(code.splitlines(),1):
        m=re.match(r'^\s*//\s*@export(.*)$',raw)
        if not m:continue
        clause=m.group(1).strip()
        if clause.startswith(('_group ','_category ')):
            kind,group=clause.split(' ',1);group=group.strip()
            ensure(group and len(group)<=64 and all(ord(c)>=32 for c in group),'Invalid @export_group on line '+str(no))
            fields.append('@export'+kind+'('+json.dumps(group,ensure_ascii=False)+')');continue
        g=re.fullmatch(r'([a-z][A-Za-z0-9_]{0,62})\s*:\s*(\w+)\s*=\s*(.+)',clause)
        ensure(g,'Invalid export on line '+str(no)+': use // @export speed: float = 2.0 | range(-20,20,0.1)')
        key,tp,rhs=g.groups(); ensure(key not in seen and key not in RESERVED,'Duplicate or reserved export: '+key)
        ensure(tp in TYPES,'Unsupported export type on line '+str(no)+': '+tp)
        try:
            obj,end=json.JSONDecoder().raw_decode(rhs)
        except ValueError as e:raise ValueError('Invalid default for '+key+' (use JSON values): '+str(e))
        tail=rhs[end:].strip()
        ensure(len(seen)<96,'Maximum 96 Inspector properties per component');seen.add(key)
        number=lambda x:type(x) in (float,int) and math.isfinite(x)
        if tp in ('int','float'):
            ensure(number(obj) and (tp=='float' or type(obj) is int and -(2**63)<=obj<2**63),'Invalid numeric default: '+key)
            expr=str(float(obj)) if tp=='float' else str(obj)
        elif tp=='bool':ensure(type(obj) is bool,'Expected true/false: '+key);expr='true' if obj else 'false'
        elif tp in ('String','NodePath'):
            ensure(isinstance(obj,str) and len(obj)<4096,'Invalid text default: '+key)
            expr=json.dumps(obj,ensure_ascii=False);expr=('NodePath('+expr+')') if tp=='NodePath' else expr
        else:
            count={'Vector2':2,'Vector3':3,'Color':4}[tp];ensure(isinstance(obj,list) and len(obj)==count and all(number(v) for v in obj),'Invalid vector/color components: '+key)
            expr=tp+'('+', '.join(map(str,obj))+')'
        dec='@export'
        if tail:
            h=re.fullmatch(r'\|\s*range\(\s*([^()]*)\s*\)',tail)
            ensure(h and tp in ('int','float'),'Unsupported Inspector hint for '+key)
            nums=[float(x.strip()) for x in h.group(1).split(',')]
            ensure(len(nums) in (2,3) and all(math.isfinite(x) for x in nums) and nums[0]<nums[1] and (len(nums)==2 or nums[2]>0),'Invalid range for '+key)
            if tp=='int':ensure(all(x==int(x) for x in nums),'Integral range expected for '+key)
            dec='@export_range('+', '.join(str(int(x)) if tp=='int' else str(x) for x in nums)+')'
        fields.append(f'{dec} var {key}: {tp} = {expr}')
    return fields
def render_binding(mod,source):
    fields=lines(source);path=mod['behaviour'];cls=mod['class'];body='\n'.join(fields)
    # This transparent, standard Script is serialized by the ordinary editor, without custom Inspector UI.
    return (f'# CAGE Native Binding v1 | {path}\n# Generated from the // @export declarations in the source above. Build to refresh.\nextends Node\n\n'+body+
        f'\n\nconst _NATIVE: StringName = &"{cls}"\nvar _native_available := false\n'
        'func _ready() -> void:\n\t_native_available = ClassDB.class_exists(_NATIVE)\n\tif not _native_available:\n'
        +'\t\tpush_warning('+json.dumps('Native code not registered: '+path+'. Open Project > Tools > CAGE Native Sources, Build and register, then reopen.',ensure_ascii=False)+')\n'
        +'\t\tset_process(false)\n\t\tset_physics_process(false)\n\t\treturn\n\tClassDB.class_call_static(_NATIVE, &"tick", self, 0, 0.0)\n'
        +'\nfunc _process(delta: float) -> void:\n\tif _native_available:\n\t\tClassDB.class_call_static(_NATIVE, &"tick", self, 1, delta)\n'
        +'\nfunc _physics_process(delta: float) -> void:\n\tif _native_available:\n\t\tClassDB.class_call_static(_NATIVE, &"tick", self, 2, delta)\n'
        +'\nfunc _exit_tree() -> void:\n\tif _native_available:\n\t\tClassDB.class_call_static(_NATIVE, &"tick", self, 3, 0.0)\n').encode()
def generated_hash_path(native,i):
    from cage_native import under
    return under(native,'src/'+i+'/binding.sha256')
def create(project,path,lang,header=None):
    from cage_native import under,read_manifest,atomic_write
    f=user_source(project,path);ensure(lang==lang_for(path),'File extension does not match chosen language.')
    ensure(not f.exists(),'Source file already exists; refusing to overwrite: '+path)
    i=ident(path); n=under(project,'native'); ensure(not n.exists() or n.is_dir(),'native is not a directory')
    mf=under(n,'cage-native.json');old=mf.read_bytes() if mf.exists() else None
    ensure(old is not None or not n.exists(),'Will not take over an existing unmanaged native/ directory.')
    mods=read_manifest(n) if old is not None else []
    cls='CageNodeBehaviour_'+i[3:]; ensure(len(mods)<64 and all(m['id']!=i and m['class']!=cls for m in mods),'Behaviour already registered for '+path)
    unit=under(n,'src/'+i);ext=f.suffix;entry={'id':i,'class':cls,'language':lang,'sources':['src/'+i+'/bridge.cpp'],'behaviour':path}
    dst=adapter_file(project,entry);ensure(not unit.exists() and not dst.exists(),'Generated files already exist; no source was changed.')
    a=assets();src=a['template'+ext]; companion=None; header_bytes=None
    if header:
        ensure(lang=='cpp' and header in ('h','hpp'),'Companion headers apply only to C++ (.h or .hpp).')
        companion=user_source(project,path).with_suffix('.'+header)
        ensure(not companion.exists() and not companion.is_symlink(),'Companion header exists. Choose just .cpp or a new name. Refusing to overwrite: '+str(companion))
        header_bytes=(b'// Project-owned C++ header. Edit in the normal Script workspace.\n#pragma once\n#include "cage_behaviour.hpp"\n\nnamespace native_component {\ninline constexpr double distance_scale = 1.0;\n}\n')
        src=src.replace(b'#include "cage_behaviour.hpp"',('#include "'+companion.name+'"').encode()).replace(b'node->number("speed") * delta',b'node->number("speed") * delta * native_component::distance_scale')
    binding=render_binding(entry,src.decode())
    from cage_native import starter_files
    support={'bridge.cpp':a['bridge.cpp'],'cage_behaviour.hpp':a['cage_behaviour.hpp'],'cage_behaviour.rs':a['cage_behaviour.rs'],'gdextension_interface.h':starter_files()['src/gdextension_interface.h'],'.gdignore':b'','binding.sha256':hashlib.sha256(binding).hexdigest().encode()}
    # Exclusive publication on creation; rollback only the files and directories created by this invocation.
    made=[];dirs=[]
    def mkdir(d):
        if not d.exists():mkdir(d.parent);d.mkdir();dirs.append(d)
    def write(d,b):
        mkdir(d.parent)
        with d.open('xb') as z:made.append(d);z.write(b)
    try:
        write(f,src)
        if companion:write(companion,header_bytes)
        for k,b in support.items():write(unit/k,b)
        write(dst,binding)
        if old is None:write(mf,encoded([*mods,entry]))
        else:
            ensure(mf.read_bytes()==old,'Manifest changed during creation; retry.');atomic_write(mf,encoded([*mods,entry]))
    except BaseException:
        for p in reversed(made):p.unlink(missing_ok=True)
        for d in reversed(dirs):
            with contextlib.suppress(OSError):d.rmdir()
        raise
    print('Created '+path+'. No compiler was started.\nScene binding: res://'+dst.relative_to(project).as_posix()+'\nAfter editing, choose Build and register for this project; reopen to load the native binary.')
def stage_binding(project,mod):
    from cage_native import hashfile
    dst=adapter_file(project,mod);ref=generated_hash_path(project/'native',mod['id'])
    ensure(dst.is_file() and ref.is_file() and hashfile(dst)==ref.read_text(),'Generated scene adapter has manual edits or is missing: '+str(dst)+'. Preserve the edits before rebuilding.')
    source=user_source(project,mod['behaviour'])
    return dst,ref,render_binding(mod,source.read_text('utf8'))
