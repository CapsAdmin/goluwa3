local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local foliage = import("lua/foliage/foliage.lua")
local props = import("lua/props/props.lua")
local street = import("lua/props/street.lua")
import("lua/saved_views.lua").SetScene()
local UP = Vec3(0, 1, 0)
local ROAD = 7
local SIDEWALK = 4.2
local CURB = 0.26 + 0.27
local WALK_Y = 0.145
local FRONT = ROAD / 2 + CURB + SIDEWALK
local TREE_D = ROAD / 2 + CURB + 0.9
local POLE_D = ROAD / 2 + CURB + 0.35
local DEPTH = 12
local PATH = {
	start = {-40, 0},
	heading = 0,
	{length = 56},
	{radius = 11, angle = -90},
	{length = 40},
}
local path = street.Path(PATH)
local rng = props.Random.New(7)
local sin, cos, rad = math.sin, math.cos, math.rad

if _G.street_scene then _G.street_scene:Remove() end

local root = Entity.New{Name = "street_scene", Parent = Entity.World}
root:AddComponent("transform")
_G.street_scene = root

local function place(model, x, y, z, yaw, scale, config)
	if config then
		local entry = props.models[model]
		local merged = {}

		for key, value in pairs(entry.config) do
			merged[key] = value
		end

		for key, value in pairs(config) do
			merged[key] = value
		end

		model = props.RegisterModel(
			model:gsub("%.lua$", "") .. "_" .. props.Serialize(config):gsub("[^%w]", "_") .. ".lua",
			entry.generator,
			merged
		)
	end

	local ent = Entity.New{Name = model, Parent = root}
	local transform = ent:AddComponent("transform")
	transform:SetPosition(Vec3(x, y, z))
	transform:SetRotation(QuatFromAxis(rad(yaw or 0), UP))

	if scale then transform:SetScale(Vec3(scale, scale, scale)) end

	ent:AddComponent("visual"):SetModelPath(model)
	return ent
end

local function to_world(frame, lx, lz)
	local a = rad(frame.yaw)
	return frame.x + lx * cos(a) + lz * sin(a), frame.z - lx * sin(a) + lz * cos(a)
end

local TREE_STATIONS = {
	{1, 8},
	{1, 22},
	{1, 36},
	{1, 50},
	{1, 69},
	{1, 82},
	{1, 96},
	{1, 109},
	{-1, 10},
	{-1, 25},
	{-1, 40},
	{-1, 87},
	{-1, 101},
}
local heave = {}

for _, station in ipairs(TREE_STATIONS) do
	local x, z = path:Point(station[2], station[1] * TREE_D)
	heave[#heave + 1] = {x, z, 1.8, 0.015 + station[2] % 3 * 0.012}
end

local STREET = {
	seed = 4,
	path = PATH,
	width = ROAD,
	sidewalk = SIDEWALK,
	sidewalk_material = "paving_bluestone",
	tiled = true,
	settle = 0.045,
	heave = heave,
	tile_tilt = 0.02,
	tile_jitter = 0.005,
	tile_gap = 0.006,
	tile_cracked = 0.08,
	tile_missing = 0.03,
	stone_tilt = 0.012,
	stone_sink = 0.01,
	rut_depth = 0.005,
	dip_depth = 0.004,
	age = 0.4,
}
local street_config = props.Resolve("street_strip", STREET)

local function ground(x, z)
	return WALK_Y + street.GroundLift(street_config, path, x, z)
end

local age_rng = props.Random.New(11)

local function prop(frame, category, preset, lx, lz, yaw, y, config)
	local x, z = to_world(frame, lx, lz)
	local ent = place(
		props.GetModelPath(category, preset),
		x,
		y or ground(x, z),
		z,
		frame.yaw + (yaw or 0),
		nil,
		config
	)
	ent.visual:SetWeathering(age_rng:Range(0.1, 0.7))
	return ent
end

local function plant(frame, preset, lx, lz, yaw, y, scale)
	local x, z = to_world(frame, lx, lz)
	return place(
		foliage.GetModelPath("plants", preset),
		x,
		y or ground(x, z),
		z,
		frame.yaw + (yaw or 0),
		scale
	)
end

local function along(s, d, side)
	local x, z, h = path:Point(s, d)
	return {x = x, z = z, yaw = -math.deg(h) + (side < 0 and 180 or 0)}
end

local street_model = props.RegisterModel("models/props/street/street_scene.lua", "street_strip", STREET)
local road = Entity.New{
	Name = street_model,
	Parent = root,
	transform = {Position = Vec3(0, 0, 0)},
	rigid_body = {ShapeModelPath = street_model, MotionType = "static"},
}
road:AddComponent("visual"):SetModelPath(street_model)
shapes.Box{
	Name = "street_scene_ground",
	Parent = root,
	Position = Vec3(0, -0.5, -10),
	Size = Vec3(160, 1, 140),
	Material = shapes.Material{Color = Color(0.32, 0.31, 0.29, 1), Roughness = 0.9, Metallic = 0},
	RigidBody = {MotionType = "static", Friction = 0.8},
}
local WALLS = {
	"plaster_cream",
	"plaster_yellow",
	"plaster_white",
	"plaster_grey",
	"plaster_blue",
	"plaster_pink",
	"plaster_green",
	"plaster_ochre",
}
local SIGNS = {
	"plastic_red",
	"plastic_blue",
	"plastic_white",
	"canvas_yellow",
	"canvas_green",
	"plastic_periwinkle",
}
local DOORS = {
	"door_bars_inox",
	"door_bars_painted",
	"door_shutter",
	"door_shutter_half",
	"door_scissor",
	"door_glass",
}
local houses = {}

local function frontage(side, edge, from, trim)
	local property = path:Offset(side * FRONT)
	local p, q = property[edge], property[edge + 1]
	local dx, dz = q[1] - p[1], q[2] - p[2]
	local length = math.sqrt(dx * dx + dz * dz)
	local to = length - trim
	dx, dz = dx / length, dz / length
	local yaw = -math.deg(math.atan2(dz, dx)) + (side < 0 and 180 or 0)
	local at = from

	while to - at > 2.5 do
		local width = math.min(rng:Range(3.6, 5.4), to - at)

		if to - at - width < 3.2 then width = to - at end

		local center = at + width / 2
		local house = {
			x = p[1] + dx * center,
			z = p[2] + dz * center,
			yaw = yaw,
			width = width,
			side = side,
			config = {
				seed = #houses + 1,
				width = width - 0.02,
				floors = rng:Int(3, 6),
				material = rng:Choose(WALLS),
				roof = rng:Choose{"flat", "flat", "gable", "setback"},
				railing = rng:Choose{"bars", "bars", "wall"},
				balconies = rng:Range(0.4, 1),
				louvers = rng:Range(0, 0.7),
				sign = rng:Next() < 0.65,
				sign_material = rng:Choose(SIGNS),
				frame_material = rng:Choose{"wood_varnished", "wood_varnished", "aluminium_white"},
				rail_material = rng:Choose{"metal_polished", "metal_polished", "metal_painted_green"},
				floor_material = rng:Choose{"terrazzo_white", "terrazzo_red", "paving_terracotta"},
				age = rng:Choose{0, 0.25, 0.5, 0.75},
			},
		}
		houses[#houses + 1] = house
		at = at + width
	end
end

frontage(1, 1, 0, 0)
frontage(1, 2, 0, 0)
frontage(-1, 1, 0, DEPTH)
frontage(-1, 2, 0, 0)
local POTS = {
	pot_urn_blue = {
		{"trees", "cycad_b", 0.42},
		{"plants", "dong_a", 0.3},
		{"plants", "fern_a", 0.4},
	},
	pot_urn_celadon = {
		{"plants", "dong_b", 0.4},
		{"trees", "cycad_b", 0.55},
		{"plants", "bush_b", 0.3},
	},
	pot_urn_brown = {{"plants", "fern_b", 0.35}, {"plants", "lupines_a", 0.9}},
	pot_terracotta = {
		{"plants", "daisies_a", 1},
		{"plants", "poppies_a", 1},
		{"plants", "fern_a", 0.3},
	},
	pot_terracotta_large = {
		{"plants", "bush_a", 0.3},
		{"plants", "juniper_a", 0.5},
		{"trees", "banana_c", 0.22},
	},
	pot_bowl_bonsai = {{"plants", "juniper_a", 0.32}},
	pot_bowl_terracotta = {{"plants", "lupines_b", 1}, {"plants", "daisies_b", 1.2}},
	pot_plastic_black = {{"plants", "poppies_b", 1}, {"plants", "daisies_a", 1}},
	planter_square_concrete = {{"plants", "fern_b", 0.45}, {"plants", "bush_b", 0.28}},
}
local POT_NAMES = {}

for name in pairs(POTS) do
	POT_NAMES[#POT_NAMES + 1] = name
end

table.sort(POT_NAMES)

local function potted(frame, lx, lz, name)
	name = name or rng:Choose(POT_NAMES)
	prop(frame, "garden", name, lx, lz, rng:Range(0, 360))
	local entry = props.presets.garden[name]
	local config = props.Resolve(entry.generator, entry.config)
	local choice = rng:Choose(POTS[name])
	local x, z = to_world(frame, lx, lz)
	local scale = choice[3] * rng:Range(0.85, 1.15)
	place(
		foliage.GetModelPath(choice[1], choice[2]),
		x,
		WALK_Y + config.height - config.soil + 0.005,
		z,
		rng:Range(0, 360),
		scale
	)
end

local SHEETS = {"awning_sheet_red", "awning_sheet_blue"}
local CANVAS = {"awning_red_stripes", "awning_green_stripes"}

for _, house in ipairs(houses) do
	local config = house.config
	place(
		props.GetModelPath("building", "house_cream"),
		house.x,
		WALK_Y,
		house.z,
		house.yaw,
		nil,
		config
	)
	local resolved = props.Resolve("tube_house", config)
	local inner = resolved.width - 2 * resolved.pier
	house.inner = inner
	house.top = resolved.ground + (resolved.floors - 1) * resolved.floor_height
	house.ground = resolved.ground
	prop(house, "street", "ramp_house", inner / 2 - resolved.ramp / 2, 0, 0)
	prop(
		house,
		"building",
		rng:Choose(DOORS),
		0,
		0.05,
		0,
		WALK_Y + resolved.plinth,
		{width = inner, height = resolved.opening - resolved.plinth}
	)

	for k = 1, resolved.floors - 1 do
		if rng:Next() < 0.4 then
			prop(
				house,
				"building",
				rng:Choose{"ac_unit", "ac_unit", "ac_unit_old"},
				rng:Sign() * (inner / 2 - 0.5),
				0,
				0,
				WALK_Y + resolved.ground + (k - 1) * resolved.floor_height + 2.62
			)
		end
	end

	local roof = WALK_Y + house.top + (config.roof == "setback" and resolved.floor_height or 0)

	if rng:Next() < 0.7 then
		prop(
			house,
			"building",
			rng:Choose{"water_tank", "water_tank", "water_tank_upright"},
			rng:Range(-0.4, 0.4),
			resolved.depth - rng:Range(4.5, 6.5),
			90,
			roof
		)
	end

	if config.sign and rng:Next() < 0.35 then
		prop(
			house,
			"building",
			rng:Choose(CANVAS),
			0,
			-0.1,
			0,
			WALK_Y + resolved.opening - 0.85,
			{width = inner}
		)
	elseif not config.sign and rng:Next() < 0.4 then
		prop(house, "building", rng:Choose(SHEETS), 0, 0, 0, WALK_Y, {width = resolved.width})
	end
end

local function cafe_inox(house)
	local z = -2
	prop(house, "furniture", "umbrella_white", -1.2, z, 90)
	prop(house, "furniture", "table_inox_120", 0.2, z, 5)
	prop(house, "furniture", "stool_inox", -0.7, z + 0.6, 0)
	prop(house, "furniture", "stool_inox_low", 1.0, z + 0.55, 0)
	prop(house, "furniture", "stool_inox", 0.9, z - 0.65, 0)
	prop(house, "household", "tissue_box_rattan", 0.4, z - 0.05, 15, WALK_Y + 0.62)
	prop(house, "household", "bin_red", -0.2, z + 0.35, 30)
end

local function chairs_around(frame, lx, lz, count, chair)
	prop(frame, "furniture", "table_plastic_blue", lx, lz, rng:Range(-8, 8))

	for i = 1, count do
		local angle = (i - 1) / count * math.pi * 2 + rng:Range(-0.3, 0.3)
		local reach = rng:Range(0.55, 0.7)
		local dx, dz = math.sin(angle), math.cos(angle)
		prop(
			frame,
			"furniture",
			chair or "chair_plastic_blue",
			lx + dx * reach,
			lz + dz * reach,
			math.deg(angle) + rng:Range(-15, 15)
		)
	end
end

local function cafe_plastic(house)
	local z = -2.2
	prop(house, "furniture", "umbrella_red_stripes", -1.3, z - 0.5, -60)
	chairs_around(house, 0.4, z + 0.2, 4, rng:Choose{"chair_plastic_blue", "chair_plastic_red"})
	prop(house, "household", "tissue_box_rattan", 0.5, z + 0.15, -10, WALK_Y + 0.5)
	prop(house, "household", "bin_blue", 1.8, z + 1.1, 80)
end

local function stall(house)
	prop(house, "furniture", "umbrella_magenta", 0.5, -2.2, 100)
	prop(house, "furniture", "stool_red_tall", -0.1, -1.7, 12)
	prop(house, "furniture", "stool_red_low", 1.1, -1.5, -20)
	prop(house, "furniture", "umbrella_base_bucket", -1.2, -1.1, 0)
	prop(house, "household", "crate_black", 1.6, -1.0, 8)
	prop(house, "household", "crate_red", 1.6, -1.0, -5, WALK_Y + 0.28)
end

local function bench(house)
	prop(house, "furniture", "stone_bench_red", 0, -1.1, 0)
	prop(house, "furniture", "umbrella_base_cast", -1.6, -1.2, 0)
end

local function garden(house)
	local half = house.inner / 2

	for i = 1, rng:Int(2, 4) do
		potted(house, -half + 0.3 + (i - 1) * 0.55, -0.95)
	end

	potted(house, half - 0.35, -0.95)
end

local function chores(house)
	prop(house, "household", "basin_red", -0.6, -1.0, rng:Range(0, 360))
	prop(house, "household", "bucket_white", -1.1, -0.9, rng:Range(0, 360))
	potted(house, house.inner / 2 - 0.3, -0.9)
end

local KITS = {cafe_inox, cafe_plastic, stall, bench, garden, garden, chores}

for _, house in ipairs(houses) do
	if rng:Next() < 0.75 then rng:Choose(KITS)(house) end

	if house.config.sign and rng:Next() < 0.3 then
		prop(
			house,
			"furniture",
			rng:Choose{"sign_stand_red", "sign_stand_blue"},
			rng:Sign() * (house.width / 2 - 0.4),
			-1.6,
			90 + rng:Range(-10, 10)
		)
	end

	if rng:Next() < 0.12 then
		prop(house, "household", "brick", rng:Range(-1, 1), -1.8, rng:Range(0, 360))
	end
end

do
	local cx, cz = 15, -11

	for _, spot in ipairs{
		{18, 37},
		{18, 52},
		{20.6, 30},
		{20.6, 45},
		{20.6, 60},
		{23.2, 37},
		{23.2, 53},
	} do
		local angle = rad(spot[2])
		local frame = {
			x = cx + math.cos(angle) * spot[1],
			z = cz + math.sin(angle) * spot[1],
			yaw = rng:Range(0, 360),
		}
		chairs_around(frame, 0, 0, rng:Int(3, 5))
	end

	for _, spot in ipairs{{19.3, 33}, {19.3, 56}, {22, 45}} do
		local angle = rad(spot[2])
		local x, z = cx + math.cos(angle) * spot[1], cz + math.sin(angle) * spot[1]
		place(
			props.GetModelPath("furniture", rng:Choose{"umbrella_blue", "umbrella_white"}),
			x,
			ground(x, z),
			z,
			rng:Range(0, 360)
		)
	end
end

for _, bed in ipairs{{1, 32.5}, {1, 46.5}, {-1, 14}, {-1, 29}, {-1, 97.5}} do
	local frame = along(bed[2], bed[1] * TREE_D, bed[1])
	prop(frame, "garden", "bed_brick", 0, 0, 0)

	for i = 1, 6 do
		local x = -0.95 + (i - 1) * 0.38 + rng:Range(-0.08, 0.08)
		local z = rng:Range(-0.2, 0.2)
		local x_world, z_world = to_world(frame, x, z)
		local choice = rng:Choose{
			{"fern_a", 0.3, 0.45},
			{"fern_b", 0.3, 0.4},
			{"daisies_a", 0.9, 1.3},
			{"lupines_a", 0.8, 1.1},
			{"dong_b", 0.22, 0.32},
		}
		place(
			foliage.GetModelPath("plants", choice[1]),
			x_world,
			ground(x_world, z_world) + 0.11,
			z_world,
			rng:Range(0, 360),
			rng:Range(choice[2], choice[3])
		)
	end
end

for _, station in ipairs(TREE_STATIONS) do
	local side, s = station[1], station[2]
	local frame = along(s, side * TREE_D, side)
	prop(frame, "street", "tree_planter", 0, 0, 0)
	place(
		foliage.GetModelPath("trees", "oak_whitewash"),
		frame.x,
		ground(frame.x, frame.z) + 0.14,
		frame.z,
		s * 37,
		0.6 + (s % 3) * 0.06
	)

	if s % 2 == 0 then
		prop(
			frame,
			"furniture",
			rng:Choose{"stone_bench_red", "stone_bench_green", "stone_bench_square"},
			1.45,
			0,
			180
		)
	end
end

for _, s in ipairs{19, 100} do
	local frame = along(s, -(ROAD / 2 + 0.33), -1)
	prop(frame, "street", "ramp_curb", 0, 0, 0, 0.004)
end

local function power_line(side, stations, drop_side, name)
	local points = {}

	for _, s in ipairs(stations) do
		local x, z = path:Point(s, side * POLE_D)
		points[#points + 1] = {x, 0, z}
	end

	local drops = {}

	for _, house in ipairs(houses) do
		if house.side == drop_side then
			local best, nearest = math.huge, 1

			for index, p in ipairs(points) do
				local d = (p[1] - house.x) ^ 2 + (p[3] - house.z) ^ 2

				if d < best then best, nearest = d, index end
			end

			if best < 14 ^ 2 then
				local x, z = to_world(house, rng:Range(-1, 1), 0)
				drops[#drops + 1] = {nearest, x, house.ground + rng:Range(0.4, 1.4), z}
			end
		end
	end

	place(
		props.RegisterModel(
			"models/props/street/street_scene_" .. name .. ".lua",
			"power_line",
			{
				seed = side > 0 and 2 or 3,
				points = points,
				drops = drops,
				face = side,
				cables = side > 0 and 30 or 14,
				age = 0.6,
			}
		),
		0,
		WALK_Y,
		0
	)
end

power_line(1, {1, 15, 29, 43, 57, 64.6, 75, 89, 103}, 1, "power")
power_line(-1, {3, 18, 33, 48, 60, 69, 80, 94, 108}, -1, "power_far")
weather.SetSunDirection(Vec3(-0.45, 0.75, -0.48):GetNormalized())
weather.SetWind(Vec3(2, 0, 0.6))
weather.SetGroundDust(0.6)
local cam = render3d.GetCamera()
cam:SetPosition(Vec3(-6, 1.7, -2.5))
cam:SetAngles(Deg3(-6, -20, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())
	rig.player_input:SyncFromCamera(cam)
end

return root
