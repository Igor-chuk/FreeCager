"""Operate the actual debug client (never the OS desktop)."""

from typing import Annotated, Literal

from mcp import types as t
from pydantic import Field


def register(server, call):
    @server.tool()
    async def play(action: Literal["main", "current", "custom", "stop"], path: str = "") -> t.CallToolResult:
        """Launch trusted game code via the editor, or stop our debug session. custom requires a saved res:// scene. Dirty editors are refused."""
        return await call("play", locals())

    @server.tool()
    async def runtime(action: Literal["status", "pause", "resume"] = "status") -> t.CallToolResult:
        """Inspect the live game, viewport size and actions; pause/resume play. Use tree, inspect, capture, graphics and logs on the game too."""
        return await call("runtime", locals(), "game")

    @server.tool()
    async def debugger(
        action: Literal["status", "break", "resume", "into", "over", "out", "frame", "locals"] = "status",
        frame: Annotated[int, Field(ge=0, le=500)] = 0,
    ) -> t.CallToolResult:
        """Native debugger controls for one MCP-launched game. Break/resume/step, list current frames, select a frame and read locals/members. No eval or remote attachment. Use runtime pause for gameplay pause."""
        return await call("debugger", locals())

    @server.tool()
    async def performance(reset: bool = False) -> t.CallToolResult:
        """Sample real play telemetry: last 360 frame intervals and percentiles, CPU/physics time (s), draw calls, primitives, active objects and memory (bytes). reset clears the window after reading."""
        return await call("performance", locals(), "game")

    @server.tool()
    async def watch(
        action: Literal["fields", "start", "read", "clear"] = "fields",
        path: str = ".",
        properties: Annotated[list[str], Field(max_length=8)] = [],
        count: Annotated[int, Field(ge=1, le=120)] = 30,
        interval_ms: Annotated[int, Field(ge=0, le=2000)] = 50,
    ) -> t.CallToolResult:
        """Discover script variables on the running node, or start a bounded time series of script/Inspector fields (e.g. health, position). Use read for progress and samples while driving input. One watch per run, no eval."""
        return await call("watch", locals(), "game")

    @server.tool(name="input")
    async def game_input(
        kind: Literal["action", "key", "click", "motion"],
        name: str = "",
        phase: Literal["tap", "press", "release"] = "tap",
        duration_ms: Annotated[int, Field(ge=20, le=5000)] = 100,
        strength: Annotated[float, Field(ge=0, le=1)] = 1,
        x: float = 0,
        y: float = 0,
        dx: float = 0,
        dy: float = 0,
        button: Literal[1, 2, 3] = 1,
    ) -> t.CallToolResult:
        """Inject a named game action/key or mouse motion/click in original game viewport pixels. Press auto-releases after 10s; no OS events."""
        return await call("input", locals(), "game")
