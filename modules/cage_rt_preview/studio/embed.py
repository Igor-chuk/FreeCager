from pathlib import Path
import sys
p=Path(__file__).parent
sys.path.insert(0,str(p.parent))
from embed_source import write_embedded
write_embedded(p.parent/"cage_settings_menu_source.gen.h","CAGE_PLAYER_MENU",(p/"settings_ui.gd").read_text(encoding="utf-8"))
