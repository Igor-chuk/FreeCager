"""Generate embeddable GDScript without dependencies on res:// or editor plugins."""
from pathlib import Path
import sys
p=Path(__file__).parent
def inner(s):
 return '\n'.join(('\t'+l if l else '') for l in s.splitlines())+'\n'
def make():
 shader=(p/'shaders.gd').read_text().split('\n',1)[1]
 effect=(p/'effect.gd').read_text().split('\n',1)[1].replace('const S = preload("shaders.gd")','class S extends RefCounted:\n'+inner(shader))
 ctrl=(p/'controller.gd').read_text().replace('const Effect = preload("effect.gd")','class Effect extends CompositorEffect:\n'+inner(effect))
 return ctrl
if __name__=='__main__':
 source=make()
 if len(sys.argv)>1:Path(sys.argv[1]).write_text(source)
 else:(p.parent/'cage_path_view_source.gen.h').write_text('#pragma once\nstatic constexpr char CAGE_PATH_VIEW_SOURCE[] = R"cage('+source+')cage";\n')
