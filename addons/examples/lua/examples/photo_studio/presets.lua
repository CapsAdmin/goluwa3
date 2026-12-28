local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local studio = import("lua/studio/studio.lua")
studio.presets = {}
local FACE = Vec3(0, 1.5, 0)
local GRAY = Color(0.18, 0.18, 0.18, 1)
local BLACK = Color(0.02, 0.02, 0.02, 1)
local WHITE = Color(0.85, 0.85, 0.85, 1)

-- 18% gray is in the middle where 3.77 * 2^EV lux fall on it, this is about 450
local function exposure(iso)
	return {ISO = iso or 800, Aperture = 4, Shutter = 1 / 60, WhiteBalance = 5600}
end

local function piece(prefab, name, position, target, inputs)
	return {
		Prefab = prefab,
		Name = name,
		Position = position,
		Target = target,
		Inputs = inputs,
	}
end

local function sweep(color, inputs)
	inputs = inputs or {}
	inputs.Color = color
	return piece("backdrop", "Sweep", Vec3(0, 0, -2.2), nil, inputs)
end

local function person(inputs)
	return piece("person", "Model", Vec3(0, 0, 0), nil, inputs)
end

local function camera(position, target, focal)
	return piece(
		"camera",
		"Camera",
		Vec3(position.x, 0, position.z),
		target,
		{Height = position.y, ["Focal length"] = focal}
	)
end

local function add(name, iso, pieces)
	studio.AddPreset{Name = name, Exposure = exposure(iso), Pieces = pieces}
end

-- people
add(
	"Three point",
	800,
	{
		sweep(GRAY),
		person(),
		camera(Vec3(0, 1.45, 3.4), Vec3(0, 1.2, 0), 50),
		piece(
			"softbox",
			"Key softbox",
			Vec3(-1.6, 0, 1.7),
			FACE,
			{Height = 2.1, Lumens = 9000, Shape = "octagon", Width = 1.2, Length = 1.2}
		),
		piece("softbox", "Fill softbox", Vec3(2, 0, 1.7), FACE, {Height = 1.7, Lumens = 2500}),
		piece(
			"hard_light",
			"Rim light",
			Vec3(1.5, 0, -1.4),
			FACE,
			{Height = 2.4, Lumens = 1500, Beam = 25, Modifier = "barn doors"}
		),
	}
)
add(
	"Clamshell beauty",
	800,
	{
		sweep(Color(0.6, 0.58, 0.57, 1)),
		person(),
		camera(Vec3(0, 1.55, 2.4), Vec3(0, 1.55, 0), 85),
		{
			Prefab = "softbox",
			Name = "Beauty octabox",
			Position = Vec3(-1.9, 0, 1.2),
			Yaw = -90,
			Inputs = {
				Height = 2.5,
				Lumens = 6000,
				Shape = "octagon",
				Boom = 1.9,
				Turn = 90,
				Tilt = -42,
			},
		},
		piece(
			"reflector",
			"Reflector below",
			Vec3(0, 0, 0.7),
			Vec3(0, 1.6, 0),
			{Height = 1, Surface = "silver"}
		),
	}
)
add(
	"Rembrandt",
	800,
	{
		sweep(Color(0.35, 0.3, 0.26, 1), {Surface = "mottled"}),
		person{Character = "breen", Pose = "pose_standing_01"},
		camera(Vec3(0.3, 1.5, 3), Vec3(0, 1.4, 0), 70),
		piece(
			"softbox",
			"Key softbox",
			Vec3(-1.5, 0, 1),
			FACE,
			{Height = 2.3, Lumens = 8000, Width = 0.8, Length = 0.8}
		),
		piece(
			"flag",
			"Flag off the background",
			Vec3(-1.4, 0, -0.1),
			Vec3(-0.4, 1.5, -2),
			{Height = 1.8}
		),
	}
)
add(
	"Low key rim",
	800,
	{
		sweep(BLACK),
		person{Character = "breen", Pose = "pose_standing_01"},
		camera(Vec3(0, 1.4, 3.4), Vec3(0, 1.2, 0), 50),
		piece(
			"softbox",
			"Left strip",
			Vec3(-1.3, 0, -0.9),
			Vec3(0, 1.3, 0),
			{Height = 1.6, Lumens = 6000, Width = 0.3, Length = 1.4, Grid = true}
		),
		piece(
			"softbox",
			"Right strip",
			Vec3(1.3, 0, -0.9),
			Vec3(0, 1.3, 0),
			{Height = 1.6, Lumens = 6000, Width = 0.3, Length = 1.4, Grid = true}
		),
	}
)
add(
	"High key white",
	400,
	{
		sweep(WHITE, {Width = 5, Height = 3.4, Length = 5.5, Curve = 1.4, Stand = false}),
		person{Character = "kleiner"},
		camera(Vec3(0, 1.4, 4), Vec3(0, 1.1, 0), 50),
		piece(
			"softbox",
			"Left background light",
			Vec3(-2.7, 0, -0.4),
			Vec3(0.2, 1.4, -2.2),
			{Height = 1.8, Lumens = 14000}
		),
		piece(
			"softbox",
			"Right background light",
			Vec3(2.7, 0, -0.4),
			Vec3(-0.2, 1.4, -2.2),
			{Height = 1.8, Lumens = 14000}
		),
		piece(
			"softbox",
			"Key octabox",
			Vec3(-2, 0, 2.5),
			FACE,
			{Height = 2.3, Lumens = 16000, Shape = "octagon", Width = 1.5, Length = 1.5}
		),
	}
)
add(
	"Umbrella",
	800,
	{
		sweep(Color(0.4, 0.42, 0.46, 1), {Surface = "mottled"}),
		person{Character = "kleiner", Pose = "pose_standing_04"},
		camera(Vec3(0, 1.45, 3.4), Vec3(0, 1.2, 0), 50),
		piece(
			"umbrella",
			"Key umbrella",
			Vec3(-1.6, 0, 1.6),
			FACE,
			{Height = 2.2, Lumens = 9000}
		),
		piece("v_flat", "V-flat", Vec3(1.5, 0, 0.3), nil, {Angle = 120}),
	}
)
studio.presets[#studio.presets].Pieces[5].Yaw = -90
add(
	"Hard light on yellow",
	400,
	{
		sweep(Color(0.85, 0.55, 0.04, 1)),
		person{Pose = "pose_standing_02"},
		camera(Vec3(0, 1.4, 3.6), Vec3(0, 1.1, 0), 50),
		piece(
			"hard_light",
			"Hard light",
			Vec3(-1.3, 0, 2.6),
			Vec3(0, 1.2, 0),
			{Height = 2.5, Lumens = 9000, Beam = 32}
		),
	}
)
add(
	"Red and blue gels",
	1600,
	{
		sweep(Color(0.12, 0.12, 0.13, 1)),
		person{Character = "breen", Pose = "pose_standing_01"},
		camera(Vec3(0, 1.4, 3.4), Vec3(0, 1.2, 0), 50),
		piece(
			"softbox",
			"Red softbox",
			Vec3(-1.7, 0, 0.9),
			FACE,
			{Height = 1.8, Lumens = 3500, Gel = Color(1, 0.03, 0.04, 1)}
		),
		piece(
			"softbox",
			"Blue softbox",
			Vec3(1.7, 0, 0.9),
			FACE,
			{Height = 1.8, Lumens = 3500, Gel = Color(0.03, 0.12, 1, 1)}
		),
		piece(
			"tube_light",
			"Left tube",
			Vec3(-1, 0, -1.7),
			Vec3(-1, 0, 3),
			{Height = 1.4, Lumens = 700, Gel = Color(0.03, 0.12, 1, 1)}
		),
		piece(
			"tube_light",
			"Right tube",
			Vec3(1, 0, -1.7),
			Vec3(1, 0, 3),
			{Height = 1.4, Lumens = 700, Gel = Color(1, 0.03, 0.04, 1)}
		),
	}
)
add(
	"Paper waves",
	800,
	{
		sweep(Color(0.5, 0.24, 0.14, 1), {Width = 3.6}),
		piece("paper_waves", "Paper waves", Vec3(0, 0, -2)),
		person{Pose = "pose_standing_01"},
		camera(Vec3(0, 1.4, 3.6), Vec3(0, 1.1, 0), 50),
		piece(
			"ring_light",
			"Ring light",
			Vec3(0.75, 0, 2.6),
			FACE,
			{Height = 1.8, Lumens = 4000}
		),
		piece(
			"softbox",
			"Side softbox",
			Vec3(-2.2, 0, 0.3),
			Vec3(0, 1, -0.8),
			{Height = 2.2, Lumens = 9000}
		),
	}
)
-- objects
add(
	"Arches",
	800,
	{
		sweep(Color(0.66, 0.52, 0.44, 1), {Width = 4}),
		piece("arches", "Arches", Vec3(0, 0, -2)),
		piece(
			"still_life",
			"Vase",
			Vec3(-1.25, 0, -1.05),
			nil,
			{Lift = 0.45, Height = 0.45, Color = Color(0.85, 0.82, 0.78, 1)}
		),
		piece(
			"still_life",
			"Bottle",
			Vec3(1.25, 0, -1.05),
			nil,
			{
				Lift = 0.6,
				Form = "bottle",
				Height = 0.42,
				Finish = "gloss",
				Color = Color(0.1, 0.22, 0.2, 1),
			}
		),
		piece(
			"ball",
			"Ball",
			Vec3(-0.85, 0, -0.65),
			nil,
			{Lift = 0.22, Radius = 0.13, Finish = "satin", Color = Color(0.8, 0.45, 0.3, 1)}
		),
		camera(Vec3(0, 1.1, 2.6), Vec3(0, 0.95, -1.5), 40),
		piece(
			"softbox",
			"Side softbox",
			Vec3(-2.3, 0, 0.5),
			Vec3(0, 0.8, -1.5),
			{Height = 2.1, Lumens = 6500}
		),
		piece("v_flat", "V-flat", Vec3(2.4, 0, -0.6), nil, {Angle = 130}),
	}
)
studio.presets[#studio.presets].Pieces[8].Yaw = -90
local TABLE = 0.8

local function on_table(width, depth, color)
	return piece(
		"plinth",
		"Table",
		Vec3(0, 0, 0),
		nil,
		{Width = width, Depth = depth, Height = TABLE, Color = color or WHITE}
	)
end

add(
	"Tabletop on gray",
	800,
	{
		on_table(1.7, 1.3),
		piece(
			"backdrop",
			"Gray sweep",
			Vec3(0, TABLE, -0.6),
			nil,
			{
				Color = GRAY,
				Width = 1.4,
				Height = 1.1,
				Length = 1.2,
				Curve = 0.45,
				Stand = false,
			}
		),
		piece("ball", "Gray ball", Vec3(-0.36, 0, 0.1), nil, {Lift = TABLE, Radius = 0.08}),
		piece(
			"ball",
			"Chrome ball",
			Vec3(-0.12, 0, 0.1),
			nil,
			{Lift = TABLE, Radius = 0.08, Finish = "chrome", Color = Color(0.9, 0.9, 0.9, 1)}
		),
		piece(
			"still_life",
			"Vase",
			Vec3(0.13, 0, -0.05),
			nil,
			{Lift = TABLE, Color = Color(0.7, 0.72, 0.68, 1)}
		),
		piece(
			"still_life",
			"Jar",
			Vec3(0.38, 0, 0.12),
			nil,
			{
				Lift = TABLE,
				Form = "jar",
				Height = 0.14,
				Finish = "gloss",
				Color = Color(0.5, 0.06, 0.05, 1),
			}
		),
		camera(Vec3(0, 1.2, 1.9), Vec3(0, 0.93, 0), 70),
		piece(
			"softbox",
			"Top softbox",
			Vec3(-1.15, 0, 0.35),
			Vec3(0, 0.9, 0),
			{Height = 1.8, Lumens = 2200, Width = 0.9, Length = 0.9}
		),
		piece(
			"reflector",
			"White card",
			Vec3(0.95, 0, 0.45),
			Vec3(0, 0.9, 0),
			{Height = 1.05, Radius = 0.35}
		),
	}
)

local function glassware()
	return piece(
		"still_life",
		"Glass bottle",
		Vec3(-0.17, 0, 0),
		nil,
		{
			Lift = TABLE,
			Form = "bottle",
			Height = 0.36,
			Finish = "glass",
			Color = Color(0.95, 0.97, 0.96, 1),
		}
	),
	piece(
		"still_life",
		"Glass bowl",
		Vec3(0.15, 0, 0),
		nil,
		{
			Lift = TABLE,
			Form = "bowl",
			Height = 0.12,
			Finish = "glass",
			Color = Color(0.95, 0.97, 0.96, 1),
		}
	)
end

local bottle, bowl = glassware()
add(
	"Bright field glass",
	400,
	{
		on_table(0.9, 0.5),
		bottle,
		bowl,
		camera(Vec3(0, 1.05, 1.9), Vec3(0, 0.97, 0), 85),
		piece(
			"diffusion_frame",
			"Bright field",
			Vec3(0, 0, -1.1),
			Vec3(0, 0, 0),
			{Lumens = 5000, Width = 1.3}
		),
		piece(
			"flag",
			"Left black card",
			Vec3(-0.5, 0, 0.1),
			Vec3(0, 1, 0),
			{Height = 1.05, Width = 0.3, Length = 0.6}
		),
		piece(
			"flag",
			"Right black card",
			Vec3(0.5, 0, 0.1),
			Vec3(0, 1, 0),
			{Height = 1.05, Width = 0.3, Length = 0.6}
		),
	}
)
add(
	"Dark field glass",
	800,
	{
		on_table(0.9, 0.5, BLACK),
		bottle,
		bowl,
		camera(Vec3(0, 1.05, 1.9), Vec3(0, 0.97, 0), 85),
		piece(
			"diffusion_frame",
			"Light around the field",
			Vec3(0, 0, -2.3),
			Vec3(0, 0, 0),
			{Lumens = 20000, Width = 3, Length = 2.2}
		),
		piece(
			"flag",
			"Dark field",
			Vec3(0, 0, -2),
			Vec3(0, 1.1, 0),
			{Height = 0.93, Width = 1.95, Length = 1.2}
		),
	}
)
add(
	"Polished metal",
	800,
	{
		on_table(1.1, 0.7, Color(0.1, 0.1, 0.11, 1)),
		sweep(BLACK),
		piece(
			"still_life",
			"Brushed vase",
			Vec3(-0.25, 0, 0),
			nil,
			{
				Lift = TABLE,
				Height = 0.32,
				Finish = "brushed metal",
				Color = Color(0.9, 0.88, 0.85, 1),
			}
		),
		piece(
			"still_life",
			"Chrome bottle",
			Vec3(0.02, 0, 0.05),
			nil,
			{
				Lift = TABLE,
				Form = "bottle",
				Height = 0.34,
				Finish = "chrome",
				Color = Color(0.92, 0.92, 0.92, 1),
			}
		),
		piece(
			"ball",
			"Gold ball",
			Vec3(0.27, 0, 0.02),
			nil,
			{Lift = TABLE, Radius = 0.09, Finish = "chrome", Color = Color(1, 0.72, 0.32, 1)}
		),
		camera(Vec3(0, 1.2, 1.9), Vec3(0, 0.95, 0), 85),
		piece(
			"diffusion_frame",
			"Left frame",
			Vec3(-1.1, 0, 0.3),
			Vec3(0, 0, 0),
			{Lumens = 7000, Width = 1.2}
		),
		piece(
			"diffusion_frame",
			"Right frame",
			Vec3(1.1, 0, 0.3),
			Vec3(0, 0, 0),
			{Lumens = 2500, Width = 1.2}
		),
	}
)
add(
	"All equipment",
	800,
	{
		sweep(GRAY),
		piece(
			"camera",
			"Camera",
			Vec3(0, 0, 5.4),
			nil,
			{["Focal length"] = 20, Height = 1.8, Tilt = -6}
		),
		piece(
			"softbox",
			"Softbox",
			Vec3(-4, 0, 0),
			Vec3(-3, 0.5, 3),
			{Height = 2, Lumens = 3000}
		),
		piece(
			"softbox",
			"Octabox",
			Vec3(-2.9, 0, 0),
			Vec3(-2.2, 0.5, 3),
			{Height = 2, Lumens = 3000, Shape = "octagon"}
		),
		piece(
			"softbox",
			"Gridded strip",
			Vec3(-2, 0, 0.2),
			Vec3(-1.5, 0.5, 3),
			{Height = 1.7, Lumens = 3000, Width = 0.3, Length = 1.3, Grid = true}
		),
		piece(
			"umbrella",
			"Umbrella",
			Vec3(-1.1, 0, -0.2),
			Vec3(-0.8, 0.5, 3),
			{Height = 2, Lumens = 3000}
		),
		piece(
			"hard_light",
			"Hard light",
			Vec3(-0.35, 0, 0.3),
			Vec3(-0.3, 0, 3),
			{Height = 1.7, Lumens = 900, Modifier = "barn doors"}
		),
		piece(
			"hard_light",
			"Snoot",
			Vec3(0.25, 0, 0.3),
			Vec3(0.2, 0, 3),
			{Height = 1.7, Lumens = 900, Modifier = "snoot"}
		),
		piece(
			"ring_light",
			"Ring light",
			Vec3(0.8, 0, 0.3),
			Vec3(0.6, 1, 4),
			{Height = 1.6, Lumens = 900}
		),
		piece("tube_light", "Tube light", Vec3(1.3, 0, 0.2), Vec3(1.3, 0, 3), {Lumens = 700}),
		piece(
			"reflector",
			"Reflector",
			Vec3(1.9, 0, 0.2),
			Vec3(1.5, 1, 4),
			{Height = 1.2, Surface = "gold"}
		),
		piece("flag", "Flag", Vec3(2.6, 0, 0.1), Vec3(2.1, 1, 4), {Height = 1.7}),
		piece(
			"diffusion_frame",
			"Diffusion frame",
			Vec3(4.1, 0, 0),
			Vec3(2.8, 0, 4),
			{Lumens = 4000}
		),
		piece("v_flat", "V-flat", Vec3(4.8, 0, -1.6)),
		piece(
			"color_chart",
			"Color chart",
			Vec3(0.55, 0, 1.6),
			Vec3(0.2, 1.2, 4.6),
			{Height = 1.15}
		),
		piece("stool", "Stool", Vec3(-0.6, 0, 1.4)),
	}
)
studio.presets[#studio.presets].Pieces[14].Yaw = 180
return studio.presets
