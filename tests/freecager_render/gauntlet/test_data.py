"""Run data-only cases in isolation without importing or modifying Studio."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
src = here.parents[2] / "modules/cage_rt_preview/pathview"
with tempfile.TemporaryDirectory() as tmp:
    project = Path(tmp)
    (project / "project.godot").write_text("config_version=5\n")
    mcp = here.parents[2] / "tools/editor_mcp"
    for fixture in ("examples/studio/boughs.gd","addons/cage_forge/materials.gd","addons/cage_forge/maps.gd"):
        shutil.copy(mcp / fixture, project)
    for gd in [*src.glob("*.gd"), *here.glob("*_test.gd")]:
        shutil.copy(gd, project)
    for case in sorted(project.glob("*_test.gd")):
        result = subprocess.run([sys.argv[1], *(["--rendering-method","forward_plus","--audio-driver","Dummy"] if case.name in ("snapshot_test.gd","scatter_test.gd") else ["--headless"]), "--path", tmp, "--script", "res://"+case.name,
                                 "--quit-after", "5"], timeout=45, capture_output=True, text=True)
        print(result.stdout, result.stderr)
        if result.returncode or "SCRIPT ERROR:" in result.stderr or " PASS" not in result.stdout:
            raise SystemExit(1)
