@tool
extends RefCounted
## Human-readable examples and constraints for the same operation tables
## the actual kernel dispatches. Do not copy the allowed fields here.
const REQUIRED = {
	"bridge":["first","second"],
	"cylinder": ["length", "radius"],
	"loft": ["rings"],
	"profile": ["outline", "depth"],
	"lathe": ["radial"],
	"tube": ["path"],
	"round": ["face", "width"],
	"extrude": ["face", "distance"],
	"inset": ["face", "inset"],
	"bevel": ["width"],
	"duplicate": ["as"],
	"finish": ["finish"],
	"modifiers": ["stack"],
	"material": ["params"]
}
const RULES = {
	"bridge":"New part between two distinct opposed supporting caps (0–30° tilt, unequal rim counts allowed) separated by both planes. first/second = {part,face}. 1–8 segments, waist multiplier .1–3. Optional rise and drift: ±1 chord length at midpoint (need 3+ spans). Rise follows projected model up, or forward near vertical. Drift points to chord × rise. Default keeps parents. weld=true consumes both unmodified sources, retaining face finishes; undo restores them.",
	"box":
	"Positive XYZ size. chamfer 0..0.98 clips YZ corners. Default unit cube; faces 0/1 are -/+X.",
	"cylinder": "Positive length and radius on X. sides 3..64; default 24.",
	"loft":
	"2..64 [x,y,z,halfHeight,halfDepth] in increasing X; positive extents. Use sides 3..64 OR chamfer 0..0.98.",
	"profile": "3..64 simple counter-clockwise XY pairs. Positive Z depth; optional XY sweep.",
	"lathe":
	"2..64 [x,positiveRadius] pairs, last X > first. No self-crossing. sides 3..64; one optional band per span.",
	"rails":
	"Create: sections required, 2..64 increasing X, matching 3..32 convex CCW local YZ corners. Optional finish per strip. steps 1..8 per span (1 linear; 3+ sections for curvature); linear_spans are unique 0-based intervals kept straight. replace=true accepts sections or curve settings only, preserving unspecified controls, strips and transforms.",
	"tube":
	"2..32 [x,y,z,radius] path points with positive radius. sides 4..32; steps 1..8 per span. replace=true rebuilds attached controls.",
	"round":
	"Convex cap. Extend it outward with positive inset width and height (distance defaults to width). segments 1..8.",
	"shade":
	"Normal smoothing angle 0..89 degrees, optional weighting and split_material boundaries. UV scale 0.01..100. Does not change silhouettes.",
	"extrude":
	"Positive distance along the face normal. Optional inset fraction 0..0.98. Cap retains its face ID.",
	"inset": "Fraction toward face center in (0,0.98]. Cap retains its face ID.",
	"bevel":
	"Exactly one of edge or edges (1..32 connected, unbranched pairs, open chain or loop). Exposed convex edges; unsupported recessed/flat edges fail. Inward circular profile, segments 1..8 (default 1). Width is positive bisector chord offset, not radius. clamp=true explicitly allows reduced width; see bevels[].width. IDs refer to the original shell for this operation. Reinspect after edits.",
	"transform":
	"At least one of delta, rotate, scale (positive). At most one of face, edge or vertex. Default pivot is selection center.",
	"duplicate": "New part name in as. Optional mirror x/y/z about the origin or supplied pivot.",
	"finish": "Apply built-in or custom finish to the entire part or one face.",
	"delete": "Remove a part, but never the final part.",
	"modifiers":
	"Replace ordered stack (0..6); Mirror: axis + optional pivot; Array: count 2..12 + offset; Polar: count 2..32 + axis + origin. Optional enabled.",
	"material":
	"part is the custom material ID, not a geometry ID. Parameters replace its definition; built-in names are reserved."
}
# Each example is a complete, independently executable dry-run batch on an
# empty model. Examples for component edits include their source topology.
const BASE_BOX = {"op": "box", "part": "Panel"}
const EXAMPLES = {
	"bridge":[BASE_BOX,{"op":"box","part":"End","at":[2,0,0]},
		{"op":"bridge","part":"Neck","first":{"part":"Panel","face":1},"second":{"part":"End","face":0},"waist":0.75}],
	"box": [{"op": "box", "part": "Panel", "size": [2, 1, 1], "chamfer": 0.18}],
	"cylinder": [{"op": "cylinder", "part": "Wheel", "length": 0.3, "radius": 0.6, "sides": 32}],
	"loft": [{"op": "loft", "part": "Body", "rings": [[-1, 0, 0, 0.3, 0.3], [1, 0, 0, 0.5, 0.5]]}],
	"profile":
	[{"op": "profile", "part": "Tab", "outline": [[-1, 0], [1, 0], [0, 1]], "depth": 0.1}],
	"lathe": [{"op": "lathe", "part": "Rim", "radial": [[0, 0.6], [0.2, 0.7], [0.3, 0.6]]}],
	"rails":
	[
		{
			"op": "rails",
			"part": "Housing",
			"steps": 4,
			"sections":
			[
				{"x": -1, "yz": [[-0.4, -0.4], [0.4, -0.4], [0.4, 0.4], [-0.4, 0.4]]},
				{"x": 0, "yz": [[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [-0.5, 0.5]]},
				{"x": 1, "yz": [[-0.3, -0.3], [0.3, -0.3], [0.3, 0.3], [-0.3, 0.3]]}
			]
		}
	],
	"tube":
	[
		{
			"op": "tube",
			"part": "Cable",
			"path": [[-1, 0, 0, 0.1], [0, 0.3, 0, 0.11], [1, 0, 0, 0.1]],
			"steps": 4
		}
	],
	"round": [BASE_BOX, {"op": "round", "part": "Panel", "face": 1, "width": 0.05, "segments": 4}],
	"shade": [BASE_BOX, {"op": "shade", "part": "Panel", "angle": 52, "weighted": true}],
	"extrude":
	[BASE_BOX, {"op": "extrude", "part": "Panel", "face": 4, "distance": 0.2, "inset": 0.15}],
	"inset": [BASE_BOX, {"op": "inset", "part": "Panel", "face": 4, "inset": 0.3}],
	"bevel":
	[
		BASE_BOX,
		{"op": "bevel", "part": "Panel", "edges": [[0, 1], [1, 2]], "segments": 3, "width": 0.05}
	],
	"transform": [BASE_BOX, {"op": "transform", "part": "Panel", "delta": [0, 0.2, 0]}],
	"duplicate":
	[BASE_BOX, {"op": "duplicate", "part": "Panel", "as": "Second", "delta": [1.2, 0, 0]}],
	"finish": [BASE_BOX, {"op": "finish", "part": "Panel", "face": 4, "finish": "teal"}],
	"delete":
	[BASE_BOX, {"op": "box", "part": "Spare", "at": [2, 0, 0]}, {"op": "delete", "part": "Spare"}],
	"modifiers":
	[
		BASE_BOX,
		{
			"op": "modifiers",
			"part": "Panel",
			"stack": [{"kind": "Array", "count": 3, "offset": [1.3, 0, 0]}]
		}
	],
	"material":
	[
		{"op": "material", "part": "Mint", "params": {"color": "4a9b91", "roughness": 0.32}},
		{"op": "box", "part": "Panel", "finish": "Mint"}
	]
}


static func contract(kind, allowed):
	var result = {
		"required": ["op", "part"] + REQUIRED.get(kind, []),
		"allowed": ["op", "part"] + allowed,
		"rules": RULES[kind],
		"example_operations": EXAMPLES[kind].duplicate(true)
	}
	if kind == "bevel":
		result["exactly_one"] = ["edge", "edges"]
	if kind == "rails":
		result["required_on_create"] = ["sections"]
		result["at_least_one_on_replace"] = ["sections", "steps", "linear_spans"]
	return result
