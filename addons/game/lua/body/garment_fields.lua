-- what the numbers of garments are called and mean, for the editor. The data is in meters, shown are centimeters.
-- A field is {key, label, help} and
-- unit: "cm" if not given, "plain" for a number without one, or "bool", "text", "material", "limb", "part", "weave", "finger"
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
local AMOUNT = field("amount", "Strength", "how far the cloth moves")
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
fields.Build = {
	{
		key = "build",
		name = "Worn by",
		open = true,
		fields = {
			field(
				"muscle",
				"Muscle",
				"the clothes are made for the body below and moved along with this one",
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
		field("top", "Ends at height", "the head has a neck of its own above this"),
		CELL,
		field("hand_cell", "Mesh size of the hands", "", {min = 0.1}),
	},
}
fields.Body = {
	name = "Body",
	icon = "user",
	help = "The shape of the body itself. Clothes are fitted over it, take them off with the eye to see it. Its joints are those of the skeleton and stay where they are.",
	fields = {},
	groups = {
		{
			key = "joins",
			name = "How softly its parts melt together",
			open = true,
			fields = {
				field("neck", "Neck and trunk", "", {min = 0.1}),
				field("head", "Head and neck", "", {min = 0.1}),
				field("arm", "Arms and trunk", "", {min = 0.1}),
				field("hand", "Hands and arms", "", {min = 0.1}),
				field("leg", "Legs and trunk", "", {min = 0.1}),
				field("foot", "Feet and legs", "", {min = 0.1}),
			},
		},
	},
}
-- the lists of a body. list is what a step says it can be in
fields.BodyLists = {
	{
		key = "head",
		list = "body_head",
		name = "Head",
		help = "The skull and the face, the same on both sides.",
	},
	{
		key = "neck",
		list = "body_neck",
		name = "Neck",
		help = "Between the trunk and the head.",
	},
	{
		key = "trunk",
		list = "body_trunk",
		name = "Trunk",
		help = "The chest, the back, the belly and the hips.",
	},
	{
		key = "arm",
		list = "body_arm",
		name = "Arms",
		help = "From the shoulder to the wrist, the same on both sides.",
	},
	{
		key = "hand",
		list = "body_hand",
		name = "Hands",
		help = "The palm and the fingers, the same on both sides.",
	},
	{
		key = "leg",
		list = "body_leg",
		name = "Legs",
		help = "From the hip to the ankle, the same on both sides.",
	},
	{
		key = "foot",
		list = "body_foot",
		name = "Feet",
		help = "Below the ankle, the same on both sides.",
	},
}
fields.Garment = {
	fields = {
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
					"head",
					"",
					"between these heights it goes over to the head",
					{parts = {"Follows the head from", "Follows the head to"}}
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
						"blend",
						"",
						"",
						{parts = {"Softness at the armpit", "Softness at the shoulder"}, min = 0}
					),
					field("seam", "Drawn seam", "", {unit = "bool"}),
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
			field("lift", "Height of the fold", "how far it stands off the cloth", {min = 0}),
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
		help = "A flat piece of cloth on the front.",
		new = {at = {1.1, 0.1}, size = {0.03, 0.09}, mirror = true},
		fields = {
			PIECE_MATERIAL,
			field("at", "Middle", "height and side", HEIGHT_SIDE),
			field("size", "Size", "height and width", {names = {"height", "width"}, min = 0.2}),
			field("tilt", "Slope", "how much it rises to the side", {unit = "plain"}),
			field("thickness", "Thickness", "", {min = 0.05}),
			field("mirror", "On both sides", "", {unit = "bool"}),
			CELL,
			SMOOTHING,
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
			field("places", "Buttons", "", {columns = {{"Height"}, {"Side"}}, least = 1}),
			CELL,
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
local SOLID = {
	trunk = true,
	arm = true,
	leg = true,
	foot = true,
	body_trunk = true,
	body_neck = true,
	body_arm = true,
	body_hand = true,
	body_leg = true,
	body_foot = true,
	body_head = true,
}
local BODY_ANY = {
	body_trunk = true,
	body_neck = true,
	body_arm = true,
	body_hand = true,
	body_leg = true,
	body_foot = true,
	body_head = true,
}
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
		lists = {trunk = true, body_trunk = true},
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
		lists = {arm = true, leg = true, body_arm = true, body_leg = true},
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
			body_neck = {
				from = {0, 1.55, 0.02},
				to = {-0.01, 1.62, 0.03},
				radius = {0.02, 0.02},
				blend = 0.02,
			},
			body_hand = {
				from = {-0.06, 1.02, 0.59},
				to = {-0.06, 0.98, 0.62},
				radius = {0.015, 0.015},
				blend = 0.01,
			},
			body_head = {
				from = {0.08, 1.7, 0.02},
				to = {0.07, 1.7, 0.04},
				radius = {0.01, 0.01},
				blend = 0.01,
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
			body_neck = {at = {0.01, 1.58, 0}, size = {0.02, 0.02, 0.02}, blend = 0.02},
			body_hand = {at = {-0.07, 0.99, 0.61}, size = {0.015, 0.02, 0.02}, blend = 0.01},
			body_head = {at = {0.08, 1.68, 0.03}, size = {0.012, 0.012, 0.012}, blend = 0.01},
			leg = {at = {0.02, 0.5, 0.1}, size = {0.08, 0.08, 0.08}, blend = 0.03},
			foot = {at = {0.05, 0.05, 0.11}, size = {0.05, 0.04, 0.04}, blend = 0.03},
		},
		fields = {
			field("at", "Middle", "forward, height and side", SPOT),
			field("size", "Size", "forward, up and to the side", {names = SPOT.names, min = 0.1}),
			BLEND,
		},
	},
	muscle = {
		name = "Muscle",
		icon = "sphere",
		help = "A stretched ball along a limb.",
		lists = {body_arm = true, body_leg = true},
		new = {
			body_arm = {limb = "upper_arm", at = {0.15, 0.02, 0}, size = {0.08, 0.035, 0.035}},
			body_leg = {limb = "thigh", at = {0.2, 0.03, 0}, size = {0.1, 0.06, 0.06}},
		},
		fields = {
			LIMB,
			field(
				"at",
				"Middle",
				"down the limb, forward and outward",
				{names = {"down", "forward", "outward"}}
			),
			field(
				"size",
				"Size",
				"along the limb, forward and outward",
				{names = {"along", "forward", "outward"}, min = 0.1}
			),
			BLEND,
		},
	},
	hollow = {
		name = "Hollow",
		icon = "minus",
		help = "A stretched ball that is taken away from the shape.",
		lists = BODY_ANY,
		new = {
			body_trunk = {at = {0.12, 1.2, 0.05}, size = {0.03, 0.03, 0.03}, blend = 0.02},
			body_neck = {at = {0.04, 1.58, 0}, size = {0.02, 0.02, 0.02}, blend = 0.02},
			body_arm = {at = {0, 1.38, 0.31}, size = {0.02, 0.02, 0.02}, blend = 0.02},
			body_hand = {at = {-0.09, 1, 0.61}, size = {0.01, 0.01, 0.01}, blend = 0.01},
			body_leg = {at = {0.09, 0.7, 0.1}, size = {0.03, 0.03, 0.03}, blend = 0.02},
			body_foot = {at = {0, 0.02, 0.07}, size = {0.04, 0.015, 0.02}, blend = 0.02},
			body_head = {at = {0.09, 1.7, 0.05}, size = {0.01, 0.01, 0.01}, blend = 0.01},
		},
		fields = {
			field("at", "Middle", "forward, height and side", SPOT),
			field("size", "Size", "forward, up and to the side", {names = SPOT.names, min = 0.1}),
			BLEND,
		},
	},
	furrow = {
		name = "Furrow",
		icon = "minus",
		help = "Down the middle of the front or the back.",
		lists = {body_trunk = true, body_neck = true, body_head = true},
		new = {
			body_neck = {y = 1.6, reach = 0.05},
			body_head = {y = 1.63, reach = 0.02, width = 0.004, amount = 0.001},
			body_trunk = {y = 1.2, reach = 0.1},
		},
		fields = {
			field("behind", "At the back", "", {unit = "bool"}),
			field("y", "Height", "of its middle"),
			field("reach", "Reach", "how far up and down from there", {min = 0.1}),
			field("width", "Width", "", {min = 0.05}),
			field("amount", "Depth", "less than 0 is a ridge"),
		},
	},
	dent = {
		name = "Dent",
		icon = "minus",
		help = "A small round one in the middle of the front.",
		lists = {body_trunk = true, body_neck = true, body_head = true},
		new = {
			body_trunk = {y = 1.2},
			body_neck = {y = 1.55},
			body_head = {y = 1.625, radius = 0.004, amount = 0.001},
		},
		fields = {
			field("y", "Height", ""),
			field("radius", "Radius", "", {min = 0.05}),
			field("amount", "Depth", "less than 0 is a bump"),
		},
	},
	line = {
		name = "Line across",
		icon = "minus",
		help = "A thin one across the front, like that between the lips.",
		lists = {body_head = true},
		fields = {
			field("y", "Height", ""),
			field("x", "Only in front of", "how far forward it starts"),
			field("width", "Width", "", {min = 0.02}),
			field("length", "Length", "how far to the side", {min = 0.1}),
			field("amount", "Depth", ""),
		},
	},
	ear = {
		name = "Ear",
		icon = "component",
		help = "",
		lists = {body_head = true},
		fields = {
			field("at", "Middle", "forward, height and side", SPOT),
			field("size", "Size", "forward, up and to the side", {names = SPOT.names, min = 0.1}),
			field(
				"inner",
				"Size of the hollow",
				"forward, up and to the side",
				{names = SPOT.names, min = 0.1}
			),
			BLEND,
		},
	},
	finger = {
		name = "Finger",
		icon = "scale",
		help = "One finger with its bone in the palm. Its joints are those of the skeleton.",
		lists = {body_hand = true},
		new = {finger = "index"},
		fields = {
			field("finger", "Which one", "", {unit = "finger"}),
			field("radius", "Radius", "", {min = 0.2}),
			field("tip", "Length of the tip", "from the last joint", {min = 0.1}),
			field("palm", "Radius at the wrist", "of its bone in the palm", {min = 0.2}),
		},
	},
	toes = {
		name = "Toes",
		icon = "scale",
		help = "A rod for each toe.",
		lists = {body_foot = true},
		new = {rods = {{0.09, 0.016, 0.11, 0.14, 0.012, 0.11, 0.011, 0.009}}},
		fields = {
			field("softness", "Softness between them", "", {min = 0}),
			BLEND,
			field(
				"rods",
				"Toes",
				"from where to where: forward, height and side, then the radius at the start and the end",
				{
					columns = {
						{"Fwd"},
						{"Up"},
						{"Side"},
						{"To fwd"},
						{"Up"},
						{"Side"},
						{"Radius", min = 0.1},
						{"End", min = 0.1},
					},
					least = 1,
				}
			),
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
		help = "A line down the front and the back of a limb.",
		lists = {arm = true, leg = true, steps = true},
		fields = {LIMB, field("width", "Width", "", {min = 0.1}), AMOUNT},
	},
	pull = {
		name = "Pull of a button",
		icon = "wave",
		help = "Small folds where a button draws the cloth together.",
		lists = {trunk = true, steps = true},
		fields = {
			field("y", "Height", ""),
			field("height", "Reach", "how far up and down from there", {min = 0.5}),
			AMOUNT,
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
			field("radius", "Radius", "", {min = 1}),
			field("bottom", "Starts at height", ""),
			field("top", "Ends at height", "in the middle of the neck"),
			field("slope", "Slope", "how much higher it is at the nape", {unit = "plain"}),
			field("fold", "Fold", "how far down it is folded", {min = 0}),
			field("amount", "Thickness of the fold", "", {min = 0}),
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
		lists = {foot = true, body_foot = true},
		fields = {field("y", "Height", ""), BLEND},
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
	overlap = {
		name = "Overlap in front",
		icon = "layers",
		help = "One side lies over the other.",
		lists = WHOLE,
		fields = {
			field("z", "Edge", "how far to the side"),
			field("top", "Up to height", ""),
			AMOUNT,
		},
	},
	slit = {
		name = "Slit at the back",
		icon = "minus",
		help = "",
		lists = WHOLE,
		fields = {field("top", "Up to height", ""), AMOUNT},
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
		help = "The edge around the neck, by its heights.",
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
		fields = {LIMB, AT},
	},
	opening = {
		name = "Open above",
		icon = "chevron_down",
		help = "The front is open above a height, wider and wider.",
		lists = WHOLE,
		fields = {
			field("y", "From height", ""),
			field("slope", "How wide", "", {unit = "plain", min = 0}),
			field(
				"in_fold",
				"",
				"how much further the edge is under the lapels",
				{parts = {"Behind the lapels, low", "Behind the lapels, high"}}
			),
		},
	},
	parting = {
		name = "Parted below",
		icon = "chevron_up",
		help = "The two sides in front part below a height.",
		lists = WHOLE,
		fields = {
			field("y", "From height", ""),
			field("z", "Side", "how far to the side it starts"),
			field("slope", "How wide", "", {unit = "plain", min = 0}),
		},
	},
	neck = {
		name = "Hole for the neck",
		icon = "component",
		help = "",
		lists = WHOLE,
		fields = {
			field("radius", "Radius", "", {min = 1}),
			field("back", "Wider at the nape", ""),
			field("front", "Wider in front", ""),
			field("top", "Ends at height", "at the nape"),
			field("slope", "Slope", "how fast it falls forward", {unit = "plain"}),
			field("rim", "Rim", "how thick what stands up is", {min = 0}),
		},
	},
}
fields.Fingers = {"index", "middle", "ring", "little", "thumb"}
fields.Limbs = {"upper_arm", "lower_arm", "thigh", "shin"}
fields.Parts = {"trunk", "neck", "arm", "leg"}
fields.Weaves = {"panels", "ribs"}
return fields
