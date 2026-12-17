"""CAGE Forge: native geometry, selection, studio camera and verified export."""

from __future__ import annotations

import asyncio
from typing import Annotated, Literal

from mcp import types as t
from pydantic import BaseModel, ConfigDict, Field

Name = Annotated[str, Field(pattern=r"^[a-zA-Z_][a-zA-Z0-9_]{0,47}$")]
XYZ = tuple[float, float, float]
Index = Annotated[int, Field(ge=0, le=16383)]
Edge = tuple[Index, Index]
Station = tuple[float, float, float, float, float]
Finish = Name


class SourceFace(BaseModel):
    model_config = ConfigDict(extra="forbid")
    part: Name
    face: Index


class FinishParameters(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    type: Literal["PBR", "Brushed", "Alloy", "Hide", "Knurl", "Enamel", "Lacquer", "Pearlcoat"] | None = None
    color: str | None = Field(None, pattern=r"^#?[a-fA-F0-9]{6}$")
    metallic: float | None = Field(None, ge=0, le=1)
    roughness: float | None = Field(None, ge=0, le=1)
    emission: str | None = Field(None, pattern=r"^#?[a-fA-F0-9]{6}$")
    energy: float | None = Field(None, ge=0, le=6)
    grain: float | None = Field(None, ge=0, le=1)
    grain_scale: float | None = Field(None, ge=4, le=240)


class Modifier(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    kind: Literal["Mirror", "Array", "Polar"]
    enabled: bool | None = None
    pivot: float | None = None
    axis: Literal["x", "y", "z"] | None = None
    count: int | None = Field(None, ge=2, le=32, description="Array 2–12; Polar 2–32 including the original.")
    origin: XYZ | None = Field(None, description="Polar center XYZ. Equally spaced around axis over 360°.")
    offset: XYZ | None = None


class CrossSection(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    x: float = Field(ge=-10000, le=10000)
    yz: list[tuple[float, float]] = Field(
        min_length=3, max_length=32, description="Convex CCW local YZ corners in corresponding order."
    )


class Shape(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    op: Literal[
        "box",
        "cylinder",
        "loft",
        "profile",
        "lathe",
        "round",
        "tube",
        "rails",
        "shade",
        "transform",
        "extrude",
        "inset",
        "bridge",
        "bevel",
        "duplicate",
        "finish",
        "delete",
        "modifiers",
        "material",
    ]
    part: Name
    first: SourceFace | None = None
    second: SourceFace | None = None
    waist: float | None = Field(None, ge=0.1, le=3)
    rise: float | None = Field(None, ge=-1, le=1, description="Bridge: vertical bow at midspan as a fraction of cap distance; use ≥3 segments.")
    drift: float | None = Field(None, ge=-1, le=1, description="Bridge: signed lateral bow, same units as rise. Uses chord × up.")
    weld: bool | None = Field(None, description="Merge both parents and bridge into one part. Undo restores parents.")
    params: FinishParameters | None = Field(
        None,
        description="Bounded PBR or built-in procedural shader. For material, part is the new/editable material name.",
    )
    stack: list[Modifier] | None = Field(
        None, max_length=6, description="Ordered non-destructive Mirror/Array/Polar stack; [] clears it."
    )
    path: list[tuple[float, float, float, float]] | None = Field(
        None,
        min_length=2,
        max_length=32,
        description="Tube control points [X,Y,Z,radius]. Coordinates in model space, positive radii.",
    )
    steps: int | None = Field(
        None, ge=1, le=8, description="Tube or rails cubic samples per span. 1 uses the control polyline."
    )
    replace: bool | None = Field(
        None,
        description="Tube or rails: rebuild attached controls, preserving the stack, shading and unspecified strip finishes.",
    )
    angle: float | None = Field(
        None, ge=0, le=89, description="shade: smooth shared edges up to this dihedral angle in degrees. 0 is flat."
    )
    weighted: bool | None = Field(None, description="shade: add area weighting to corner angle weighting.")
    split_material: bool | None = Field(None, description="shade: keep boundaries between finishes sharp.")
    uv_scale: float | None = Field(None, ge=0.01, le=100, description="shade: multiply UV tiling on this part.")
    segments: int | None = Field(
        None, ge=1, le=8, description="round: outward cap strips; bevel: inward arc segments per selected edge."
    )
    sections: list[CrossSection] | None = Field(
        None, min_length=2, max_length=64, description="rails: ordered along +X, same corner count at all sections."
    )
    linear_spans: list[Annotated[int, Field(ge=0, le=62)]] | None = Field(
        None,
        max_length=63,
        description="rails: 0-based intervals to keep straight, even at steps > 1. [] restores all curves.",
    )
    strips: list[Finish] | None = Field(
        None, max_length=32, description="rails: one finish per section edge running the full loft length."
    )
    size: XYZ | None = Field(None, description="Box dimensions, default unit cube.")
    at: XYZ | None = Field(None, description="Translate new shell after rotating about local origin.")
    outline: list[tuple[float, float]] | None = Field(
        None, min_length=3, max_length=64, description="CCW simple XY polygon for profile."
    )
    depth: float | None = Field(None, gt=0, description="Profile thickness along Z.")
    sweep: tuple[float, float] | None = Field(None, description="Profile XY shift from lower to upper Z face.")
    radial: list[tuple[float, float]] | None = Field(
        None,
        min_length=2,
        max_length=64,
        description="Lathe stations [X,radius], positive radius; reverse toward last cap to model a recess.",
    )
    bands: list[Finish] | None = Field(
        None, max_length=63, description="Optional lathe finishes by station pair; caps use finish."
    )
    radius: float | None = None
    length: float | None = Field(None, description="Cylinder along X. Rotate Z 90 degrees to stand upright.")
    sides: int | None = Field(None, ge=3, le=64, description="Circular profile for cylinder/loft/lathe; tube 4–32.")
    rings: list[Station] | None = Field(
        None,
        min_length=2,
        max_length=64,
        description="Loft stations [x, y, z, halfHeight, halfDepth], strictly increasing X.",
    )
    chamfer: float | None = Field(
        None, ge=0, le=0.98, description="Clip box or rectangular loft corners by fraction. Do not mix with sides."
    )
    finish: Finish | None = None
    face: Index | None = None
    vertex: Index | None = None
    edge: Edge | None = Field(None, description="Adjacent vertex indices, either order.")
    edges: list[Edge] | None = Field(
        None,
        min_length=1,
        max_length=32,
        description="bevel: one connected chain or loop of original vertex pairs. Do not combine with edge.",
    )
    clamp: bool | None = Field(
        None, description="bevel: allow width to shrink to a safe limit. Effective width in bevels[].width."
    )
    delta: XYZ | None = None
    rotate: XYZ | None = Field(None, description="Degrees, Godot YXZ Euler.")
    scale: XYZ | None = Field(None, description="Positive per-axis factors.")
    pivot: XYZ | None = None
    distance: float | None = Field(
        None, gt=0, description="Extrusion along normal, or round cap height (defaults to width)."
    )
    inset: float | None = Field(
        None, gt=0, le=0.98, description="Fraction towards cap center, also usable with extrusion."
    )
    width: float | None = Field(None, gt=0, description="Bevel plane offset, or round cap inward rim width.")
    as_: Name | None = Field(None, alias="as", description="New name, required for duplicate.")
    mirror: Literal["x", "y", "z"] | None = Field(
        None, description="Duplicate on opposite side of axis plane through origin or pivot."
    )


class RenderLook(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    mode: Literal["Model", "Render"] | None = None
    lighting: Literal["Neutral", "Warm", "Overcast", "Softbox", "Canopy", "Quay"] | None = None
    shadows: bool | None = None
    ground: bool | None = None
    effects: bool | None = None
    key: float | None = Field(None, ge=0.1, le=4)
    exposure: float | None = Field(None, ge=-2, le=2)
    light_yaw: float | None = Field(None, ge=-180, le=180)


class MotionData(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class Joint(MotionData):
    name: Name
    pivot: XYZ = Field(description="Absolute pivot in model space.")
    parent: Name | Literal[""] | None = Field(None, description="Parent joint name; empty or omitted for a root.")
    min_deg: XYZ | None = None
    max_deg: XYZ | None = None


class Binding(MotionData):
    part: Name
    bone: Name
    second: Name | None = None
    envelope: float | None = Field(None, ge=0.0001, le=1000, description="Automatic 4-slot gradient around the chain from bone to its descendant second. Radius in model units; do not combine with axis or weight.")
    weight: float | None = Field(None, ge=0, le=1, description="Fraction for second bone; default .5.")
    axis: Literal["x", "y", "z"] | None = None
    start: float | None = None
    end: float | None = None


class Reach(MotionData):
    tip: Name
    target: XYZ
    weight: float = Field(1, ge=0, le=1)
    iterations: int = Field(10, ge=1, le=32)
    links: int = Field(2, ge=1, le=16)
    pole: XYZ | None = Field(None, description="Optional model-space knee/elbow guide for a two-link chain. Orient the bend without changing the end target.")


class MotionKey(MotionData):
    bone: Name
    frame: int = Field(ge=0, le=36000)
    xyz: XYZ
    clip: Name | None = None
    channel: Literal["translate", "rotate", "scale", "target"] = "rotate"
    curve: Literal["step", "linear", "cubic"] = "linear"


class Contact(MotionData):
    frame: float = Field(ge=0, le=36000)
    u: float = Field(ge=0, le=1, description="Fraction across the panel from the left.")
    v: float = Field(ge=0, le=1, description="Fraction up from the base.")
    force: float = Field(ge=0.01, le=8)


class Panel(MotionData):
    """Cut one static, closed Forge solid. Up to 4096 triangles, 16 finishes."""
    cut: Literal["shell", "volume"] | None = Field(
        None, description="shell: XY prisms; volume: oblique 3D splits with continuous flex."
    )
    collision: Literal["floor", "debris"] | None = Field(
        None, description="floor: analytic bounce; debris: fixed-step fragment proxy contacts."
    )
    contact_fx: Literal["none", "dust", "spray"] = "none"
    part: Name
    seed: int = Field(137, ge=0, le=2147483647)
    material: Literal["wood", "glass", "clay", "rubber"] = "wood"
    support: Literal["bottom", "top", "sides"] = "bottom"
    count: int = Field(48, ge=8, le=96)
    floor_y: float | None = None
    gravity: float = Field(9.81, ge=0.1, le=50)
    rebound: float = Field(0.18, ge=0, le=1)
    dent: float | None = Field(None, ge=0, le=1)
    flex: float | None = Field(None, ge=0, le=1)
    radius: float = Field(0.24, ge=0.02, le=2)
    toughness: float = Field(1, ge=0.02, le=100)
    hits: list[Contact] = Field(default_factory=list, max_length=16)


class FlowLayer(MotionData):
    kind: Literal["dust", "leaves", "spray", "foam"]
    seed: int = Field(137, ge=0, le=2147483647)
    count: int = Field(96, ge=1, le=2048)
    origin: XYZ = (0, 0, 0)
    wind: XYZ = (0.18, 0, 0)
    radius: float = Field(0.2, ge=0, le=100)
    start: float = Field(0, ge=0, le=36000, description="Seconds from start of take.")
    burst: bool = False
    floor_y: float = -100
    life: float | None = Field(None, ge=0.05, le=120)
    size: float | None = Field(None, ge=0.001, le=100)
    speed: float | None = Field(None, ge=0, le=100)
    swirl: float = Field(0.1, ge=-20, le=20)
    color: str | None = Field(None, pattern=r"^#?[a-fA-F0-9]{6}$")
    opacity: float | None = Field(None, ge=0, le=1)


class ClipTransfer(MotionData):
    take: Name = Field(description="Sibling Forge take in this scene. Copies authored keys only, never scene scripts.")
    clip: Name | None = Field(None, description="Defaults to the source take's active clip.")
    name: Name = Field(description="New unused clip name. Becomes active on the new take.")
    remap: dict[Name, Name] = Field(default_factory=dict, max_length=256, description="Optional source→destination bone names. Preserve spine/limb parent relationships and IK link counts.")


class Take(MotionData):
    retarget: ClipTransfer | None = Field(None, description="Bake one time-normalized copy from a compatible Forge rig and retain the destination bindings.")
    panel: Panel | None = None
    flows: list[FlowLayer] = Field(default_factory=list, max_length=8)
    fps: int = Field(24, ge=1, le=120)
    frames: int = Field(48, ge=1, le=36000)
    loop: bool = True
    active: Name = "Main"
    overlay: Name | Literal[""] | None = Field(None, description="Second clip name; empty or omitted to clear the overlay.")
    mix: float = Field(0.5, ge=0, le=1)
    keys: list[MotionKey] = Field(default_factory=list, max_length=4096)
    bones: list[Joint] = Field(default_factory=list, max_length=256)
    bindings: list[Binding] = Field(default_factory=list, max_length=256)
    ik: list[Reach] = Field(default_factory=list, max_length=16)


def register(server, call):
    async def rendered(response):
        # The editor's transport is synchronous; wait for its real post-draw
        # event without delaying the UI thread or forcing a nested render.
        for _ in range(50):
            ticket = (response.structured_content or {}).get("pending_render")
            if not ticket:
                break
            await asyncio.sleep(0.04)
            response = await call("forge_capture", {"ticket": ticket})
        else:
            return t.CallToolResult(
                content=[t.TextContent(type="text", text='{"error":"RENDER_TIMEOUT"}')], isError=True
            )
        return response

    @server.tool()
    async def forge_capabilities(operation: str = "") -> t.CallToolResult:
        """Read exact forge_edit per-op allowed/required fields, constraints, executable example batches, limits and transaction rules from installed Forge. Pass operation (e.g. rails or bevel), or omit for all. No open scene or edit permission required."""
        return await call("forge_capabilities", locals())

    @server.tool()
    async def forge_inspect(
        model: str = "",
        part: str = "",
        offset: Annotated[int, Field(ge=0)] = 0,
        limit: Annotated[int, Field(ge=1, le=128)] = 48,
        guard_only: bool = False,
        take: str = "",
        at_frame: Annotated[float, Field(ge=0, le=36000)] = 0,
        measure: Annotated[
            tuple[SourceFace, SourceFace] | None,
            Field(
                description="Compare two source faces in model-local space. Reports center distance, normal angle, signed gap along first normal and near-coplanar overlap warnings. No modifier copies."
            ),
        ] = None,
        tolerance: Annotated[
            float | None,
            Field(
                ge=0, le=1, description="Measure: max allowed gap in local units for overlap warning (default 0.0001)."
            ),
        ] = None,
    ) -> t.CallToolResult:
        """Pass take and at_frame to inspect the authored recipe on the current source, model-space joints and release counts. This does not read later manual AnimationPlayer changes. Read Forge models and live human selection, scene_id/version, bounds and counts. Pass part for paged vertices, faces, normals, centers, finishes, editable tube or rail controls and shading. Coordinates are model local; faces are CCW and indices start at zero. guard_only=true returns a lightweight model revision. Reuse guard returned by successful Forge calls or Forge history for the same model: model+scene_id+version for view, include source_id for edit/export/shot. Reinspect after a stale error."""
        args = locals().copy()
        if measure is not None:
            args["measure"] = [face.model_dump() for face in measure]
        return await call("forge_inspect", args)

    @server.tool()
    async def forge_take(
        model: Name, take: Name, recipe: Take, scene_id: str, version: int, source_id: str,
        dry_run: bool = True, confirm: bool = False,
    ) -> t.CallToolResult:
        """Create a new editable Motion take beside a Forge source. Inspect first. Dry run reports what would be hidden. Apply needs confirm=true and dry_run=false. Keeps source mesh and prior takes hidden; one undo restores visibility. Never saves. Auto rig uses one joint per part. Custom bones are sorted parent-first; bind any unmatched part. Rotate XYZ in degrees, translate by offsets, scale positive, IK target absolute model space. One curve per track."""
        args = locals().copy()
        args["recipe"] = recipe.model_dump(mode="json", exclude_none=True)
        return await call("forge_take", args)

    @server.tool()
    async def forge_edit(
        model: Name,
        operations: Annotated[list[Shape], Field(min_length=1, max_length=128)],
        scene_id: str,
        version: int,
        create: bool = False,
        dry_run: bool = True,
        confirm: bool = False,
        source_id: str = "",
        preview: Annotated[
            Literal["model", "part", "camera"] | None,
            Field(
                description="Dry-run PNG at 960×640. Fit model or isolate select_part, or keep the active model's exact camera. Does not change the live viewport."
            ),
        ] = None,
        select_part: Annotated[
            str,
            Field(
                description="After edit select a part by name, @keep for the currently selected part, or omit for last written. A missing target rejects the batch."
            ),
        ] = "",
    ) -> t.CallToolResult:
        """Atomically model in the active Node3D scene, one undo step. Shape is a union of fields: call forge_capabilities(operation) for the subset allowed per op. Specify create=true for a new direct child. Start dry; apply with dry_run=false AND confirm=true. Use current scene_id/version from forge_inspect; pass source_id for mesh identity. Operations: box/cylinder/loft/profile/lathe/tube/rails, bridge, shade, round, material, modifiers, transform (optionally one face/edge/vertex), extrude/inset (cap keeps face ID), bevel (reinspect indices), finish, duplicate, delete. Example: [{"op":"box","part":"Core","size":[2,1,1],"chamfer":0.2},{"op":"extrude","part":"Core","face":1,"distance":0.2,"inset":0.3}]. Never saves the scene."""
        args = locals().copy()
        args["operations"] = [op.model_dump(mode="json", by_alias=True, exclude_none=True) for op in operations]
        return await rendered(await call("forge_edit", args))

    @server.tool()
    async def forge_view(
        model: Name,
        scene_id: str,
        version: int,
        view: Literal["Studio", "Side", "Other side", "Front", "Rear", "Top", "Keep"] = "Keep",
        part: str = "",
        face: Index | None = None,
        edge: Edge | None = None,
        vertex: Index | None = None,
        frame_part: bool = False,
        frame_size: Annotated[float, Field(ge=0.01, le=40000)] | None = None,
        target: XYZ | None = None,
        guides: bool = True,
        source_id: str = "",
        eye: XYZ | None = None,
        fov: Annotated[float, Field(ge=10, le=100)] | None = None,
        azimuth: Annotated[float, Field(ge=-360, le=360)] | None = None,
        elevation: Annotated[float, Field(ge=-90, le=90)] | None = None,
        zoom: Annotated[float, Field(ge=0.1, le=20)] = 1.0,
    ) -> t.CallToolResult:
        """Select, frame and orbit the native studio camera; needs edit access. Use the complete guard from a Forge response. With Keep or Studio: eye + target for exact perspective; OR azimuth + elevation in degrees (0 faces from +Z, -90 from -X), optionally part + frame_part=true and zoom (>1 closer). Vertical fov defaults to 34°. To set exact vertical units at target use frame_size + target instead of zoom/part framing, also in Studio. Wait a rendered frame before a viewport capture."""
        return await call("forge_view", locals())

    @server.tool()
    async def forge_capture(
        width: Annotated[int, Field(ge=160, le=1920)] = 960,
        height: Annotated[int, Field(ge=160, le=1080)] | None = None,
    ) -> t.CallToolResult:
        """PNG + camera + guard. Width alone caps the visible Forge viewport (no upscale). Supply BOTH width and height for an exact independent render at that aspect, holding vertical framing; horizontal crop may differ. Use capture(view='editor') for overlays and UI."""
        response = await call("forge_capture", {"width": width, "height": height})
        return await rendered(response)

    @server.tool()
    async def forge_export(
        model: Name, path: str, scene_id: str, version: int, confirm: bool = False, source_id: str = ""
    ) -> t.CallToolResult:
        """Export a new res://*.glb from this model in local space, with in-memory GLB reimport verification. Requires edit and confirm=true. Never overwrites or saves the scene; use scene(save) to retain editable topology."""
        return await call("forge_export", locals())

    @server.tool()
    async def forge_render(
        settings: RenderLook | None = None, scene_id: str = "", version: int | None = None
    ) -> t.CallToolResult:
        """Read active native renderer, device, lights and effects with no arguments. Set isolated preview settings with edit access plus scene_id and version. The preview never changes the project or claims live hardware RT. Use forge_capture after a render frame."""
        args = locals().copy()
        args["settings"] = settings.model_dump(mode="json", exclude_none=True) if settings is not None else None
        return await call("forge_render", args)

    @server.tool()
    async def forge_shot(
        model: Name,
        path: str,
        scene_id: str,
        version: int,
        confirm: bool = False,
        source_id: str = "",
        trace: bool = False,
    ) -> t.CallToolResult:
        """Save a NEW scene with this exact native mesh, current camera and lit Render preset. Requires edit and confirm=true. trace=true opts this shot into the FreeCager runtime GPU Auto node, which is not active in the editor and falls back on unsupported devices. Nothing is changed or opened in the active scene."""
        return await call("forge_shot", locals())
