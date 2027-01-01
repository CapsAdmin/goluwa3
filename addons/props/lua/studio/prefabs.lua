local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local prefab = import("goluwa/entities/prefab.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local render = RENDER_3D and import("goluwa/render/render.lua")
import("lua/props/props.lua")
local GENERATORS = "models/props/generators/"
local MATERIALS = "materials/props/"
local NITS = render3d and render3d.EMISSIVE_REFERENCE_LUMINANCE or 2000

local function option(node, key)
	return {Node = node, Component = "model", Property = "ModelOptions", Key = key}
end

local function material(node, key)
	return {Node = node, Component = "model", Property = "MaterialConfig", Key = key}
end

-- an option of a model that is also what its collision is made from
local function solid_option(node, key)
	return option(node, key),
	{Node = node, Component = "rigid_body", Property = "ShapeModelConfig", Key = key}
end

local function property(node, component, name)
	return {Node = node, Component = component, Property = name}
end

local function record(guid, parent, components)
	components.transform = components.transform or {}
	return {
		guid = guid,
		parent = parent,
		properties = {Name = guid},
		components = components,
	}
end

local function root()
	return {guid = "root", components = {prefab_settings = {}}}
end

local function number(name, category, default, min, max, targets)
	return {
		Name = name,
		Type = "number",
		Category = category,
		Default = default,
		Min = min,
		Max = max,
		Slider = true,
		Targets = targets or {},
	}
end

local function boolean(name, category, default, targets)
	return {
		Name = name,
		Type = "boolean",
		Category = category,
		Default = default,
		Targets = targets or {},
	}
end

local function derived(name, type, expression, targets, shown)
	return {
		Name = name,
		Type = type,
		Category = "Result",
		Expression = expression,
		Targets = targets or {},
		Hidden = not shown,
	}
end

-- what every light on a stand has
local function lamp_inputs(lumens, temperature, height, tilt)
	return {
		boolean("On", "Light", true),
		number("Lumens", "Light", lumens, 0, 60000),
		number("Temperature", "Light", temperature, 2000, 10000),
		{
			Name = "Gel",
			Type = "color",
			Category = "Light",
			Default = Color(1, 1, 1, 1),
			Targets = {},
		},
		number("Height", "Stand", height, 0.4, 4, {option("stand", "height")}),
		number("Tilt", "Stand", tilt, -90, 60),
		number("Turn", "Stand", 0, -180, 180),
		number("Boom", "Stand", 0, 0, 2.5),
		derived("Flux", "number", "input.On and input.Lumens or 0"),
		derived(
			"Hue",
			"color",
			"Color(Kelvin(input.Temperature).r * input.Gel.r, Kelvin(input.Temperature).g * input.Gel.g, Kelvin(input.Temperature).b * input.Gel.b, 1)"
		),
		derived(
			"Head position",
			"vec3",
			"Vec3(0, input.Height, -input.Boom)",
			{property("head", "transform", "Position")}
		),
		derived(
			"Head rotation",
			"quat",
			"QuatDeg3(input.Tilt, input.Turn, 0)",
			{property("head", "transform", "Rotation")}
		),
		derived("Boom length", "number", "input.Boom + 0.5", {option("boom", "height")}),
		derived("Boom shown", "boolean", "input.Boom > 0", {property("boom", "model", "Visible")}),
		-- the end behind the stand is the counterweight
		derived(
			"Boom position",
			"vec3",
			"Vec3(0, input.Height, 0.25 - input.Boom / 2)",
			{property("boom", "transform", "Position")}
		),
	}
end

-- makes the diffuser of a node glow with the light's flux from an area in square meters
local function glow_inputs(inputs, node, area)
	for _, input in ipairs{
		derived("Area", "number", area, nil, true),
		-- a flat face that glows the same from every side gives pi times its luminance times its area
		derived("Luminance", "number", "input.Flux / (pi * input.Area)", nil, true),
		derived(
			"Diffuser color",
			"color",
			"Color(input.Hue.r * 0.8, input.Hue.g * 0.8, input.Hue.b * 0.8, 1)",
			{material(node, "Color")}
		),
		derived(
			"Emission",
			"color",
			(
				"Color(1, 1, 1, input.Luminance / (max(input['Diffuser color']:GetLuminance(), 0.0001) * %d))"
			):format(NITS),
			{material(node, "EmissiveMultiplier")}
		),
	} do
		inputs[#inputs + 1] = input
	end
end

-- what glows only lights something up through traced rays. Without them a plain light in front of what glows stands in for
-- it, with the same brightness straight ahead as the face has
local function with_stand_in(inputs, entities, node, distance)
	if not render or render.GetDevice().ray_query_supported then return entities end

	local OUTER = 75
	entities[#entities + 1] = record(
		"stand_in",
		node,
		{
			transform = {Position = Vec3(0, 0, -distance)},
			light_spot = {InnerCone = 0, OuterCone = OUTER},
		}
	)

	for _, input in ipairs{
		derived(
			"Stand-in lumens",
			"number",
			("input.Flux * %f"):format(1 - math.cos(math.rad(OUTER))),
			{property("stand_in", "light_spot", "Lumen")}
		),
		derived(
			"Stand-in color",
			"color",
			"input.Hue",
			{property("stand_in", "light_spot", "Color")}
		),
		derived(
			"Stand-in radius",
			"number",
			"sqrt(input.Area / pi)",
			{property("stand_in", "light_spot", "SourceRadius")}
		),
	} do
		inputs[#inputs + 1] = input
	end

	return entities
end

local function add_inputs(inputs, more)
	for _, input in ipairs(more) do
		inputs[#inputs + 1] = input
	end
end

local function choice(name, category, default, options, targets)
	return {
		Name = name,
		Type = "string",
		Category = category,
		Default = default,
		Enums = options,
		Targets = targets or {},
	}
end

local function color(name, category, default, targets)
	return {
		Name = name,
		Type = "color",
		Category = category,
		Default = default,
		Targets = targets,
	}
end

local function diffuser(guid, parent, generator, position)
	return record(
		guid,
		parent,
		{
			transform = {Position = position},
			model = {
				ModelPath = GENERATORS .. generator .. ".lua",
				MaterialOverridePath = MATERIALS .. "studio_diffuser.lua",
			},
		}
	)
end

local function part(guid, parent, generator, options, position)
	return record(
		guid,
		parent,
		{
			transform = {Position = position},
			model = {ModelPath = GENERATORS .. generator .. ".lua", ModelOptions = options},
		}
	)
end

-- what is put on it stays there
local function solid(entity)
	local model = entity.components.model
	entity.components.rigid_body = {
		MotionType = "static",
		ShapeModelPath = model.ModelPath,
		ShapeModelConfig = model.ModelOptions,
	}
	return entity
end

local function block(guid, options, position)
	local entity = part(guid, "root", "set_block", options, position)
	entity.components.model.MaterialOverridePath = MATERIALS .. "studio_object.lua"
	entity.components.model.MaterialConfig = {Roughness = 0.9}
	return solid(entity)
end

-- a plain shape with a material that inputs can change
local function shape(guid, parent, name, options, config, material_name)
	return record(
		guid,
		parent,
		{
			model = {
				ModelPath = "models/" .. name .. ".lua",
				ModelOptions = options,
				MaterialOverridePath = MATERIALS .. (material_name or "studio_object") .. ".lua",
				MaterialConfig = config,
			},
		}
	)
end

-- the stand of a lamp and the arm that holds the lamp away from it
local function lamp_stand()
	local boom = shape(
		"boom",
		"root",
		"cylinder",
		{radius = 0.012, segments = 12},
		{Color = Color(0.02, 0.02, 0.02, 1), Roughness = 0.5}
	)
	boom.components.transform.Rotation = QuatDeg3(90, 0, 0)
	return part("stand", "root", "light_stand"), boom
end

local function register(name, label, order, inputs, entities, subject)
	prefab.Register(
			"studio/" .. name,
			{
				info = {
					Label = label,
					Category = "Studio",
					Spawnable = true,
					Order = order,
					-- what pictures are taken of
					Subject = subject,
				},
				inputs = inputs,
				entities = entities,
			}
		).builtin = true
end

do
	local inputs = lamp_inputs(8000, 5600, 2, -25)

	for _, input in ipairs{
		{
			Name = "Shape",
			Type = "string",
			Category = "Softbox",
			Default = "rectangle",
			Enums = {"rectangle", "octagon"},
			Targets = {option("shell", "shape"), option("front", "shape"), option("grid", "shape")},
		},
		number(
			"Width",
			"Softbox",
			1,
			0.2,
			2.5,
			{option("shell", "width"), option("front", "width"), option("grid", "width")}
		),
		number(
			"Length",
			"Softbox",
			1,
			0.2,
			2.5,
			{option("shell", "height"), option("front", "height"), option("grid", "height")}
		),
		boolean("Grid", "Softbox", false, {property("grid", "model", "Visible")}),
		derived(
			"Depth",
			"number",
			"clamp(max(input.Width, input.Length) * 0.45, 0.2, 0.7)",
			{option("shell", "depth")}
		),
		derived(
			"Shell position",
			"vec3",
			"Vec3(0, 0, -input.Depth - 0.03)",
			{property("shell", "transform", "Position")}
		),
		derived(
			"Front position",
			"vec3",
			"Vec3(0, 0, -input.Depth - 0.03)",
			{property("front", "transform", "Position")}
		),
		derived(
			"Grid position",
			"vec3",
			"Vec3(0, 0, -input.Depth - 0.057)",
			{property("grid", "transform", "Position")}
		),
	} do
		inputs[#inputs + 1] = input
	end

	glow_inputs(
		inputs,
		"front",
		"input.Width * input.Length * (input.Shape == 'octagon' and 2 * (sqrt(2) - 1) or 1)"
	)
	local stand, boom = lamp_stand()
	register(
		"softbox",
		"Softbox",
		1,
		inputs,
		with_stand_in(
			inputs,
			{
				root(),
				stand,
				boom,
				record("head", "root", {model = {ModelPath = GENERATORS .. "light_head.lua"}}),
				record("shell", "head", {model = {ModelPath = GENERATORS .. "softbox_shell.lua"}}),
				record(
					"front",
					"head",
					{
						model = {
							ModelPath = GENERATORS .. "softbox_front.lua",
							MaterialOverridePath = MATERIALS .. "studio_diffuser.lua",
						},
					}
				),
				record("grid", "head", {model = {ModelPath = GENERATORS .. "softbox_grid.lua"}}),
			},
			"front",
			0.05
		)
	)
end

do
	local RADIUS = 0.09
	local inputs = lamp_inputs(6000, 5600, 2.2, -25)

	for _, input in ipairs{
		number("Beam", "Reflector", 35, 5, 60, {property("light", "light_spot", "OuterCone")}),
		choice("Modifier", "Reflector", "none", {"none", "barn doors", "snoot"}),
		number("Door angle", "Reflector", 25, 0, 80, {option("doors", "open")}),
		derived(
			"Doors shown",
			"boolean",
			"input.Modifier == 'barn doors'",
			{property("doors", "model", "Visible")}
		),
		derived(
			"Snoot shown",
			"boolean",
			"input.Modifier == 'snoot'",
			{property("snoot", "model", "Visible")}
		),
		derived(
			"Inner beam",
			"number",
			"input.Beam * 0.6",
			{property("light", "light_spot", "InnerCone")}
		),
		derived(
			"Light lumens",
			"number",
			"input.Flux",
			{property("light", "light_spot", "Lumen")}
		),
		derived(
			"Light color",
			"color",
			"input.Hue",
			{property("light", "light_spot", "Color"), material("lens", "Color")}
		),
		derived(
			"Lens emission",
			"color",
			(
				"Color(1, 1, 1, 1 / (max(input.Hue:GetLuminance(), 0.0001) * %d * pi * %f))"
			):format(NITS, RADIUS * RADIUS),
			{material("lens", "EmissiveMultiplier")}
		),
	} do
		inputs[#inputs + 1] = input
	end

	local stand, boom = lamp_stand()
	register(
		"hard_light",
		"Hard light",
		2,
		inputs,
		{
			root(),
			stand,
			boom,
			record(
				"head",
				"root",
				{
					model = {
						ModelPath = GENERATORS .. "light_head.lua",
						ModelOptions = {reflector = true, reflector_radius = RADIUS},
					},
				}
			),
			part("doors", "head", "barn_doors", nil, Vec3(0, 0, -0.12)),
			part("snoot", "head", "snoot", nil, Vec3(0, 0, -0.12)),
			record(
				"light",
				"head",
				{
					transform = {Position = Vec3(0, 0, -0.125)},
					light_spot = {SourceRadius = RADIUS},
				}
			),
			record(
				"lens",
				"light",
				{
					transform = {Position = Vec3(0, 0, 0.005)},
					model = {
						ModelPath = GENERATORS .. "softbox_front.lua",
						ModelOptions = {shape = "octagon", width = RADIUS * 2, height = RADIUS * 2},
						MaterialOverridePath = MATERIALS .. "studio_diffuser.lua",
						IsLens = true,
					},
				}
			),
		}
	)
end

register(
	"backdrop",
	"Backdrop",
	3,
	{
		{
			Name = "Color",
			Type = "color",
			Category = "Paper",
			Default = Color(0.18, 0.18, 0.18, 1),
			Targets = {material("paper", "Color")},
		},
		choice("Surface", "Paper", "paper", {"paper", "mottled"}),
		derived(
			"Paper material",
			"string",
			"input.Surface == 'mottled' and 'materials/props/studio_mottled.lua' or 'materials/props/studio_paper.lua'",
			{property("paper", "model", "MaterialOverridePath")}
		),
		boolean("Stand", "Paper", true, {property("stand", "model", "Visible")}),
		number("Roughness", "Paper", 0.95, 0.1, 1, {material("paper", "Roughness")}),
		number(
			"Width",
			"Paper",
			2.7,
			0.5,
			8,
			{option("stand", "width"), solid_option("paper", "width")}
		),
		number(
			"Height",
			"Paper",
			2.8,
			0.3,
			5,
			{option("stand", "height"), solid_option("paper", "height")}
		),
		number("Length", "Paper", 3.5, 0.3, 8, {solid_option("paper", "length")}),
		number("Curve", "Paper", 0.9, 0.05, 3, {solid_option("paper", "radius")}),
	},
	{
		root(),
		solid(part("paper", "root", "backdrop_sweep")),
		record("stand", "root", {model = {ModelPath = GENERATORS .. "backdrop_stand.lua"}}),
	}
)

do
	local inputs = lamp_inputs(6000, 5600, 2.2, -30)
	add_inputs(
		inputs,
		{
			number(
				"Radius",
				"Umbrella",
				0.5,
				0.3,
				1,
				{option("umbrella", "radius"), option("glow", "radius")}
			),
			derived(
				"Bulge",
				"number",
				"input.Radius * 0.4",
				{option("umbrella", "bulge"), option("glow", "bulge")}
			),
		}
	)
	-- the skin of a cap of a sphere
	glow_inputs(inputs, "glow", "pi * (input.Radius * input.Radius + input.Bulge * input.Bulge)")
	local stand, boom = lamp_stand()
	register(
		"umbrella",
		"Umbrella",
		4,
		inputs,
		with_stand_in(
			inputs,
			{
				root(),
				stand,
				boom,
				part("head", "root", "light_head"),
				part("umbrella", "head", "umbrella", nil, Vec3(0, 0, -0.42)),
				diffuser("glow", "head", "umbrella_glow", Vec3(0, 0, -0.42)),
			},
			"glow",
			0.35
		)
	)
end

do
	local inputs = lamp_inputs(5000, 5600, 1.5, 0)
	add_inputs(
		inputs,
		{
			number(
				"Outer radius",
				"Ring",
				0.22,
				0.1,
				0.6,
				{option("ring", "outer"), option("back", "outer")}
			),
			number(
				"Inner radius",
				"Ring",
				0.14,
				0.03,
				0.5,
				{option("ring", "inner"), option("back", "inner")}
			),
		}
	)
	glow_inputs(
		inputs,
		"ring",
		"pi * max(input['Outer radius'] * input['Outer radius'] - input['Inner radius'] * input['Inner radius'], 0.0001)"
	)
	local stand, boom = lamp_stand()
	register(
		"ring_light",
		"Ring light",
		5,
		inputs,
		with_stand_in(
			inputs,
			{
				root(),
				stand,
				boom,
				record("head", "root", {}),
				diffuser("ring", "head", "light_ring", Vec3(0, 0, -0.02)),
				part("back", "head", "ring_back"),
			},
			"ring",
			0.03
		)
	)
end

do
	local inputs = lamp_inputs(2500, 5600, 1.3, 0)
	add_inputs(
		inputs,
		{
			number("Length", "Tube", 1.2, 0.3, 2.4, {option("tube", "length")}),
			number("Roll", "Tube", 0, -90, 90),
			derived(
				"Tube rotation",
				"quat",
				"QuatDeg3(0, 0, input.Roll)",
				{property("tube", "transform", "Rotation")}
			),
		}
	)
	glow_inputs(inputs, "tube", "2 * pi * 0.025 * input.Length")
	local stand, boom = lamp_stand()
	register(
		"tube_light",
		"Tube light",
		6,
		inputs,
		with_stand_in(
			inputs,
			{
				root(),
				stand,
				boom,
				record("head", "root", {}),
				diffuser("tube", "head", "light_tube", Vec3(0, 0, -0.05)),
			},
			"tube",
			0.05
		)
	)
end

do
	local inputs = lamp_inputs(12000, 5600, 1.2, 0)
	add_inputs(
		inputs,
		{
			number(
				"Width",
				"Sheet",
				1.5,
				0.3,
				3,
				{option("sheet", "width"), option("frame", "width")}
			),
			number(
				"Length",
				"Sheet",
				2,
				0.3,
				3,
				{option("sheet", "height"), option("frame", "length")}
			),
			derived(
				"Sheet position",
				"vec3",
				"Vec3(0, input.Length / 2 + 0.1, 0)",
				{property("frame", "transform", "Position")}
			),
			derived(
				"Back size",
				"vec3",
				"Vec3(input.Width, input.Length, 0.006)",
				{option("back", "size")}
			),
		}
	)

	-- it stands on the floor
	for i = #inputs, 1, -1 do
		local name = inputs[i].Name

		if inputs[i].Category == "Stand" or name:find("^Head ") or name:find("^Boom ") then
			table.remove(inputs, i)
		end
	end

	glow_inputs(inputs, "sheet", "input.Width * input.Length")
	register(
		"diffusion_frame",
		"Diffusion frame",
		7,
		inputs,
		with_stand_in(
			inputs,
			{
				root(),
				part("frame", "root", "panel_frame"),
				diffuser("sheet", "frame", "softbox_front", Vec3(0, 0, -0.005)),
				shape("back", "frame", "box", nil, {Color = Color(0.7, 0.7, 0.7, 1), Roughness = 0.9}),
			},
			"sheet",
			0.03
		)
	)
end

local function stand_inputs(height, tilt)
	return {
		number("Height", "Stand", height, 0.2, 4, {option("stand", "height")}),
		number("Tilt", "Stand", tilt, -90, 90),
		derived(
			"Head position",
			"vec3",
			"Vec3(0, input.Height, 0)",
			{property("head", "transform", "Position")}
		),
		derived(
			"Head rotation",
			"quat",
			"QuatDeg3(input.Tilt, 0, 0)",
			{property("head", "transform", "Rotation")}
		),
	}
end

do
	local inputs = stand_inputs(1.1, 30)
	add_inputs(
		inputs,
		{
			choice("Surface", "Reflector", "white", {"white", "silver", "gold"}),
			number("Radius", "Reflector", 0.5, 0.2, 1, {option("disc", "radius")}),
			derived(
				"Surface color",
				"color",
				"input.Surface == 'gold' and Color(0.95, 0.7, 0.35, 1) or input.Surface == 'silver' and Color(0.9, 0.9, 0.9, 1) or Color(0.85, 0.85, 0.85, 1)",
				{material("disc", "Color")}
			),
			derived(
				"Metallic",
				"number",
				"input.Surface == 'white' and 0 or 1",
				{material("disc", "Metallic")}
			),
			derived(
				"Roughness",
				"number",
				"input.Surface == 'white' and 0.9 or 0.35",
				{material("disc", "Roughness")}
			),
		}
	)
	local disc = shape("disc", "head", "cylinder", {height = 0.008, segments = 64})
	disc.components.transform = {Position = Vec3(0, 0, -0.03), Rotation = QuatDeg3(90, 0, 0)}
	register(
		"reflector",
		"Reflector",
		8,
		inputs,
		{root(), part("stand", "root", "light_stand"), record("head", "root", {}), disc}
	)
end

do
	local inputs = stand_inputs(1.8, 0)
	add_inputs(
		inputs,
		{
			color("Color", "Flag", Color(0.015, 0.015, 0.015, 1), {material("cloth", "Color")}),
			number("Width", "Flag", 0.6, 0.1, 2.5),
			number("Length", "Flag", 0.9, 0.1, 2.5),
			derived(
				"Size",
				"vec3",
				"Vec3(input.Width, input.Length, 0.01)",
				{option("cloth", "size")}
			),
		}
	)
	local cloth = shape("cloth", "head", "box", nil, {Roughness = 0.95})
	cloth.components.transform.Position = Vec3(0, 0, -0.03)
	register(
		"flag",
		"Flag",
		9,
		inputs,
		{
			root(),
			part("stand", "root", "light_stand"),
			record("head", "root", {}),
			cloth,
		}
	)
end

do
	local function board(side)
		local node = shape(side .. " board", side .. " hinge", "box", nil, {Roughness = 0.9})
		return record(side .. " hinge", "root", {}), node
	end

	local left_hinge, left = board("left")
	local right_hinge, right = board("right")
	register(
		"v_flat",
		"V-flat",
		10,
		{
			color(
				"Color",
				"Boards",
				Color(0.85, 0.85, 0.85, 1),
				{material("left board", "Color"), material("right board", "Color")}
			),
			number("Height", "Boards", 2.4, 0.5, 3),
			number("Width", "Boards", 1.2, 0.3, 1.5),
			number("Angle", "Boards", 100, 20, 180),
			derived(
				"Size",
				"vec3",
				"Vec3(input.Width, input.Height, 0.05)",
				{option("left board", "size"), option("right board", "size")}
			),
			derived(
				"Left place",
				"vec3",
				"Vec3(-input.Width / 2, input.Height / 2, 0)",
				{property("left board", "transform", "Position")}
			),
			derived(
				"Right place",
				"vec3",
				"Vec3(input.Width / 2, input.Height / 2, 0)",
				{property("right board", "transform", "Position")}
			),
			derived(
				"Left turn",
				"quat",
				"QuatDeg3(0, input.Angle / 2 - 90, 0)",
				{property("left hinge", "transform", "Rotation")}
			),
			derived(
				"Right turn",
				"quat",
				"QuatDeg3(0, 90 - input.Angle / 2, 0)",
				{property("right hinge", "transform", "Rotation")}
			),
		},
		{root(), left_hinge, left, right_hinge, right}
	)
end

-- backgrounds
do
	local inputs, entities = {
		number("Width", "Paper", 3.4, 1, 6),
		number("Height", "Paper", 1.9, 0.3, 3),
	},
	{root()}

	for i, default in ipairs{
		Color(0.55, 0.16, 0.1, 1),
		Color(0.75, 0.38, 0.2, 1),
		Color(0.85, 0.66, 0.45, 1),
	} do
		local node = "sheet " .. i
		add_inputs(
			inputs,
			{
				color("Sheet " .. i, "Colors", default, {material(node, "Color")}),
				derived(
					"Height " .. i,
					"number",
					("input.Height * %f"):format(1.15 - i * 0.27),
					{option(node, "height")}
				),
			}
		)
		inputs[1].Targets[i] = option(node, "width")
		entities[#entities + 1] = record(
			node,
			"root",
			{
				transform = {Position = Vec3(0, 0, i * 0.4)},
				model = {
					ModelPath = GENERATORS .. "paper_wave.lua",
					ModelOptions = {phase = i * 0.37, folds = 3 + i, swell = 0.28},
					MaterialOverridePath = MATERIALS .. "studio_paper.lua",
				},
			}
		)
	end

	register("paper_waves", "Paper waves", 11, inputs, entities)
end

do
	local inputs, entities = {}, {root()}

	for i, default in ipairs{
		Color(0.42, 0.52, 0.5, 1),
		Color(0.78, 0.55, 0.45, 1),
		Color(0.86, 0.76, 0.66, 1),
	} do
		local node = "arch " .. i
		inputs[i] = color("Arch " .. i, "Colors", default, {material(node, "Color")})
		entities[#entities + 1] = record(
			node,
			"root",
			{
				transform = {Position = Vec3(0, 0, (i - 1) * 0.02)},
				model = {
					ModelPath = GENERATORS .. "set_arch.lua",
					ModelOptions = {
						width = 2.6 - (i - 1) * 0.62,
						height = 2.5 - (i - 1) * 0.36,
						band = 0.3,
						depth = 0.55 - (i - 1) * 0.15,
					},
					MaterialOverridePath = MATERIALS .. "studio_paper.lua",
				},
			}
		)
	end

	inputs[4] = color(
		"Blocks",
		"Colors",
		Color(0.8, 0.68, 0.58, 1),
		{
			material("step", "Color"),
			material("low step", "Color"),
			material("drum", "Color"),
		}
	)
	add_inputs(
		entities,
		{
			block("step", {width = 0.6, depth = 0.6, height = 0.45}, Vec3(-1.25, 0, 0.95)),
			block("low step", {width = 0.6, depth = 0.6, height = 0.22}, Vec3(-0.9, 0, 1.35)),
			block("drum", {round = true, width = 0.64, height = 0.6}, Vec3(1.25, 0, 0.95)),
		}
	)
	register("arches", "Arches and blocks", 12, inputs, entities)
end

-- subjects, and what they stand on
do
	register(
		"plinth",
		"Plinth",
		13,
		{
			color("Color", "Plinth", Color(0.75, 0.75, 0.75, 1), {material("block", "Color")}),
			number("Roughness", "Plinth", 0.6, 0.02, 1, {material("block", "Roughness")}),
			boolean("Round", "Plinth", false, {solid_option("block", "round")}),
			number("Width", "Plinth", 0.45, 0.05, 3, {solid_option("block", "width")}),
			number("Depth", "Plinth", 0.45, 0.05, 3, {solid_option("block", "depth")}),
			number("Height", "Plinth", 0.45, 0.02, 1.5, {solid_option("block", "height")}),
		},
		{root(), block("block")}
	)
	register(
		"stool",
		"Stool",
		14,
		{number("Height", "Stool", 0.65, 0.3, 0.9, {option("stool", "height")})},
		{root(), part("stool", "root", "round_stool")}
	)
end

do
	local FINISHES = {"matte", "satin", "gloss", "brushed metal", "chrome", "glass"}

	local function finish_inputs(node, default)
		return {
			choice("Finish", "Look", default, FINISHES),
			derived(
				"Material",
				"string",
				"input.Finish == 'glass' and 'materials/props/studio_glass.lua' or 'materials/props/studio_object.lua'",
				{property(node, "model", "MaterialOverridePath")}
			),
			derived(
				"Roughness",
				"number",
				"({matte = 0.95, satin = 0.4, gloss = 0.06, ['brushed metal'] = 0.35, chrome = 0.02, glass = 0.02})[input.Finish]",
				{material(node, "Roughness")}
			),
			derived(
				"Metallic",
				"number",
				"(input.Finish == 'chrome' or input.Finish == 'brushed metal') and 1 or 0",
				{material(node, "Metallic")}
			),
		}
	end

	local function on_base()
		return number("Lift", "Object", 0, 0, 2)
	end

	local inputs = finish_inputs("object", "satin")
	add_inputs(
		inputs,
		{
			color("Color", "Look", Color(0.75, 0.72, 0.66, 1), {material("object", "Color")}),
			choice(
				"Form",
				"Object",
				"vase",
				{"bottle", "bowl", "jar", "vase"},
				{option("object", "form")}
			),
			number("Height", "Object", 0.3, 0.03, 1.2, {option("object", "height")}),
			on_base(),
			derived(
				"Place",
				"vec3",
				"Vec3(0, input.Lift, 0)",
				{property("object", "transform", "Position")}
			),
		}
	)
	local object = part("object", "root", "still_life")
	register("still_life", "Still life object", 15, inputs, {root(), object}, true)
	inputs = finish_inputs("ball", "matte")
	add_inputs(
		inputs,
		{
			color("Color", "Look", Color(0.18, 0.18, 0.18, 1), {material("ball", "Color")}),
			number("Radius", "Object", 0.1, 0.02, 0.6, {option("ball", "radius")}),
			on_base(),
			derived(
				"Place",
				"vec3",
				"Vec3(0, input.Lift + input.Radius, 0)",
				{property("ball", "transform", "Position")}
			),
		}
	)
	register(
		"ball",
		"Ball",
		16,
		inputs,
		{root(), shape("ball", "root", "sphere", {segments = 96, rings = 48})},
		true
	)
end

do
	-- the 24 patches of a color chart, in srgb
	local PATCHES = {
		{115, 82, 68},
		{194, 150, 130},
		{98, 122, 157},
		{87, 108, 67},
		{133, 128, 177},
		{103, 189, 170},
		{214, 126, 44},
		{80, 91, 166},
		{193, 90, 99},
		{94, 60, 108},
		{157, 188, 64},
		{224, 163, 46},
		{56, 61, 150},
		{70, 148, 73},
		{175, 54, 60},
		{231, 199, 31},
		{187, 86, 149},
		{8, 133, 161},
		{243, 243, 242},
		{200, 200, 200},
		{160, 160, 160},
		{122, 122, 121},
		{85, 85, 85},
		{52, 52, 52},
	}

	local function linear(value)
		value = value / 255
		return value <= 0.04045 and value / 12.92 or ((value + 0.055) / 1.055) ^ 2.4
	end

	local card = shape(
		"card",
		"head",
		"box",
		{size = Vec3(0.31, 0.21, 0.006)},
		{Color = Color(0.02, 0.02, 0.02, 1), Roughness = 0.9}
	)
	card.components.transform.Position = Vec3(0, 0, -0.02)
	local entities = {root(), part("stand", "root", "light_stand"), record("head", "root", {}), card}

	for i, patch in ipairs(PATCHES) do
		local column, row = (i - 1) % 6, math.floor((i - 1) / 6)
		local node = shape(
			"patch " .. i,
			"head",
			"box",
			{size = Vec3(0.043, 0.043, 0.004)},
			{
				Color = Color(linear(patch[1]), linear(patch[2]), linear(patch[3]), 1),
				Roughness = 0.95,
			}
		)
		-- its front looks where a lamp would shine
		node.components.transform.Position = Vec3((2.5 - column) * 0.049, (1.5 - row) * 0.049, -0.024)
		entities[#entities + 1] = node
	end

	register("color_chart", "Color chart", 17, stand_inputs(1.3, 0), entities)
end

register(
	"person",
	"Person",
	18,
	{
		choice("Character", "Person", "mossman", {"breen", "kleiner", "mossman"}),
		choice(
			"Pose",
			"Person",
			"pose_standing_02",
			{
				"idle_all_01",
				"pose_standing_01",
				"pose_standing_02",
				"pose_standing_03",
				"pose_standing_04",
				"pose_ducking_01",
				"pose_ducking_02",
				"sit",
			},
			{property("body", "still_pose", "Sequence")}
		),
		number("Lift", "Person", 0, -0.5, 1),
		derived(
			"Outfit",
			"string",
			"'outfits/builtin/' .. input.Character .. '_dressed'",
			{property("body", "prefab", "Path")}
		),
		derived(
			"Place",
			"vec3",
			"Vec3(0, input.Lift, 0)",
			{property("body", "transform", "Position")}
		),
	},
	{
		root(),
		record(
			"body",
			"root",
			{
				-- characters have the size of those of source, 0.75 of a real person, and what is on a set is in real meters
				transform = {Rotation = QuatDeg3(0, 180, 0), Scale = Vec3(1, 1, 1) / 0.75},
				prefab = {},
				still_pose = {},
			}
		),
	},
	true
)
register(
	"camera",
	"Camera",
	19,
	{
		number("Focal length", "Lens", 50, 14, 200),
		number("Height", "Tripod", 1.5, 0.2, 3, {option("stand", "height")}),
		number("Tilt", "Tripod", 0, -80, 80),
		derived(
			"Head position",
			"vec3",
			"Vec3(0, input.Height + 0.07, 0)",
			{property("head", "transform", "Position")}
		),
		derived(
			"Head rotation",
			"quat",
			"QuatDeg3(input.Tilt, 0, 0)",
			{property("head", "transform", "Rotation")}
		),
	},
	{
		root(),
		part("stand", "root", "light_stand", {radius = 0.02}),
		record("head", "root", {}),
		shape(
			"body",
			"head",
			"box",
			{size = Vec3(0.14, 0.1, 0.07)},
			{Color = Color(0.02, 0.02, 0.02, 1), Roughness = 0.6}
		),
		(
			function()
				local lens = shape(
					"lens",
					"head",
					"cylinder",
					{radius = 0.035, height = 0.09, segments = 32},
					{Color = Color(0.02, 0.02, 0.02, 1), Roughness = 0.4}
				)
				lens.components.transform = {Position = Vec3(0, 0, -0.08), Rotation = QuatDeg3(90, 0, 0)}
				return lens
			end
		)(),
	}
)
prefab.Register(
		"studio/control_panel",
		{
			info = {Label = "Studio control panel", Spawnable = true, Category = "Studio panel"},
			entities = {
				{guid = "root", components = {studio_panel = {}}},
				record(
					"post",
					"root",
					{
						transform = {Position = Vec3(0, 0.5, 0)},
						model = {
							ModelPath = "models/box.lua",
							ModelOptions = {size = Vec3(0.08, 1, 0.08)},
							MaterialConfig = {Color = Color(0.03, 0.03, 0.035, 1), Roughness = 0.5},
						},
					}
				),
				record(
					"foot",
					"root",
					{
						transform = {Position = Vec3(0, 0.015, 0)},
						model = {
							ModelPath = "models/box.lua",
							ModelOptions = {size = Vec3(0.5, 0.03, 0.4)},
							MaterialConfig = {Color = Color(0.03, 0.03, 0.035, 1), Roughness = 0.5},
						},
					}
				),
				record(
					"case",
					"root",
					{
						transform = {Position = Vec3(0, 1.2, 0), Rotation = QuatDeg3(-25, 0, 0)},
						model = {
							ModelPath = "models/box.lua",
							ModelOptions = {size = Vec3(0.84, 0.6, 0.04)},
							MaterialConfig = {Color = Color(0.03, 0.03, 0.035, 1), Roughness = 0.5},
						},
					}
				),
			},
		}
	).builtin = true
