from pathlib import Path
p=Path(__file__).parent
(p.parent/'cage_settings_menu_source.gen.h').write_text('#pragma once\nstatic constexpr char CAGE_PLAYER_MENU[] = R"cage('+ (p/'settings_ui.gd').read_text() +')cage";\n')
