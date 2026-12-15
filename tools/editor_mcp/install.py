"""Install into a closed trusted project. Never silently replace another add-on or the project config."""

import argparse
import json
import os
import shutil
import sys
from pathlib import Path

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument("--project", required=True)
cli.add_argument("--update", action="store_true", help="Replace a previous install, keeping a backup under .godot")
cli.add_argument(
    "--forge", action="store_true", help="Install CAGE Forge instead of the MCP add-on. Run once per desired add-on."
)
args = cli.parse_args()
addon = "cage_forge" if args.forge else "freecager_mcp"
name = "CAGE Forge" if args.forge else "FreeCager MCP"
backup_prefix = "forge-backup-" if args.forge else "mcp-backup-"
root = Path(args.project).resolve(strict=True)
dest = root / "addons" / addon
if (
    not (root / "project.godot").is_file()
    or (root / "project.godot").is_symlink()
    or any(p.is_symlink() or p.resolve() != p for p in (dest.parent, dest, root / ".godot"))
):
    cli.error("Choose a project directory without linked addon/cache folders.")
if dest.exists():
    if not args.update:
        cli.error("Add-on exists. Close the editor, then use --update to back it up and replace.")
    manifest = dest / "plugin.cfg"
    if not manifest.is_file() or manifest.is_symlink() or f'name="{name}"' not in manifest.read_text(encoding="utf-8"):
        cli.error(f"This is not a {name} installation; refusing to replace it.")
    backup = root / ".godot" / (backup_prefix + os.urandom(5).hex())
    backup.parent.mkdir(exist_ok=True)
    dest.rename(backup)
    print("Previous add-on:", backup)
shutil.copytree(Path(__file__).parent / "addons" / addon, dest)
if args.forge:
    print("Open FreeCager → Project Settings → Plugins → CAGE Forge. No MCP or runtime dependency required.")
    raise SystemExit(0)
print("Local MCP client configuration (use this Python environment with requirements installed):")
print(
    json.dumps(
        {
            "mcpServers": {
                "freecager": {
                    "command": sys.executable,
                    "args": [str(Path(__file__).resolve().with_name("server.py")), "--project", str(root)],
                }
            }
        },
        indent=2,
        ensure_ascii=False,
    )
)
print("Open FreeCager → Project Settings → Plugins → FreeCager MCP. Enable only in a trusted project.")
