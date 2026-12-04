local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local props = import("lua/props/props.lua")
local street = import("lua/props/street.lua")
local house_dressing = import("lua/props/house_dressing.lua")
import("lua/saved_views.lua").SetScene()
local UP = Vec3(0, 1, 0)
local ROAD = 7
local SIDEWALK = 3.2
local WALK_Y = 0.145
local FRONT = ROAD / 2 + 0.53 + SIDEWALK
local LENGTH = 84
local PATH = {start = {-LENGTH / 2, 0}, heading = 0, {length = LENGTH}}
local path = street.Path(PATH)
local rad = math.rad
local BANDED = {{"granite_black", 0.3}, {"tile_red", 0.4}, {"granite_black", 0.3}}
local STRIPED = {
	{"granite_black", 0.28},
	{"terrazzo_yellow", 0.04},
	{"tile_red", 0.36},
	{"terrazzo_yellow", 0.04},
	{"granite_black", 0.28},
}
local LINEUP = {
	{
		style = "box",
		material = "plaster_blue",
		entrance = "steps",
		step_finish = BANDED,
	},
	{style = "neoclassic", entrance = "ramp_steps", step_finish = STRIPED},
	{style = "tower", entrance = "apron", step_finish = {{"tile_red", 1}}},
	{style = "brick", entrance = "platform", step_finish = {{"granite_black", 1}}},
	{
		style = "spire",
		width = 3.6,
		entrance = "steps_gap",
		step_finish = {{"granite_pink", 1}},
	},
	{
		style = "aframe",
		width = 5,
		entrance = "steps",
		step_finish = {{"terrazzo_white", 1}},
	},
	{style = "plain", entrance = "ramp_steps", step_finish = {{"granite_light", 1}}},
	{style = "french", entrance = "platform", step_finish = BANDED},
	{style = "iron", entrance = "apron", step_finish = STRIPED},
	{style = "old", entrance = "steps_gap", step_finish = {{"tile_red", 1}}},
	{style = "glass", entrance = "steps", step_finish = {{"granite_black", 1}}},
	{
		style = "plain",
		roof = "setback_gable",
		entrance = "steps",
		step_finish = STRIPED,
	},
	{
		style = "plain",
		roof = "canopy",
		hood = "tile",
		material = "plaster_rose",
		frame_material = "metal_painted_white",
	},
	{
		style = "box",
		roof = "canopy",
		material = "plaster_sky",
		glass_material = "glass_blue",
		frame_material = "metal_matte_black",
	},
	{
		style = "plain",
		roof = "cage",
		hood = "slab",
		material = "plaster_turquoise",
		frame_material = "metal_painted_white",
	},
	{
		style = "old",
		hood = "tile",
		material = "plaster_lilac",
		frame_material = "metal_painted_teal",
	},
}

if _G.house_row then _G.house_row:Remove() end

local root = Entity.New{Name = "house_row", Parent = Entity.World}
root:AddComponent("transform")
_G.house_row = root
local rng = props.Random.New(tonumber(os.getenv("HOUSE_ROW_SEED") or 1))

local function place(model, x, y, z, yaw, config)
	local ent = Entity.New{Name = model, Parent = root}
	local transform = ent:AddComponent("transform")
	transform:SetPosition(Vec3(x, y, z))
	transform:SetRotation(QuatFromAxis(rad(yaw), UP))
	local visual = ent:AddComponent("visual")
	visual:SetModelConfig(config)
	visual:SetModelPath(model)
	local body = ent:AddComponent("rigid_body")
	body:SetMotionType("static")
	body:SetShapeModelConfig(config)
	body:SetShapeModelPath(model)
	return ent
end

local street_model = props.RegisterModel(
	"models/props/street/house_row.lua",
	"street_strip",
	{
		seed = 2,
		path = PATH,
		width = ROAD,
		sidewalk = SIDEWALK,
		sidewalk_material = "paving_bluestone",
		tiled = true,
		age = 0.3,
	}
)
local road = Entity.New{
	Name = street_model,
	Parent = root,
	transform = {Position = Vec3(0, 0, 0)},
	rigid_body = {ShapeModelPath = street_model, MotionType = "static"},
}
road:AddComponent("visual"):SetModelPath(street_model)
shapes.Box{
	Name = "house_row_ground",
	Parent = root,
	Position = Vec3(0, -0.5, 0),
	Size = Vec3(LENGTH + 40, 1, 80),
	Material = Material.FromConfig{Color = Color(0.32, 0.31, 0.29, 1), Roughness = 0.9, Metallic = 0},
	RigidBody = {MotionType = "static", Friction = 0.8},
}

local function row(side, configs)
	local at = 2

	for i, config in ipairs(configs) do
		config.seed = config.seed or side * 100 + i
		local width = config.width or rng:Range(3.6, 5.2)
		config.width = width - 0.02
		config.sign = false
		config.age = config.age or rng:Choose{0, 0.25, 0.5, 0.75}
		local s = at + width / 2

		if at + width > LENGTH - 2 then break end

		local x, z, heading = path:Point(s, side * FRONT)
		local frame = {x = x, z = z, yaw = -math.deg(heading) + (side < 0 and 180 or 0)}
		local a = rad(frame.yaw)
		place(props.GetGeneratorPath("tube_house"), x, WALK_Y, z, frame.yaw, config)

		house_dressing.Dress(
			config,
			function(category, preset, lx, y, lz, yaw, prop_config)
				return place(
					props.GetModelPath(category, preset),
					frame.x + lx * math.cos(a) + lz * math.sin(a),
					WALK_Y + (y or 0),
					frame.z - lx * math.sin(a) + lz * math.cos(a),
					frame.yaw + yaw,
					prop_config
				)
			end,
			rng
		)

		at = at + width
	end
end

row(1, LINEUP)
local random_row = {}
local STYLES = {
	"plain",
	"plain",
	"french",
	"neoclassic",
	"box",
	"tower",
	"brick",
	"spire",
	"aframe",
	"old",
	"iron",
	"glass",
}

for i = 1, 16 do
	random_row[i] = {style = rng:Choose(STYLES)}
end

row(-1, random_row)
local cam = render3d.GetCamera()
cam:SetPosition(Vec3(-LENGTH / 2 + 6, 1.7, 0))
cam:SetAngles(Deg3(5, -60, 0))
return root
