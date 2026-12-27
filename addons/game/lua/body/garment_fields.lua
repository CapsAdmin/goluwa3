-- what the numbers of garments are called and mean, for the editor. The data is in meters, shown are centimeters.
-- A field is {key, label, help} and
-- unit: "cm" if not given, "plain" for a number without one, or "bool", "text", "material", "limb", "around", "part", "weave", "stitched", "body", "wearer", "head", "slot"
-- parts: a list of numbers as one row for each with these labels, names: as one row with several boxes
-- columns: a list of such lists, as a table. min: the smallest it can be, in what is shown
local fields = {}

local function field(key, label, help, info)
	-- several fields can share one
	info = table.shallow_copy(info or {})
	info.key, info.label, info.help = key, label, help
	return info
end

local SPOT = {names = {"forward", "up", "side"}}
local BLEND = field(
	"blend",
	"Softness",
	"how softly it melts into the steps before it, 0 is a hard edge",
	{min = 0}
)
local LIMB = field("limb", "Limb", "which part of an arm or a leg it is on", {unit = "limb"})
local AT = field("at", "How far down", "from the start of the limb")
local BAND = field(
	"band",
	"Band",
	"how wide the band at this edge is, like a cuff that is folded up. 0 is none"
)
local BAND_LIFT = field("lift", "Band stands out", "how far the band is over the rest")
local ROLL = field("roll", "Round edge", "how round the end is, 0 is cut off flat")
local AMOUNT = field("amount", "Strength", "how far the cloth moves")
local PRESSED = field(
	"amount",
	"Strength",
	"how much longer the cloth is than what it covers, 0.1 is a tenth. More makes deeper folds",
	{unit = "plain", min = 0, max = 1}
)
local CELL = field(
	"cell",
	"Mesh size",
	"how large the triangles are. Smaller is finer and slower",
	{min = 0.1}
)
local SMOOTHING = field(
	"smoothing",
	"Soft bending",
	"how far the pull of a bone is spread over the cloth",
	{unit = "plain", integer = true, min = 0, max = 20}
)
local PIECE_MATERIAL = field(
	"material",
	"Material",
	"its own, or that of the garment",
	{unit = "material", optional = true}
)
local HEIGHT_SIDE = {names = {"height", "side"}}
-- threads that go with an edge or a seam
local SEWN = {
	field(
		"rows",
		"Rows",
		"of thread, they go with what they are along. 0 is none",
		{unit = "plain", integer = true, min = 0, max = 4}
	),
	field("inset", "From the edge", "how far away the first row is", {min = 0}),
	field("apart", "Between rows", "", {min = 0.05}),
	field("length", "Stitch", "how long one is", {min = 0.1}),
	field("gap", "Gap", "between two stitches", {min = 0}),
	field("thickness", "Thread", "how thick it is", {min = 0.02}),
	field("material", "Material", "of the thread", {unit = "material"}),
}
local CURVE = {
	columns = {{"Forward"}, {"Height"}, {"Side"}},
}
local CURVE_UP = {columns = {{"Height"}, {"Side"}}}

local function curve(key, label, help, info)
	return field(key, label, help, {columns = info.columns})
end

-- everything can have one
fields.Note = field("note", "Note", "for whoever edits this, it does nothing", {unit = "text"})
fields.Name = field("name", "Name", "what it is called in the list", {unit = "text"})
-- by what is selected: name, icon, help and fields
-- who wears an outfit
fields.Outfit = {
	field(
		"body",
		"Made for",
		"the body that the clothes are cut on. They are moved along with whoever wears them",
		{unit = "body"}
	),
}
fields.Build = {
	{
		key = "build",
		name = "Worn by",
		open = true,
		fields = {
			field(
				"body",
				"Body",
				"the one that the clothes are made for, or the other one",
				{unit = "wearer"}
			),
			field(
				"muscle",
				"Muscle",
				"",
				{unit = "plain", min = 0, max = 1, default = 0.65}
			),
			field("weight", "Weight", "", {unit = "plain", min = 0, max = 1, default = 0.5}),
		},
	},
}
fields.Skin = {
	name = "Skin",
	icon = "user",
	help = "The body under the clothes. What is covered is left out.",
	fields = {
		field("material", "Material", "", {unit = "material"}),
		field(
			"head",
			"Head",
			"whose head the neck is made to fit. One of a character is not shown here",
			{unit = "head"}
		),
	},
}
fields.Garment = {
	fields = {
		field(
			"slot",
			"Worn as",
			"one of each can be worn at a time, from under to neck",
			{unit = "slot", default = "top"}
		),
		field("material", "Material", "", {unit = "material"}),
		field(
			"tile",
			"Pattern size",
			"how large the picture of the cloth is on the body",
			{min = 0.5}
		),
		field(
			"stiff",
			"Keeps its shape",
			"on a thicker or thinner body, as shoes do",
			{unit = "bool"}
		),
	},
	groups = {
		{
			key = "weave",
			name = "Direction of the weave",
			fields = {
				field(
					"kind",
					"Cut as",
					"panels run along each part of the body, ribs go straight up and around the neck",
					{unit = "weave"}
				),
				field("width", "Width of the trunk", "", {min = 1, default = 0.17}),
				field("depth", "Depth of the trunk", "", {min = 1, default = 0.12}),
				field(
					"square",
					"Squareness",
					"2 is round",
					{unit = "plain", min = 1, max = 8, default = 2.2}
				),
				field("neck", "Neck", "", {min = 1, default = 0.068}),
				field("arm", "Sleeve", "", {min = 1, default = 0.05}),
				field("leg", "Trouser leg", "", {min = 1, default = 0.08}),
			},
		},
		{
			key = "follow",
			name = "Moving with the body",
			fields = {
				field(
					"padding",
					"Stiff shoulders",
					"how much further out the shoulders go with the chest instead of the arms",
					{min = 0, default = 0}
				),
				field(
					"hang",
					"Hangs below the hips",
					"instead of being stretched over the legs",
					{unit = "bool"}
				),
				field(
					"span",
					"Spans hollows",
					"how much it is stretched over the hollows of the trunk instead of going into them, as thick cloth is",
					{unit = "plain", min = 0, max = 1, default = 0}
				),
				field(
					"neck",
					"",
					"a collar: between these heights it goes over from the chest to the neck",
					{parts = {"Follows the neck from", "Follows the neck to"}}
				),
			},
		},
	},
}
fields.Pieces = {
	shell = {
		name = "Cloth",
		icon = "component",
		help = "A layer around the body. The steps under it are done from top to bottom.",
		fields = {
			PIECE_MATERIAL,
			CELL,
			SMOOTHING,
			field(
				"hold",
				"Holds in from the edge",
				"how far behind its edges it presses in what is under it",
				{min = 0}
			),
			field(
				"wall",
				"Open, this thick",
				"for what one can look into, as a shoe. 0 is closed",
				{min = 0}
			),
			field(
				"grip",
				"Collar presses to",
				"how close it presses what is under it to the neck, 0 for not at all",
				{min = 0}
			),
		},
		groups = {
			{
				key = "armhole",
				name = "Where the sleeve is sewn on",
				fields = {
					field("low", "At the armpit", "height and side", HEIGHT_SIDE),
					field("high", "At the shoulder", "height and side", HEIGHT_SIDE),
					field("crown", "Top of the sleeve", "height"),
					field(
						"round",
						"Round at the top",
						"how softly the sleeve turns down from the shoulder",
						{min = 0.4}
					),
					field(
						"blend",
						"",
						"",
						{parts = {"Softness at the armpit", "Softness at the shoulder"}, min = 0}
					),
					field("seam", "Drawn seam", "", {unit = "bool"}),
					field(
						"still",
						"Stays with the chest",
						"how little the front and back move along with an arm, 0 is like skin",
						{unit = "plain", min = 0, max = 1}
					),
					field(
						"tuck",
						"Sides go in with the arm",
						"how much the sides go in below the armpit when an arm is lowered, and out when it is raised",
						{unit = "plain", min = 0, max = 1}
					),
				},
			},
			{
				key = "seams",
				name = "Seams of jeans",
				needs = "seams",
				open = true,
				fields = {
					field(
						"yoke",
						"",
						"the seam across the back",
						{parts = {"Yoke in the middle", "Yoke at the side"}}
					),
					field(
						"pocket",
						"",
						"the round edge of the pockets in front",
						{parts = {"Pocket height", "Pocket side", "Pocket depth", "Pocket width"}}
					),
				},
			},
			{
				key = "stitches",
				name = "Stitches of the yoke and pockets",
				needs = "seams",
				open = true,
				fields = SEWN,
			},
			{
				key = "crotch",
				name = "Between the legs",
				list = "leg",
				fields = {
					field(
						"drop",
						"Legs part below",
						"how far under the crotch of the body the two legs are still one piece. The smaller it is, the further up they part"
					),
					field(
						"gap",
						"Space between them",
						"below that. With 0 the legs melt together wherever they are close",
						{min = 0}
					),
					field("blend", "Roundness", "how round the cloth is along that", {min = 0.1}),
				},
			},
			{
				key = "armpit",
				name = "Under the arms",
				list = "arm",
				fields = {
					field(
						"drop",
						"Sleeves part below",
						"how far under the armpit of the body the sleeves and the trunk are still one piece. The smaller it is, the less cloth is pulled up with an arm"
					),
					field(
						"gap",
						"Space between them",
						"below that. With 0 the sleeves melt into the trunk wherever they are close",
						{min = 0}
					),
					field(
						"blend",
						"Softness",
						"how softly the sleeves go over into the trunk there. A loose garment can have more, on a tight one it fills the room under the arm",
						{min = 0.1}
					),
				},
			},
		},
	},
	lapels = {
		name = "Collar and lapels",
		icon = "component",
		help = "Folded over the opening of the cloth: each line goes along a fold or an outer edge.",
		fields = {
			PIECE_MATERIAL,
			SMOOTHING,
			field("lift", "Edges stand off", "how far the free edges are from the cloth", {min = 0}),
			field("roll", "Height of the fold", "how much higher it is than the rest", {min = 0}),
			field("thickness", "Thickness", "", {min = 0.1}),
			field(
				"notch",
				"",
				"where the collar and the lapel are cut apart",
				{
					parts = {"Notch, how far out", "Notch, how deep"},
					units = {"plain", "cm"},
					min = 0,
				}
			),
			curve("collar_fold", "Fold of the collar", "from the nape to the front", CURVE),
			curve("collar_edge", "Edge of the collar", "from the nape to the front", CURVE),
			curve("lapel_fold", "Fold of the lapel", "from the button up", CURVE_UP),
			curve("lapel_edge", "Edge of the lapel", "from the button up", CURVE_UP),
		},
	},
	patch = {
		name = "Pocket",
		icon = "component",
		help = "A flat piece of cloth on the front or the back, and the stitches around it.",
		new = {at = {1.1, 0.1}, size = {0.03, 0.09}, mirror = true},
		fields = {
			PIECE_MATERIAL,
			field("at", "Middle", "height and side", HEIGHT_SIDE),
			field("size", "Size", "height and width", {names = {"height", "width"}, min = 0.2}),
			field("tilt", "Slope", "how much it rises to the side", {unit = "plain"}),
			field("thickness", "Thickness", "", {min = 0.05}),
			field("mirror", "On both sides", "", {unit = "bool"}),
			field("behind", "On the back", "", {unit = "bool"}),
			field("point", "Pointed", "how much further down it goes in the middle", {min = 0}),
			CELL,
			SMOOTHING,
		},
		groups = {
			{
				key = "stitches",
				name = "Stitches",
				open = true,
				fields = SEWN,
			},
		},
	},
	buttons = {
		name = "Buttons",
		icon = "component",
		help = "Round buttons on the front.",
		new = {material = "button_horn", places = {{1.2, -0.004}, {1.1, -0.004}}},
		fields = {
			PIECE_MATERIAL,
			field("radius", "Radius", "", {min = 0.2}),
			field("lift", "Height", "off the cloth, for one on a waistband", {min = 0}),
			field("places", "Buttons", "", {columns = {{"Height"}, {"Side"}}, least = 1}),
			CELL,
		},
	},
	band = {
		name = "Waistband",
		icon = "minus",
		help = "A strip of cloth around the trunk. Its left end lies over the right one in front.",
		new = {y = 1.006},
		fields = {
			PIECE_MATERIAL,
			field("y", "Height", "of its middle"),
			field("height", "Width", "", {min = 0.5}),
			field("lap", "Overlap", "how far the end goes past the middle", {min = 0}),
			field("thickness", "Thickness", "", {min = 0.05}),
			SMOOTHING,
		},
	},
	loops = {
		name = "Belt loops",
		icon = "component",
		help = "Straps on a waistband that a belt goes through, the same on both sides.",
		new = {y = 1.004, places = {{26}, {90}, {135}, {180}}},
		fields = {
			PIECE_MATERIAL,
			field("y", "Height", "of their middle"),
			field("height", "Length", "", {min = 1.5}),
			field("width", "Width", "", {min = 0.2}),
			field("thickness", "Thickness", "", {min = 0.05}),
			field("lift", "Stands off", "how much room there is for the band under it", {min = 0}),
			field(
				"places",
				"Loops",
				"in degrees around the trunk, 0 is in front and 180 behind",
				{
					columns = {{"Around", unit = "plain", min = 0, max = 180}},
					least = 1,
				}
			),
			SMOOTHING,
		},
	},
	fly = {
		name = "Fly",
		icon = "component",
		help = "The fold in front of trousers, sewn on along a curve.",
		new = {top = 0.99, bottom = 0.885},
		fields = {
			PIECE_MATERIAL,
			field("top", "Starts at height", ""),
			field("bottom", "Ends at height", ""),
			field("width", "Width", "from the middle to the curve", {min = 0.8}),
			field("lap", "Overlap", "how far the fold goes past the middle", {min = 0}),
			field("thickness", "Thickness", "of the fold", {min = 0.05}),
			SMOOTHING,
		},
	},
	stitches = {
		name = "Stitches",
		icon = "minus",
		help = "A line of thread on the cloth, the same on both sides. A pocket and the seams of jeans have their own, which go with them.",
		new = {material = "thread_ochre", points = {{0.94, 0.02}, {0.95, 0.12}}},
		fields = {
			PIECE_MATERIAL,
			field("on", "Where", "on the front, back, outside or inside", {unit = "stitched"}),
			field("points", "Line", "", {columns = {{"Height"}, {"Side"}}, least = 2}),
			field("rows", "Rows", "", {unit = "plain", integer = true, min = 1, max = 4}),
			field("apart", "Between rows", "", {min = 0.05}),
			field("length", "Stitch", "how long one is", {min = 0.1}),
			field("gap", "Gap", "between two stitches", {min = 0}),
			field("thickness", "Thread", "how thick it is", {min = 0.02}),
			field("mirror", "On both sides", "", {unit = "bool"}),
			field("lift", "Height", "off the cloth, for those on a pocket", {min = 0}),
			SMOOTHING,
		},
	},
	soles = {
		name = "Sole and heel",
		icon = "layers",
		help = "Under a shoe that is made on a last, along the outline of it.",
		fields = {
			PIECE_MATERIAL,
			field(
				"height",
				"",
				"how far up it goes",
				{parts = {"Height at the ball", "Height at the heel"}, min = 0.3}
			),
			field("thickness", "Thickness", "between the ball and the heel", {min = 0.2}),
			field("welt", "Stands out", "how far it is wider than the shoe", {min = 0}),
			field("heel", "Heel ends at", "how far forward"),
			SMOOTHING,
		},
	},
	laces = {
		name = "Laces",
		icon = "minus",
		help = "Across the top of a shoe that is made on a last, with a bow.",
		fields = {
			PIECE_MATERIAL,
			field("from", "First holes", "how far forward"),
			field("to", "Last holes", "how far forward"),
			field("rows", "Rows", "", {unit = "plain", integer = true, min = 1, max = 8}),
			field("apart", "Holes from the middle", "", {min = 0.2}),
			field("thickness", "Thickness", "", {min = 0.05}),
			field("bow", "Bow", "how long its loops are, 0 for none", {min = 0}),
			SMOOTHING,
		},
	},
	buttonholes = {
		name = "Buttonholes",
		icon = "minus",
		help = "Slits with thread around them, on the front.",
		new = {material = "thread_brown", places = {{1.135, -0.012}}},
		fields = {
			PIECE_MATERIAL,
			field("width", "Length", "", {min = 0.5}),
			field("thickness", "Thread", "how thick it is", {min = 0.03}),
			field("places", "Buttonholes", "", {columns = {{"Height"}, {"Side"}}, least = 1}),
			SMOOTHING,
		},
	},
	shirt_collar = {
		name = "Collar of a shirt",
		icon = "layers",
		help = "What is folded down over the band around the neck, which is the collar of the cloth itself.",
		fields = {
			PIECE_MATERIAL,
			curve("fold", "Fold", "from the nape to the front", CURVE),
			curve("edge", "Edge", "from the nape to the points in front", CURVE),
			field("thickness", "Thickness", "", {min = 0.05}),
			field(
				"lift",
				"Stands off",
				"in front, where there can be a tie under it",
				{min = 0}
			),
			SMOOTHING,
		},
	},
	skirt = {
		name = "Skirt",
		icon = "layers",
		help = "The lower part of a long coat, sewn to the lower edge of the cloth. It moves with who wears it. It does not here, only on a character.",
		fields = {
			PIECE_MATERIAL,
			field("y", "Sewn on at height", "the lower edge of the cloth"),
			field("length", "Length", "down from there", {min = 5}),
			field(
				"flare",
				"Gets wider",
				"how much further out it is for each meter down",
				{unit = "plain", min = 0, max = 1}
			),
			field(
				"hold",
				"Held by the waist",
				"how far down it still goes along with that, less and less",
				{min = 0}
			),
			field(
				"air",
				"Feels the air",
				"less is heavier",
				{unit = "plain", min = 0, max = 2}
			),
			field("cell", "Mesh size", "smaller is finer, and more to simulate", {min = 1}),
			SMOOTHING,
		},
	},
	tie = {
		name = "Tie",
		icon = "layers",
		help = "Goes around the neck, under the collar of a shirt. What hangs down moves with who wears it. It does not here, only on a character.",
		fields = {
			PIECE_MATERIAL,
			field("y", "Height of the knot", ""),
			field(
				"knot",
				"",
				"the size of the knot",
				{
					parts = {
						"Knot, width at the top",
						"Knot, width at the bottom",
						"Knot, height",
						"Knot, depth",
					},
					min = 0.5,
				}
			),
			curve(
				"path",
				"Around the neck",
				"from the nape to the front, it ends in the knot",
				CURVE
			),
			field("width", "Width around the neck", "", {min = 0.5}),
			field("length", "Length", "of what hangs down", {min = 5}),
			field("blade", "Width", "of what hangs down, where it is the widest", {min = 1}),
			field(
				"air",
				"Feels the air",
				"less is heavier",
				{unit = "plain", min = 0, max = 2}
			),
			field("cell", "Mesh size", "smaller is finer, and more to simulate", {min = 1}),
			SMOOTHING,
		},
	},
	scarf = {
		name = "Scarf",
		icon = "layers",
		help = "Goes around the neck, over all that is worn under it. Its ends hang down and move with who wears it. They do not here, only on a character.",
		fields = {
			PIECE_MATERIAL,
			field(
				"turns",
				"Turns",
				"how many times it goes around",
				{unit = "plain", integer = true, min = 1, max = 4}
			),
			field("thickness", "Thickness", "of the cloth around the neck", {min = 1}),
			field("room", "Off the neck", "how far away it is"),
			field("slack", "Loose in front", "how much further away it is there", {min = 0}),
			field(
				"folds",
				"Folds",
				"how deep they are, as a share of the thickness",
				{unit = "plain", min = 0, max = 0.5}
			),
			field(
				"tails",
				"Ends",
				"in degrees around the neck, 0 is in front and 180 behind",
				{
					columns = {
						{"Around", unit = "plain", min = -180, max = 180},
						{"Length", min = 10},
						{"Width", min = 3},
					},
				}
			),
			field(
				"cell",
				"Mesh size",
				"of the ends. Smaller is finer, and more to simulate",
				{min = 1}
			),
			SMOOTHING,
		},
	},
}
-- the lists of steps of a cloth
fields.Lists = {
	{
		key = "trunk",
		name = "Trunk",
		help = "The shape around the chest, the belly and the hips.",
		new = "over",
	},
	{
		key = "arm",
		name = "Sleeves",
		help = "The shape around the arms, the same on both sides.",
		new = "over",
	},
	{
		key = "leg",
		name = "Legs",
		help = "The shape around the legs, the same on both sides.",
		new = "over",
	},
	{
		key = "foot",
		name = "Feet",
		help = "The shape of a shoe, the same on both sides.",
		new = "ball",
	},
	{
		key = "steps",
		name = "Edges and details",
		help = "What is done to the whole cloth once its parts are one: where it ends, folds and slits.",
		new = "hem",
	},
	{
		key = "outline",
		name = "Outline of the sole",
		help = "The shape of the sole seen from above.",
		new = "rod",
	},
}
fields.Rod = {
	name = "Rod",
	icon = "scale",
	help = "A part of the sole seen from above.",
	fields = {
		field("from", "From", "forward and side", {names = {"forward", "side"}}),
		field("to", "To", "forward and side", {names = {"forward", "side"}}),
		field(
			"radius",
			"Radius",
			"at the start and the end",
			{names = {"start", "end"}, min = 0.1}
		),
		{key = "blend", label = BLEND.label, help = BLEND.help, min = 0, default = 0},
	},
	new = {from = {0, 0.11}, to = {0.05, 0.11}, radius = {0.03, 0.03}, blend = 0.02},
	lists = {outline = true},
}
local BODY = {trunk = true, arm = true, leg = true}
local ANY = {trunk = true, arm = true, leg = true, foot = true, steps = true}
local SOLID = {trunk = true, arm = true, leg = true, foot = true}
local WHOLE = {steps = true}
-- lists: which ones it can be in, new: what one starts with, by list if there is one of that name
fields.Steps = {
	over = {
		name = "Follow the body",
		icon = "user",
		help = "Lies on whatever is worn under it.",
		lists = BODY,
		new = {trunk = {part = "trunk"}, arm = {part = "arm"}, leg = {part = "leg"}},
		fields = {
			field("part", "Follows", "", {unit = "part"}),
			field("gap", "Distance", "how far the outside of the cloth is from what is under it"),
			BLEND,
			field("above", "Only above height", ""),
			field("neck", "Blend in the neck", "0 leaves the neck out", {min = 0}),
			field(
				"fade",
				"",
				"sinks into the body between two heights, to be hidden by something else",
				{parts = {"Sinks from height", "Sinks to height", "Sinks by"}}
			),
		},
	},
	profile = {
		name = "Shaped tube",
		icon = "layers",
		help = "A tube around the trunk, given by its outline at several heights.",
		lists = {trunk = true},
		new = {
			stations = {
				{0.9, 0, 0.18, 0.13, 0.13, 2.3},
				{1.15, -0.01, 0.17, 0.13, 0.13, 2.3},
				{1.4, -0.024, 0.17, 0.12, 0.12, 2.2},
			},
			blend = 0.03,
		},
		fields = {
			BLEND,
			field(
				"stations",
				"Outline at each height",
				"middle: how far forward its middle is. side, front, back: how far it goes from there. square: 2 is round, more has corners",
				{
					columns = {
						{"Height"},
						{"Middle"},
						{"Side", min = 0.5},
						{"Front", min = 0.5},
						{"Back", min = 0.5},
						{"Square", unit = "plain", min = 1, max = 10},
					},
					sorted = true,
					least = 2,
				}
			),
		},
	},
	limb = {
		name = "Shaped sleeve",
		icon = "layers",
		help = "A tube around a limb, given by its size at several places down it.",
		lists = {arm = true, leg = true},
		new = {
			arm = {
				limb = "upper_arm",
				stations = {{0, 0, 0, 0.06, 0.06}, {0.25, 0, 0, 0.055, 0.055}},
				blend = 0.03,
			},
			leg = {
				limb = "thigh",
				stations = {{0, 0, 0, 0.09, 0.09}, {0.4, 0, 0, 0.075, 0.075}},
				blend = 0.03,
			},
		},
		fields = {
			LIMB,
			BLEND,
			field(
				"stations",
				"Size down the limb",
				"forward, outward: how far its middle is moved. depth: from there to the front, width: to the side",
				{
					columns = {{"Down"}, {"Forward"}, {"Outward"}, {"Depth", min = 0.5}, {"Width", min = 0.5}},
					sorted = true,
					least = 2,
				}
			),
		},
	},
	capsule = {
		name = "Rod",
		icon = "scale",
		help = "A rod with round ends that is added to the shape.",
		lists = SOLID,
		new = {
			trunk = {
				from = {0.08, 1.2, 0.05},
				to = {0.08, 1.3, 0.05},
				radius = {0.03, 0.03},
				blend = 0.03,
			},
			arm = {
				from = {-0.03, 1.45, 0.25},
				to = {-0.03, 1.35, 0.33},
				radius = {0.05, 0.05},
				blend = 0.03,
			},
			leg = {from = {0, 0.8, 0.1}, to = {0, 0.6, 0.1}, radius = {0.09, 0.08}, blend = 0.03},
			foot = {
				from = {0, 0.05, 0.11},
				to = {0.08, 0.04, 0.11},
				radius = {0.03, 0.03},
				blend = 0.03,
			},
		},
		fields = {
			field("from", "From", "forward, height and side", SPOT),
			field("to", "To", "forward, height and side", SPOT),
			field(
				"radius",
				"Radius",
				"at the start and the end",
				{names = {"start", "end"}, min = 0.1}
			),
			BLEND,
			field(
				"across",
				"",
				"there is one in front of and one behind this",
				{parts = {"Doubled around"}}
			),
		},
	},
	ball = {
		name = "Ball",
		icon = "sphere",
		help = "A stretched ball that is added to the shape.",
		lists = SOLID,
		new = {
			trunk = {at = {0.08, 1.2, 0.05}, size = {0.04, 0.05, 0.05}, blend = 0.03},
			arm = {at = {-0.03, 1.4, 0.29}, size = {0.06, 0.06, 0.06}, blend = 0.03},
			leg = {at = {0.02, 0.5, 0.1}, size = {0.08, 0.08, 0.08}, blend = 0.03},
			foot = {at = {0.05, 0.05, 0.11}, size = {0.05, 0.04, 0.04}, blend = 0.03},
		},
		fields = {
			field("at", "Middle", "forward, height and side", SPOT),
			field("size", "Size", "forward, up and to the side", {names = SPOT.names, min = 0.1}),
			BLEND,
		},
	},
	padding = {
		name = "Shoulder padding",
		icon = "component",
		help = "The shoulders of a jacket, sloping from the neck to the side.",
		lists = {trunk = true},
		fields = {
			field(
				"inner",
				"",
				"at the neck",
				{parts = {"Height at the neck", "Side at the neck", "Radius at the neck"}}
			),
			field(
				"outer",
				"",
				"at the end",
				{parts = {"Height at the end", "Side at the end", "Radius at the end"}}
			),
			field("middle", "Middle", "how far forward"),
			field(
				"depth",
				"",
				"how flat it is from front to back, more is flatter",
				{
					parts = {"Flatness at the neck", "Flatness at the end"},
					unit = "plain",
					min = 0.1,
				}
			),
			BLEND,
		},
	},
	folds = {
		name = "Folds",
		icon = "wave",
		help = "The cloth gathers in uneven rings around a limb.",
		lists = {arm = true, leg = true, steps = true},
		new = {
			arm = {limb = "upper_arm", at = 0.25},
			leg = {limb = "shin"},
			steps = {limb = "shin"},
		},
		fields = {
			LIMB,
			AT,
			field("reach", "Reach", "how far up and down from there", {min = 0.5}),
			AMOUNT,
		},
	},
	crease = {
		name = "Pressed crease",
		icon = "minus",
		help = "A line down the front and the back of a limb, or a seam down its sides.",
		lists = {arm = true, leg = true, steps = true},
		fields = {
			LIMB,
			field("width", "Width", "", {min = 0.1}),
			AMOUNT,
			field("sides", "At the sides", "", {unit = "bool"}),
		},
	},
	wrinkles = {
		name = "Wrinkles",
		icon = "wave",
		help = "Fine folds around a limb or the trunk, drawn by the material. The shape does not change.",
		lists = {trunk = true, arm = true, leg = true, steps = true},
		new = {
			trunk = {limb = "trunk", at = 1.08, reach = 0.12},
			arm = {limb = "upper_arm", at = 0.27},
			leg = {limb = "shin"},
			steps = {limb = "shin"},
		},
		fields = {
			field(
				"limb",
				"Around",
				"which part of an arm or a leg they are on, or the trunk",
				{unit = "around"}
			),
			field("at", "Where", "how far down the limb, or how high up the trunk"),
			field("reach", "Reach", "how far up and down from there", {min = 0.5}),
			PRESSED,
			field(
				"turn",
				"Direction",
				"in degrees. 0 goes around, 90 along, in between it winds",
				{unit = "plain", min = -90, max = 90}
			),
			field(
				"ahead",
				"More in front",
				"1 is only in front, -1 only behind",
				{unit = "plain", min = -1, max = 1}
			),
		},
	},
	drawn = {
		name = "Wrinkles to a place",
		icon = "wave",
		help = "Fine folds that run towards something that holds the cloth: a button, the crotch, an armpit. The shape does not change.",
		lists = {trunk = true, arm = true, leg = true, steps = true},
		new = {at = {0.08, 1.2, 0}},
		fields = {
			field("at", "Place", "forward, height and side", SPOT),
			field("reach", "Reach", "", {min = 0.5}),
			PRESSED,
		},
	},
	pull = {
		name = "Pull of a button",
		icon = "wave",
		help = "A button draws the cloth in, and folds run from it to the sides and down to the hips.",
		lists = {trunk = true, steps = true},
		fields = {
			field("y", "Height", ""),
			field("reach", "Reach", "how far from there", {min = 0.5}),
			AMOUNT,
			field("dent", "Drawn in by", "how far the cloth is pulled in at the button"),
		},
	},
	noise = {
		name = "Uneven cloth",
		icon = "wave",
		help = "Bends the whole surface a little.",
		lists = ANY,
		fields = {
			AMOUNT,
			field(
				"scale",
				"How often",
				"forward, up and to the side. More makes smaller bumps",
				{names = SPOT.names, unit = "plain", min = 0}
			),
			field("offset", "Variation", "another number is another pattern", {unit = "plain"}),
		},
	},
	collar = {
		name = "Rolled collar",
		icon = "component",
		help = "A tube around the neck, folded over once.",
		lists = {trunk = true},
		fields = {
			field("gap", "Distance", "from the neck to the outside of the cloth", {min = 0}),
			field("bottom", "Starts at height", ""),
			field("top", "Ends at height", "in the middle of the neck"),
			field("slope", "Slope", "how much higher it is at the nape", {unit = "plain"}),
			field("fold", "Fold", "how far down it is folded", {min = 0}),
			field("amount", "Thickness of the fold", "", {min = 0}),
			field(
				"seam",
				"Sewn on",
				"a seam where it comes out of the cloth, the ribs of a knit go straight up to it",
				{unit = "bool"}
			),
			BLEND,
		},
	},
	heel = {
		name = "Heel",
		icon = "component",
		help = "The back of a shoe.",
		lists = {foot = true},
		fields = {
			field("x", "Ends at", "how far forward"),
			field("height", "Height", "", {min = 0}),
			field("inset", "Inset", "how far inside the outline of the sole"),
			BLEND,
		},
	},
	sole = {
		name = "Sole",
		icon = "layers",
		help = "Follows the outline of the sole.",
		lists = {foot = true},
		fields = {
			field("height", "Thickness", "", {min = 0.1}),
			field("arch", "", "", {parts = {"Arch from", "Arch to", "Arch height"}}),
		},
	},
	floor = {
		name = "Flat bottom",
		icon = "minus",
		help = "Nothing of what is before it goes below this height.",
		lists = {foot = true},
		fields = {field("y", "Height", ""), BLEND},
	},
	last = {
		name = "Upper on a last",
		icon = "component",
		help = "The smooth form of a shoe, ended by the outline of the sole. What is laced or sewn on needs it.",
		lists = {foot = true},
		new = {
			stations = {
				{-0.12, 0.104, 0.05, 0.125},
				{0.01, 0.109, 0.048, 0.122},
				{0.1, 0.109, 0.058, 0.058},
				{0.19, 0.105, 0.047, 0.042},
			},
		},
		fields = {
			field(
				"stations",
				"Along the shoe",
				"",
				{
					columns = {{"Forward"}, {"Side"}, {"Half width", min = 0.5}, {"Height", min = 2.1}},
				}
			),
			field("inset", "Inset", "how far inside the outline of the sole", {min = 0}),
			field("lean", "Heel leans in", "", {unit = "plain", min = 0}),
			field("round", "Round at the ends", "", {min = 0}),
		},
	},
	panel = {
		name = "Panel of a shoe",
		icon = "layers",
		help = "Leather on top of the leather, from a line on, as a wing tip.",
		lists = {foot = true},
		new = {line = {{0, 0.09}, {100, 0.07}}, ahead = true},
		fields = {
			field(
				"line",
				"Edge",
				"how far around from the top down, in degrees, and how far forward it is there",
				{columns = {{"Around", unit = "plain", min = 0, max = 180}, {"Forward"}}}
			),
			field("ahead", "In front of it", "or else it is behind the edge", {unit = "bool"}),
			AMOUNT,
			field(
				"gap",
				"Open in the middle",
				"how far from the middle it ends, for laces",
				{min = 0}
			),
			field("holes", "Holes every", "along the edge, 0 for none", {min = 0}),
			field("width", "Width of a strap", "0 goes on to the end of the shoe", {min = 0}),
			field("slot", "Slot in the strap", "how long the hole across its middle is", {min = 0}),
		},
	},
	opening = {
		name = "Opening of a shoe",
		icon = "chevron_up",
		help = "The edge around the ankle.",
		lists = {steps = true},
		new = {stations = {{-0.12, 0.09}, {-0.02, 0.071}, {0.022, 0.116}, {0.05, 0.15}}},
		fields = {
			field("stations", "Edge", "", {columns = {{"Forward"}, {"Height"}}}),
		},
	},
	toe_cap = {
		name = "Toe cap",
		icon = "minus",
		help = "A line across the toes.",
		lists = {foot = true},
		fields = {
			field("at", "Middle", "forward and side", {names = {"forward", "side"}}),
			field("curve", "Curve", "", {unit = "plain"}),
			field("width", "Width", "", {min = 0.05}),
			AMOUNT,
		},
	},
	hem = {
		name = "Lower edge",
		icon = "chevron_down",
		help = "Where the cloth ends at the bottom.",
		lists = WHOLE,
		new = {y = 0.9},
		fields = {
			field("y", "Height", ""),
			field("slope", "Slope", "how much higher it is in front", {unit = "plain"}),
			field("x", "Slopes from", "how far forward the slope starts"),
			BAND,
			BAND_LIFT,
			ROLL,
		},
	},
	top = {
		name = "Upper edge",
		icon = "chevron_up",
		help = "Where the cloth ends at the top.",
		lists = WHOLE,
		new = {y = 1.5},
		fields = {
			field("y", "Height", "in the middle of the neck"),
			field("slope", "Slope", "how much lower it is in front", {unit = "plain"}),
		},
	},
	neckline = {
		name = "Neckline",
		icon = "chevron_up",
		help = "The edge around the neck, by how far it is from the middle of that.",
		lists = WHOLE,
		fields = {
			field("front", "Front", ""),
			field("side", "Sides", ""),
			field("back", "Back", ""),
		},
	},
	cuff = {
		name = "End of the sleeve",
		icon = "chevron_down",
		help = "The sleeve ends here.",
		lists = {arm = true},
		new = {limb = "lower_arm", at = 0.26},
		fields = {LIMB, AT, BAND, BAND_LIFT, ROLL},
	},
	halves = {
		name = "Open front",
		icon = "layers",
		help = "The cloth is cut in two halves. The left one lies over the right, held by one button: above it they part to a V, below it they swing apart.",
		lists = WHOLE,
		fields = {
			field("y", "V starts at height", "where the two edges begin to part above the button"),
			field("slope", "How wide the V is", "", {unit = "plain", min = 0}),
			field(
				"in_fold",
				"",
				"how much further the edge is under the lapels",
				{parts = {"Behind the lapels, low", "Behind the lapels, high"}}
			),
			field("button", "Button at height", "the edges part again below it"),
			field(
				"lap",
				"Overlap",
				"how far each half goes past the middle at the button. Less than 0 is a coat that is open"
			),
			field(
				"swing",
				"",
				"how fast they part below the button",
				{
					parts = {"Swings open, straight", "Swings open, curved"},
					unit = "plain",
				}
			),
			field("bottom", "Ends at height", "the same as the lower edge"),
			field("round", "Round corner", "how round the corner at the bottom is", {min = 0.1}),
			field(
				"away",
				"Stands off",
				"how far the front edges hang away from the body at the bottom"
			),
			field("slit", "Slit at the back", "from the bottom up to this height"),
			field(
				"vent",
				"Slit opens by",
				"how far each side is from the middle at the bottom",
				{min = 0}
			),
			field(
				"lift",
				"Height of the upper half",
				"how far it lies over the other one",
				{min = 0}
			),
			field("thickness", "Thickness of the cloth", "", {min = 0.05}),
			field(
				"seen",
				"Seen under it",
				"how far behind the edges what is worn under it is kept",
				{min = 3}
			),
		},
	},
	tucked = {
		name = "Tucked in",
		icon = "chevron_up",
		help = "Puffs out over the edge of what it is tucked into.",
		lists = {trunk = true, steps = true},
		fields = {
			field("y", "Edge at height", "where that ends"),
			field("reach", "Reach", "how far up it is the widest", {min = 0.5}),
			AMOUNT,
		},
	},
	neck = {
		name = "Hole for the neck",
		icon = "component",
		help = "",
		lists = WHOLE,
		fields = {
			field("gap", "Distance", "from the neck", {min = 0}),
			field("back", "Wider at the nape", ""),
			field("front", "Wider in front", ""),
			field("top", "Ends at height", "at the nape"),
			field("slope", "Slope", "how fast it falls forward", {unit = "plain"}),
			field("rim", "Rim", "how thick what stands up is", {min = 0}),
		},
	},
}
fields.Limbs = {"upper_arm", "lower_arm", "thigh", "shin"}
fields.Around = {"trunk", "upper_arm", "lower_arm", "thigh", "shin"}
fields.Parts = {"trunk", "neck", "arm", "leg"}
fields.Weaves = {"panels", "ribs"}
fields.Stitched = {"front", "back", "outside", "inside"}
return fields
