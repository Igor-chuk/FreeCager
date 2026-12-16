"""Local installation/transport checks. No editor or network needed; integration.py runs the editor."""

from __future__ import annotations

import asyncio
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
from bridge import Project  # noqa: E402


class Installation(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.config = self.root / "project.godot"
        self.config.write_text("config_version=5\n", encoding="utf-8")
        self.install = [sys.executable, HERE / "install.py", "--project", self.root]

    def test_existing_addon_and_config(self):
        subprocess.run(self.install, capture_output=True, check=True)
        self.assertNotEqual(subprocess.run(self.install, capture_output=True).returncode, 0)
        subprocess.run([*self.install, "--update"], capture_output=True, check=True)
        self.assertEqual(self.config.read_text(), "config_version=5\n")
        self.assertTrue(list((self.root / ".godot").glob("mcp-backup-*/plugin.cfg")))

    def test_forge_install_is_separate(self):
        install = [*self.install, "--forge"]
        subprocess.run(install, capture_output=True, check=True)
        self.assertFalse((self.root / "addons/freecager_mcp").exists())
        subprocess.run(self.install, capture_output=True, check=True)
        self.assertNotEqual(subprocess.run(install, capture_output=True).returncode, 0)
        subprocess.run([*install, "--update"], capture_output=True, check=True)
        self.assertTrue(list((self.root / ".godot").glob("forge-backup-*/plugin.cfg")))
        self.assertTrue((self.root / "addons/freecager_mcp/plugin.cfg").is_file())
        self.assertEqual(self.config.read_text(), "config_version=5\n")

    def test_reject_unrelated_addon(self):
        dest = self.root / "addons" / "freecager_mcp"
        dest.mkdir(parents=True)
        flag = dest / "plugin.cfg"
        flag.write_text('name="Another plugin"')
        self.assertNotEqual(subprocess.run([*self.install, "--update"], capture_output=True).returncode, 0)
        self.assertEqual(flag.read_text(), 'name="Another plugin"')

    def test_absent_and_stale(self):
        project = Project(str(self.root))
        reply = asyncio.run(project.call("status", {}))
        self.assertEqual(json.loads(reply.content[0].text)["error"], "OFFLINE")
        box = project.channel("editor")
        box.mkdir(parents=True)
        (box / "session").write_text(json.dumps({"session": "fixture", "updated": 0}))
        reply = asyncio.run(project.call("status", {}))
        self.assertEqual(json.loads(reply.content[0].text)["error"], "STALE_SESSION")
        (box / "session").write_text(json.dumps({"session": "fixture", "updated": time.time()}))
        reply = asyncio.run(project.call("status", {}, timeout=0.05))
        self.assertEqual(json.loads(reply.content[0].text)["error"], "TIMEOUT")
        self.assertEqual([p.name for p in box.iterdir()], ["session"])
        reply = asyncio.run(project.call("status", {"text": "a" * 1_000_000}))
        self.assertEqual(json.loads(reply.content[0].text)["error"], "REQUEST_TOO_LARGE")

    def test_no_linked_install_or_transport(self):
        cache = self.root / ".godot"
        folder = self.root / "cache"
        folder.mkdir()
        try:
            cache.symlink_to(folder, target_is_directory=True)
        except (OSError, NotImplementedError):
            self.skipTest("directory symlinks unavailable")
        self.assertNotEqual(subprocess.run(self.install, capture_output=True).returncode, 0)
        with self.assertRaises(ValueError):
            Project(str(self.root)).channel("editor")


if __name__ == "__main__":
    unittest.main()
