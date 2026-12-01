local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local foliage = import("lua/foliage/foliage.lua")
local props = import("lua/props/props.lua")
import("lua/saved_views.lua").SetScene()
local UP = Vec3(0, 1, 0)
local LENGTH = 40
local ROAD = 7
local SIDEWALK = 4.2
local CURB = 0.26 + 0.27
local WALK_Y = 0.145
local FRONT = ROAD / 2 + CURB + SIDEWALK
local OPENING = 3.2
local STEP = 0.15

if _G.street_scene then _G.street_scene:Remove() end

local root = Entity.New{Name = "street_scene", Parent = Entity.World}
root:AddComponent("transform")
_G.street_scene = root

local function place(path, x, y, z, yaw, scale, config)
	if config then
		local entry = props.models[path]
		local merged = {}

		for key, value in pairs(entry.config) do
			merged[key] = value
		end

		for key, value in pairs(config) do
			merged[key] = value
		end

		path = props.RegisterModel(
			path:gsub("%.lua$", "") .. "_" .. props.Serialize(config):gsub("[^%w]", "_") .. ".lua",
			entry.generator,
			merged
		)
	end

	local ent = Entity.New{Name = path, Parent = root}
	local transform = ent:AddComponent("transform")
	transform:SetPosition(Vec3(x, y, z))
	transform:SetRotation(QuatFromAxis(math.rad(yaw or 0), UP))

	if scale then transform:SetScale(Vec3(scale, scale, scale)) end

	ent:AddComponent("visual"):SetModelPath(path)
	return ent
end

local function prop(category, preset, x, z, yaw, y)
	return place(props.GetModelPath(category, preset), x, y or WALK_Y, z, yaw)
end

local function block(name, position, size, color, roughness)
	return shapes.Box{
		Name = "street_scene_" .. name,
		Parent = root,
		Position = position,
		Size = size,
		Material = shapes.Material{Color = color, Roughness = roughness or 0.9, Metallic = 0},
		RigidBody = {MotionType = "static", Friction = 0.8},
	}
end

local street = props.RegisterModel(
	"models/props/street/street_scene.lua",
	"street_strip",
	{
		seed = 4,
		path = {start = {-LENGTH / 2, 0}, heading = 0, {length = LENGTH}},
		width = ROAD,
		sidewalk = SIDEWALK,
		sidewalk_material = "paving_bluestone",
		age = 0.4,
	}
)
local road = Entity.New{
	Name = street,
	Parent = root,
	transform = {Position = Vec3(0, 0, 0)},
	rigid_body = {ShapeModelPath = street, MotionType = "static"},
}
road:AddComponent("visual"):SetModelPath(street)
block("ground", Vec3(0, -0.5, 0), Vec3(LENGTH + 40, 1, 80), Color(0.32, 0.31, 0.29, 1))
local HOUSES = {
	{
		width = 4.2,
		height = 7.5,
		color = Color(0.78, 0.74, 0.62, 1),
		sign = Color(0.92, 0.82, 0.25, 1),
		door = "door_bars_inox",
	},
	{
		width = 4.8,
		height = 10,
		color = Color(0.62, 0.66, 0.68, 1),
		sign = Color(0.85, 0.2, 0.15, 1),
		door = "door_shutter_half",
	},
	{
		width = 3.8,
		height = 6.8,
		color = Color(0.72, 0.68, 0.64, 1),
		door = "door_glass",
	},
	{
		width = 5.2,
		height = 11.5,
		color = Color(0.85, 0.83, 0.78, 1),
		sign = Color(0.2, 0.45, 0.75, 1),
		door = "door_shutter",
	},
	{
		width = 4.4,
		height = 8.5,
		color = Color(0.6, 0.58, 0.52, 1),
		door = "door_scissor",
	},
}
local x = -LENGTH / 2 + 3

for i, house in ipairs(HOUSES) do
	local w, h = house.width, house.height
	local cx = x + w / 2
	local depth = 12
	local interior = Color(house.color.r * 0.35, house.color.g * 0.35, house.color.b * 0.35, 1)
	block(
		i .. "_upper",
		Vec3(cx, (OPENING + h) / 2, FRONT + depth / 2),
		Vec3(w, h - OPENING, depth),
		house.color
	)
	block(
		i .. "_back",
		Vec3(cx, OPENING / 2, FRONT + depth - 0.5),
		Vec3(w, OPENING, 1),
		interior
	)

	for _, side in ipairs{-1, 1} do
		block(
			i .. "_pillar" .. side,
			Vec3(cx + side * (w / 2 - 0.15), OPENING / 2, FRONT + depth / 2),
			Vec3(0.3, OPENING, depth),
			house.color
		)
	end

	block(
		i .. "_floor",
		Vec3(cx, (WALK_Y + STEP * 2) / 2, FRONT + depth / 2),
		Vec3(w - 0.6, WALK_Y + STEP * 2, depth),
		Color(0.5, 0.48, 0.45, 1),
		0.6
	)
	local ramp = 1.1
	local steps_left, steps_right = cx - w / 2 + 0.3, cx + w / 2 - 0.3 - ramp

	for k = 1, 2 do
		block(
			i .. "_step" .. k,
			Vec3(
				(steps_left + steps_right) / 2,
				(WALK_Y + STEP * k) / 2,
				FRONT - (3 - k) * 0.3 + 0.15
			),
			Vec3(steps_right - steps_left, WALK_Y + STEP * k, 0.3),
			Color(0.55, 0.53, 0.5, 1),
			0.7
		)
	end

	prop("street", "ramp_house", steps_right + ramp / 2, FRONT, 0)
	place(
		props.GetModelPath("building", house.door),
		cx,
		WALK_Y + STEP * 2,
		FRONT + 0.05,
		0,
		nil,
		{width = w - 0.6, height = OPENING - STEP * 2}
	)

	if house.sign then
		block(
			i .. "_sign",
			Vec3(cx, OPENING + 0.55, FRONT - 0.04),
			Vec3(w - 0.2, 0.9, 0.08),
			house.sign,
			0.5
		)
	end

	block(
		i .. "_balcony",
		Vec3(cx, OPENING + 1.6, FRONT - 0.4),
		Vec3(w - 0.4, 0.12, 0.8),
		house.color
	)
	x = x + w + 0.05
end

block(
	"brick_wall",
	Vec3(x + 3, 1.1, FRONT + 0.15),
	Vec3(6, 2.2, 0.3),
	Color(0.52, 0.27, 0.2, 1)
)
block(
	"brick_wall_cap",
	Vec3(x + 3, 2.25, FRONT + 0.15),
	Vec3(6.1, 0.1, 0.36),
	Color(0.6, 0.58, 0.54, 1)
)
block("lot_wall", Vec3(x + 6, 3, FRONT + 6), Vec3(0.3, 6, 12), Color(0.6, 0.6, 0.57, 1))
local TREE_Z = ROAD / 2 + CURB + 0.9
local POLE_Z = ROAD / 2 + CURB + 0.35
local drops = {}
local house_x = -LENGTH / 2 + 3

for i, house in ipairs(HOUSES) do
	local center = house_x + house.width / 2
	drops[#drops + 1] = {
		center < -6 and
		1 or
		center < 7 and
		2 or
		3,
		center,
		OPENING + 2.2 + (
			i % 2
		) * 0.8,
		FRONT,
	}
	house_x = house_x + house.width + 0.05
end

local power = props.RegisterModel(
	"models/props/street/street_scene_power.lua",
	"power_line",
	{
		seed = 2,
		points = {{-20.5, 0, POLE_Z}, {-6.5, 0, POLE_Z}, {7.5, 0, POLE_Z}, {21, 0, POLE_Z}},
		drops = drops,
		age = 0.6,
	}
)
place(power, 0, WALK_Y, 0)

for i, tree_x in ipairs{-17, 0.5, 11} do
	prop("street", "tree_planter", tree_x, TREE_Z, 0)
	place(
		foliage.GetModelPath("trees", "oak_whitewash"),
		tree_x,
		WALK_Y + 0.14,
		TREE_Z,
		i * 70,
		0.7
	)
	prop(
		"furniture",
		i == 2 and "stone_bench_square" or "stone_bench_red",
		tree_x + 1.45,
		TREE_Z,
		180
	)
end

prop("street", "tree_grate", 17, TREE_Z, 0)
prop("furniture", "stone_bench_green", 15.5, TREE_Z, 180)
prop("street", "ramp_curb", -12.5, ROAD / 2 + 0.33, 0, 0.004)
place(foliage.GetModelPath("trees", "oak_whitewash"), 17, WALK_Y + 0.03, TREE_Z, 200, 0.6)
local SHOP = -LENGTH / 2 + 3 + 4.2 + 0.05 + 2.4
local z = FRONT - 2.0
prop("furniture", "umbrella_white", SHOP - 1.2, z, 90)
prop("furniture", "table_inox_120", SHOP + 0.2, z, 5)
prop("furniture", "stool_inox", SHOP - 0.7, z + 0.6, 0)
prop("furniture", "stool_inox_low", SHOP + 1.0, z + 0.55, 0)
prop("furniture", "stool_inox", SHOP + 0.9, z - 0.65, 0)
prop("household", "tissue_box_rattan", SHOP + 0.4, z - 0.05, 15, WALK_Y + 0.62)
prop("household", "bin_red", SHOP - 0.2, z + 0.35, 30)
local CAFE = SHOP + 5.5
prop("furniture", "umbrella_red_stripes", CAFE - 0.9, z - 0.5, -60)
prop("furniture", "table_plastic_blue", CAFE + 0.4, z + 0.2, 2)
prop("household", "tissue_box_rattan", CAFE + 0.5, z + 0.15, -10, WALK_Y + 0.5)

for i, offset in ipairs{{-0.25, -0.45}, {1.05, 0.3}, {0.2, 0.85}, {-0.4, 0.55}} do
	prop(
		"furniture",
		i % 2 == 0 and "stool_red_low" or "stool_blue_low",
		CAFE + 0.4 + offset[1],
		z + 0.2 + offset[2],
		i * 23
	)
end

prop("household", "bin_blue", CAFE + 1.8, z + 1.1, 80)
prop("household", "bin_red", CAFE + 2.15, z + 0.9, 10)
prop("furniture", "umbrella_base_bucket", CAFE - 1.6, z + 1.2, 0)
prop("furniture", "umbrella_magenta", CAFE + 7, z + 0.2, 100)
prop("furniture", "stool_red_tall", CAFE + 6.4, z + 0.7, 12)
prop("furniture", "stool_red_low", CAFE + 7.6, z + 0.9, -20)
prop("furniture", "stone_bench_red", 12, FRONT - 0.5, 180)
prop("furniture", "umbrella_base_cast", 14.5, FRONT - 0.8, 0)
weather.SetSunDirection(Vec3(-0.45, 0.75, -0.48):GetNormalized())
weather.SetWind(Vec3(2, 0, 0.6))
local cam = render3d.GetCamera()
cam:SetPosition(Vec3(-6, 1.7, -2.5))
cam:SetAngles(Deg3(-6, -20, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())
	rig.player_input:SyncFromCamera(cam)
end

return root
