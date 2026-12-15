"""Install into a closed trusted project. Never silently replace another add-on or the project config."""
import argparse
import os
from pathlib import Path
import shutil

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument("--project", required=True)
cli.add_argument("--update", action="store_true", help="Replace a previous install, keeping a backup under .godot")
args = cli.parse_args()
root = Path(args.project).resolve(strict=True)
dest = root / "addons" / "freecager_mcp"
if not (root / "project.godot").is_file() or any(p.is_symlink() or p.resolve() != p for p in (dest.parent, dest, root / ".godot")):
    cli.error("Choose a project directory without linked addon/cache folders.")
if dest.exists():
    if not args.update:
        cli.error("Add-on exists. Close the editor, then use --update to back it up and replace.")
    backup = root / ".godot" / ("mcp-backup-" + os.urandom(5).hex())
    backup.parent.mkdir(exist_ok=True)
    dest.rename(backup)
    print("Previous add-on:", backup)
shutil.copytree(Path(__file__).parent / "addons" / "freecager_mcp", dest)
print("Open FreeCager → Project Settings → Plugins → FreeCager MCP. Enable only in a trusted project.")
