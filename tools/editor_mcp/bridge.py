"""Local request channel for the editor and its debug instance. No network listener."""

from __future__ import annotations

import asyncio
import json
import secrets
import time
from pathlib import Path

from mcp import types as t


def result(data: dict) -> t.CallToolResult:
    image = data.pop("_png", None)
    content = [t.TextContent(type="text", text=json.dumps(data, ensure_ascii=False))]
    if image:
        content.append(t.ImageContent(type="image", mimeType="image/png", data=image))
    return t.CallToolResult(content=content, structuredContent=data, isError="error" in data)


class Project:
    def __init__(self, path: str):
        self.root = Path(path).expanduser().resolve(strict=True)
        if not (self.root / "project.godot").is_file() or (self.root / "project.godot").is_symlink():
            raise ValueError("--project must name a project directory containing project.godot")
        self.lock = asyncio.Lock()

    def channel(self, target: str) -> Path:
        path = self.root
        for part in (".godot", "freecager_mcp", target):
            path = path / part
            if path.is_symlink() or path.resolve() != path:
                raise ValueError("Bridge directory cannot be a symbolic link")
        return path

    def request_path(self, path: Path) -> dict:
        if path.is_symlink() or path.stat().st_size > 12_000_000:
            raise ValueError("Invalid local bridge reply")
        return json.loads(path.read_text(encoding="utf-8"))

    async def call(self, operation: str, arguments: dict, target="editor", timeout=15):
        async with self.lock:
            try:
                box = self.channel(target)
                if not (box / "session").is_file():
                    hint = (
                        "Enable FreeCager MCP in Project Settings → Plugins and check --project."
                        if target == "editor"
                        else "Start a debug play session from the MCP editor; wait for its probe."
                    )
                    return result({"error": "OFFLINE", "target": target, "hint": hint})
                session = self.request_path(box / "session")
                if time.time() - session["updated"] > 10:
                    return result({"error": "STALE_SESSION", "hint": f"Wait for {target} to finish loading."})
                key = secrets.token_hex(16)
                reply = box / (key + ".out")
                temp = box / (key + ".tmp")
                request = box / (key + ".in")
                payload = json.dumps(
                    dict(session=session["session"], expires=time.time() + timeout, op=operation, args=arguments),
                    ensure_ascii=False,
                    allow_nan=False,
                )
                if len(payload.encode()) > 1_000_000:
                    return result({"error": "REQUEST_TOO_LARGE", "hint": "Split this operation into smaller units."})
                with temp.open("x", encoding="utf-8") as file:
                    file.write(payload)
                temp.replace(request)
                try:
                    deadline = time.monotonic() + timeout
                    while time.monotonic() < deadline:
                        if reply.is_file():
                            return result(self.request_path(reply))
                        await asyncio.sleep(0.035)
                    return result({
                        "error": "TIMEOUT",
                        "operation": operation,
                        "hint": "Inspect status before retrying; an in-flight command may have completed.",
                    })
                finally:
                    request.unlink(missing_ok=True)
                    reply.unlink(missing_ok=True)
            except (OSError, KeyError, ValueError, TypeError) as exc:
                return result({
                    "error": "BRIDGE_UNAVAILABLE",
                    "detail": str(exc),
                    "hint": "Check the project, editor, MCP toolbar and debug session.",
                })
