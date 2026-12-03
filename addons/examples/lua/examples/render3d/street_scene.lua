local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local foliage = import("lua/foliage/foliage.lua")
local anchors = import("lua/foliage/anchors.lua")
local props = import("lua/props/props.lua")
local street = import("lua/props/street.lua")
local shop_signs = import("lua/examples/render3d/street_scene/shop_signs.lua")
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
local LED_PITCH = 0.01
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
			model:gsub("%.lua$", "") .. "_" .. table.serialize_sorted(config):gsub("[^%w]", "_") .. ".lua",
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
	{1, 12},
	{1, 22},
	{1, 26},
	{1, 36},
	{1, 40},
	{1, 50},
	{1, 59.5},
	{1, 69},
	{1, 78.5},
	{1, 82},
	{1, 92.5},
	{1, 96},
	{1, 109},
	{-1, 10},
	{-1, 21},
	{-1, 25},
	{-1, 36},
	{-1, 40},
	{-1, 52},
	{-1, 77},
	{-1, 87},
	{-1, 91},
	{-1, 101},
	{-1, 105},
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
	heave = heave,
	age = 0.4,
}
local street_config = props.Resolve("street_strip", STREET)

local function ground(x, z)
	return WALK_Y + street.GroundLift(street_config, path, x, z)
end

local age_rng = props.Random.New(11)
local RAILING_SEGMENT = 1.1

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
local HOUSE_STYLES = {
	{
		name = "plain",
		floors = {3, 6},
		roofs = {"flat", "flat", "gable", "setback", "frame"},
		overhang = 0.4,
	},
	{
		name = "plain",
		floors = {4, 6},
		roofs = {"flat", "setback", "terrace"},
		overhang = 0.6,
	},
	{
		name = "french",
		floors = {4, 7},
		roofs = {"terrace", "flat", "setback", "hip"},
		overhang = 0.5,
		walls = {"plaster_white", "plaster_cream", "plaster_yellow", "plaster_pink"},
	},
	{
		name = "glass",
		floors = {5, 7},
		roofs = {"frame", "flat", "terrace"},
		overhang = 0.5,
		walls = {"plaster_grey", "plaster_white"},
	},
	{
		name = "old",
		floors = {3, 5},
		roofs = {"hip", "gable", "flat"},
		overhang = 0.3,
		walls = {"plaster_yellow", "plaster_ochre", "plaster_cream"},
	},
	{
		name = "iron",
		floors = {4, 6},
		roofs = {"flat", "terrace", "setback"},
		overhang = 0.6,
	},
}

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
				balconies = rng:Range(0.4, 1),
				louvers = rng:Range(0, 0.7),
				sign = rng:Next() < 0.65,
				sign_material = rng:Choose(SIGNS),
				frame_material = rng:Choose{"wood_varnished", "wood_varnished", "aluminium_white"},
				rail_material = rng:Choose{"metal_polished", "metal_polished", "metal_painted_green"},
				floor_material = rng:Choose{"terrazzo_white", "terrazzo_red", "paving_terracotta"},
				age = rng:Choose{0, 0.25, 0.5, 0.75, 1},
			},
		}
		house.shop, house.config.sign = house.config.sign, false
		local style = HOUSE_STYLES[rng:Int(1, #HOUSE_STYLES)]

		while
			houses[#houses] and
			houses[#houses].config.style == style.name and
			rng:Next() < 0.7
		do
			style = HOUSE_STYLES[rng:Int(1, #HOUSE_STYLES)]
		end

		house.config.style = style.name
		house.config.floors = rng:Int(style.floors[1], style.floors[2])
		house.config.roof = rng:Choose(style.roofs)
		house.config.material = rng:Choose(style.walls or WALLS)
		house.config.overhang = rng:Next() < style.overhang and rng:Range(0.4, 1) or 0

		if style.name == "plain" then
			house.config.railing = rng:Choose{"bars", "bars", "wall", "screen"}
		end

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
	house.opening = resolved.opening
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
	local attach = props.Build("tube_house", config).anchors
	house.attach = attach

	for _, run in ipairs(attach.railings) do
		local dx, dz = run[3] - run[1], run[4] - run[2]
		local length = math.sqrt(dx * dx + dz * dz)
		local count = math.max(1, math.floor(length / RAILING_SEGMENT + 0.5))
		local yaw = math.deg(math.atan2(-dz, dx))

		for i = 0, count - 1 do
			local t = (i + 0.5) / count
			prop(
				house,
				"building",
				"railing_segment",
				run[1] + dx * t,
				run[2] + dz * t,
				yaw,
				WALK_Y + run[5],
				{kind = run[6], material = run[7], length = RAILING_SEGMENT}
			).transform:SetScale(Vec3(length / count / RAILING_SEGMENT, 1, 1))
		end
	end

	for _, louver in ipairs(attach.louvers) do
		prop(
			house,
			"building",
			"louver_panel",
			louver.x,
			louver.z,
			0,
			WALK_Y + louver.y,
			{
				count = louver.count,
				spacing = louver.spacing,
				slat = louver.slat,
				depth = louver.depth,
				material = louver.material,
			}
		).transform:SetScale(Vec3(louver.width, 1, 1))
	end

	for _, sheet in ipairs(attach.sheets) do
		prop(
			house,
			"building",
			"corrugated_sheet",
			sheet.x,
			sheet.z,
			0,
			WALK_Y + sheet.y,
			{
				width = sheet.width,
				length = sheet.length,
				rise = sheet.rise,
				material = sheet.material,
			}
		)
	end

	for _, ledge in ipairs(attach.ledges) do
		if rng:Next() < 0.55 then
			local count = rng:Next() < 0.3 and 2 or 1

			for i = 1, count do
				prop(
					house,
					"building",
					rng:Choose{"ac_unit", "ac_unit", "ac_unit_old"},
					ledge[1] - (i - 1) * (ledge[1] > 0 and 0.85 or -0.85),
					ledge[3],
					0,
					WALK_Y + ledge[2]
				)
			end
		end
	end

	if rng:Next() < 0.7 and attach.roof.z1 > attach.roof.z0 then
		prop(
			house,
			"building",
			rng:Choose{"water_tank", "water_tank", "water_tank_upright"},
			rng:Range(-0.4, 0.4),
			rng:Range(attach.roof.z0, attach.roof.z1),
			90,
			WALK_Y + attach.roof.y
		)
	end

	if rng:Next() < 0.4 then
		prop(
			house,
			"building",
			"drain_pipe",
			0,
			0,
			0,
			WALK_Y,
			{points = rng:Choose(attach.pipes)}
		)
	end

	if house.shop and rng:Next() < 0.55 then
		for _, light in ipairs(attach.lights) do
			prop(house, "building", "sign_light", light[1], light[3], 0, WALK_Y + light[2])
		end
	end

	if house.shop and rng:Next() < 0.35 then
		house.awning = true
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
	elseif not house.shop and rng:Next() < 0.4 then
		prop(house, "building", rng:Choose(SHEETS), 0, 0, 0, WALK_Y, {width = resolved.width})
	end
end

local FOLIAGE_IN_FOAM = {
	{"plants", "dong_a", 0.3},
	{"plants", "fern_a", 0.35},
	{"plants", "bush_b", 0.25},
	{"trees", "banana_c", 0.16},
}

local function foam_planter(frame, lx, lz)
	prop(frame, "household", "foam_box_planter", lx, lz, rng:Range(-20, 20))
	local choice = rng:Choose(FOLIAGE_IN_FOAM)
	local config = props.Resolve("foam_box", props.presets.household.foam_box_planter.config)
	local x, z = to_world(frame, lx, lz)
	place(
		foliage.GetModelPath(choice[1], choice[2]),
		x,
		ground(x, z) + config.size[2] - config.soil + 0.005,
		z,
		rng:Range(0, 360),
		choice[3] * rng:Range(0.85, 1.15)
	)
end

local function foam_boxes(frame, lx, lz, count)
	for i = 1, count do
		prop(
			frame,
			"household",
			rng:Choose{
				"foam_box",
				"foam_box_taped",
				"foam_box_small",
				"foam_box_loose_lid",
				"foam_box_open",
			},
			lx + (i - 1) * 0.6,
			lz + rng:Range(-0.1, 0.1),
			rng:Range(-15, 15)
		)
	end
end

local function wall_fan(house)
	local side = rng:Sign()
	prop(
		house,
		"appliance",
		"fan_wall_orange",
		side * (house.inner / 2 - 0.27),
		rng:Range(0.8, 1.6),
		side * 90,
		WALK_Y + house.opening - 0.95
	)
end

local function stand_fan(house, lz)
	prop(
		house,
		"appliance",
		rng:Choose{"fan_stand_industrial", "fan_stand_industrial", "fan_floor"},
		rng:Sign() * (house.inner / 2 - 0.45),
		lz,
		rng:Range(-25, 25)
	)
end

local CARTS = {"stall_banh_mi", "stall_tra_chanh", "stall_an_vat", "stall_ga_ran"}
local CART_UMBRELLAS = {"umbrella_red_stripes", "umbrella_rose", "umbrella_white", "umbrella_blue"}

local function cart(house)
	local name = rng:Choose(CARTS)
	local x = rng:Range(-0.5, 0.5)
	prop(house, "street", name, x, -1.6, rng:Range(-4, 4))
	prop(
		house,
		"furniture",
		"stool_red_tall",
		x + rng:Range(-0.3, 0.3),
		-0.85,
		rng:Range(0, 360)
	)

	if name ~= "stall_an_vat" then
		prop(
			house,
			"furniture",
			rng:Choose(CART_UMBRELLAS),
			x + 0.55,
			-0.75,
			rng:Range(0, 360)
		)
	end

	if rng:Next() < 0.6 then foam_boxes(house, x + 1.1, -1.5, 1) end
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

	if rng:Next() < 0.6 then stand_fan(house, -0.7) end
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

	if rng:Next() < 0.5 then
		foam_planter(house, house.inner / 2 - 0.4, -0.9)
	else
		potted(house, house.inner / 2 - 0.3, -0.9)
	end
end

local function sign_stand(house)
	house.stand = {rng:Sign() * (house.width / 2 - 0.4), -1.6, 90 + rng:Range(-10, 10)}
end

local function grocery(house)
	local half = house.inner / 2

	for i = 0, rng:Int(1, 3) do
		local x = -half + 0.35 + i * 0.48
		prop(
			house,
			"household",
			rng:Choose{"crate_red", "crate_black"},
			x,
			-0.75,
			rng:Range(-6, 6)
		)

		if rng:Next() < 0.6 then
			prop(
				house,
				"household",
				rng:Choose{"crate_red", "crate_black"},
				x,
				-0.75,
				rng:Range(-6, 6),
				WALK_Y + 0.28
			)
		end
	end

	prop(house, "furniture", "stool_blue_low", half - 0.6, -1.0, rng:Range(0, 360))
	foam_boxes(house, half - 1.6, -1.25, rng:Int(1, 2))
	sign_stand(house)
end

local function repair(house)
	chores(house)
	prop(
		house,
		"household",
		rng:Choose{"crate_black", "crate_red"},
		house.inner / 2 - 0.9,
		-1.3,
		rng:Range(0, 40)
	)
	prop(house, "furniture", "stool_red_low", -0.2, -1.6, rng:Range(0, 360))
	prop(
		house,
		"household",
		"foam_box_open",
		-house.inner / 2 + 0.4,
		-0.8,
		rng:Range(-20, 20)
	)

	for _ = 1, rng:Int(1, 3) do
		prop(
			house,
			"household",
			"brick",
			rng:Range(-1.2, 1.2),
			rng:Range(-2, -1.2),
			rng:Range(0, 360)
		)
	end
end

local function flanked(house)
	local half = house.inner / 2
	local name = rng:Choose{
		"pot_urn_blue",
		"pot_urn_celadon",
		"pot_terracotta_large",
		"planter_square_concrete",
	}
	potted(house, -half + 0.3, -0.85, name)
	potted(house, half - 1.45, -0.85, name)
end

local function beer(house)
	cafe_plastic(house)
	stand_fan(house, -0.6)
	prop(house, "household", "crate_red", house.inner / 2 - 0.4, -0.8, 5)
	prop(house, "household", "crate_red", house.inner / 2 - 0.4, -0.8, -4, WALK_Y + 0.28)
	prop(house, "household", "crate_black", house.inner / 2 - 0.9, -0.8, 12)
end

local function garden_foam(house)
	local half = house.inner / 2

	for i = 1, rng:Int(1, 3) do
		foam_planter(house, -half + 0.35 + (i - 1) * 0.6, -0.95)
	end

	potted(house, half - 0.35, -0.95)
end

local KIND_KITS = {
	food = {cafe_plastic, stall, cart, cart},
	stall = {stall, cart},
	cafe = {cafe_inox, cafe_plastic},
	beer = {beer},
	grocery = {grocery},
	repair = {repair},
	clinic = {flanked, garden},
	salon = {flanked, garden},
	flowers = {garden},
	gold = {flanked},
	school = {bench, flanked},
	phone = {sign_stand},
	shop = {sign_stand, flanked},
	none = {},
	home = {garden, garden_foam, chores, bench},
}
local sign_rng = props.Random.New(23)
local businesses = {}

for i, b in ipairs(shop_signs.BUSINESSES) do
	businesses[i] = b
end

for i = #businesses, 2, -1 do
	local j = sign_rng:Int(1, i)
	businesses[i], businesses[j] = businesses[j], businesses[i]
end

do
	local numbers = {[1] = -1, [-1] = 0}

	for _, house in ipairs(houses) do
		numbers[house.side] = numbers[house.side] + 2
		house.number = numbers[house.side]
		house.phone = shop_signs.Phone(sign_rng)
		house.business = house.shop and table.remove(businesses) or nil
		local kits = KIND_KITS[house.business and house.business.kind or "home"]

		if kits[1] and (house.business or rng:Next() < 0.6) then
			rng:Choose(kits)(house)
		end

		if rng:Next() < 0.12 then
			prop(house, "household", "brick", rng:Range(-1, 1), -1.8, rng:Range(0, 360))
		end

		if house.business and house.business.kind ~= "none" and rng:Next() < 0.3 then
			wall_fan(house)
		end

		if rng:Next() < 0.45 then
			local side = rng:Sign()
			prop(
				house,
				"street",
				"flag_pole_vietnam",
				side * (house.width / 2 - 0.12),
				-0.01,
				-side * rng:Range(5, 20),
				WALK_Y + house.opening - rng:Range(0.3, 0.5)
			)
		end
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

local street_trees = {}

-- a point on a street tree's trunk `height` meters above its base, on the side facing the world point `toward`
local function trunk_point(tree, height, toward, standoff)
	local c, sn = math.cos(tree.yaw), math.sin(tree.yaw)
	local dx, dz = toward.x - tree.position.x, toward.z - tree.position.z
	local point, center, radius = anchors.TrunkPoint(
		tree.anchors.trunk,
		math.min(height, tree.reach) / tree.scale,
		dx * c - dz * sn,
		dx * sn + dz * c,
		standoff
	)

	local function world(v)
		return Vec3(
			tree.position.x + (v.x * c + v.z * sn) * tree.scale,
			tree.position.y + v.y * tree.scale,
			tree.position.z + (-v.x * sn + v.z * c) * tree.scale
		)
	end

	return world(point), world(center), radius * tree.scale
end

-- trimmed street trees: taller, with a clear trunk up to the first floor and a thinner crown above it
local STREET_TREES = {
	{
		preset = "barringtonia_whitewash",
		height = {10, 12},
		split = 0.42,
		crown_start = 0.58,
		density = 3.2,
	},
	{
		preset = "peltophorum_whitewash",
		height = {12, 14},
		split = 0.4,
		crown_start = 0.55,
		density = 3.8,
	},
}
local street_tree_models = {}

for kind, spec in ipairs(STREET_TREES) do
	local entry = foliage.presets.trees[spec.preset]
	local defaults = foliage.generators[entry.generator].defaults

	for variant = 1, 3 do
		local config = table.copy(entry.config)
		config.seed = entry.config.seed * 10 + variant
		config.height = spec.height
		config.crown_start = spec.crown_start
		config.split = table.merge(table.copy(defaults.split), {height = spec.split})
		config.leaves = table.merge(table.copy(defaults.leaves), {density = spec.density})
		street_tree_models[#street_tree_models + 1] = {
			generator = entry.generator,
			config = config,
			path = foliage.RegisterModel(
				"models/foliage/trees/street_scene_" .. kind .. "_" .. variant .. ".lua",
				entry.generator,
				config
			),
		}
	end
end

for index, station in ipairs(TREE_STATIONS) do
	local side, s = station[1], station[2]
	local frame = along(s, side * TREE_D, side)
	prop(frame, "street", "tree_planter", 0, 0, 0)
	local model = street_tree_models[(index % 2) * 3 + math.floor(index / 2) % 3 + 1]
	local tree = {
		side = side,
		s = s,
		generator = model.generator,
		config = model.config,
		position = Vec3(frame.x, ground(frame.x, frame.z) + 0.14, frame.z),
		yaw = rad(s * 37),
		scale = 0.82 + (s % 3) * 0.05,
		anchors = foliage.Build(model.generator, model.config).anchors,
	}
	local length = 0

	for i = 2, #tree.anchors.trunk.axis do
		local a, b = tree.anchors.trunk.axis[i - 1], tree.anchors.trunk.axis[i]
		length = length + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
	end

	tree.reach = (length - tree.anchors.trunk.from) * tree.scale - 0.15
	street_trees[#street_trees + 1] = tree
	place(
		model.path,
		tree.position.x,
		tree.position.y,
		tree.position.z,
		s * 37,
		tree.scale
	)

	if index % 3 == 1 then
		place(
			foliage.RegisterModel(
				"models/foliage/lights/street_scene_" .. index .. ".lua",
				"tree_lights",
				{
					seed = index,
					tree = {model.generator, model.config},
					material = rng:Choose{"fairy_bulb_warm", "fairy_bulb_cool", "fairy_bulb_lime"},
					top = math.min(tree.reach - 0.2, 3.2) / tree.scale,
					wire_length = 30,
				}
			),
			tree.position.x,
			tree.position.y,
			tree.position.z,
			s * 37,
			tree.scale
		)
	end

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

local ordered = {}

for i, tree in ipairs(street_trees) do
	ordered[i] = tree
end

table.sort(ordered, function(a, b)
	return a.side > b.side or (a.side == b.side and a.s < b.s)
end)

for i = 2, #ordered do
	local a, b = ordered[i - 1], ordered[i]

	if a.side == b.side and math.abs(a.s - b.s) < 16 and rng:Next() < 0.45 then
		local sag = rng:Range(0.08, 0.14)
		local lift = sag * (a.position - b.position):GetLength()
		local pa = trunk_point(a, rng:Range(2, 2.6) + lift, b.position, 0.01)
		local pb = trunk_point(b, rng:Range(2, 2.6) + lift, a.position, 0.01)
		place(
			props.RegisterModel(
				"models/props/street/street_scene_tree_flags_" .. i .. ".lua",
				"flag_string",
				{
					seed = 40 + i,
					points = {{pa.x, pa.y, pa.z}, {pb.x, pb.y, pb.z}},
					sag = sag,
				}
			),
			0,
			0,
			0
		)
	end
end

local function flag_string(name, a, b, sag)
	place(
		props.RegisterModel(
			"models/props/street/street_scene_" .. name .. ".lua",
			"flag_string",
			{
				seed = #name + math.floor(a.x * 7),
				points = {{a.x, a.y, a.z}, {b.x, b.y, b.z}},
				sag = sag,
			}
		),
		0,
		0,
		0
	)
end

for index, tree in ipairs(street_trees) do
	if rng:Next() < 0.3 then
		local best, nearest, local_x

		for _, house in ipairs(houses) do
			if house.side == tree.side then
				local a = rad(house.yaw)
				local dx, dz = tree.position.x - house.x, tree.position.z - house.z
				local lx = dx * cos(a) - dz * sin(a)

				if math.abs(lx) < house.width / 2 and (not best or math.abs(lx) < best) then
					best, nearest, local_x = math.abs(lx), house, lx
				end
			end
		end

		if nearest then
			local half = nearest.width / 2 - 0.2
			local fx, fz = to_world(nearest, math.clamp(local_x, -half, half), -0.03)

			if (fx - tree.position.x) ^ 2 + (fz - tree.position.z) ^ 2 > 7 ^ 2 then
				nearest = nil
			end
		end

		if nearest then
			local half = nearest.width / 2 - 0.2
			local fx, fz = to_world(nearest, math.clamp(local_x + rng:Range(-1.5, 1.5), -half, half), -0.03)
			local sag = rng:Range(0.08, 0.14)
			local lift = sag * math.sqrt((fx - tree.position.x) ^ 2 + (fz - tree.position.z) ^ 2)
			local facade = Vec3(fx, WALK_Y + nearest.opening + rng:Range(0.1, 0.3) + lift, fz)
			flag_string(
				"tree_facade_flags_" .. index,
				trunk_point(tree, rng:Range(2.6, 3) + lift, facade, 0.01),
				facade,
				sag
			)
		end
	end
end

for _, house in ipairs(houses) do
	if house.business and not house.awning and rng:Next() < 0.3 then
		local sag = rng:Range(0.08, 0.14)
		local y = WALK_Y + house.opening - rng:Range(0.05, 0.25) + sag * (house.width - 0.3)
		local ax, az = to_world(house, -(house.width / 2 - 0.15), -0.13)
		local bx, bz = to_world(house, house.width / 2 - 0.15, -0.13)
		flag_string(
			"shop_flags_" .. house.number,
			Vec3(ax, y + rng:Range(-0.05, 0.05), az),
			Vec3(bx, y + rng:Range(-0.05, 0.05), bz),
			sag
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

	for _, tree in ipairs(street_trees) do
		if tree.side == side and rng:Next() < 0.5 then
			local best, nearest = math.huge, 1

			for index, p in ipairs(points) do
				local d = (p[1] - tree.position.x) ^ 2 + (p[3] - tree.position.z) ^ 2

				if d < best then best, nearest = d, index end
			end

			local pole = points[nearest]
			local _, center, radius = trunk_point(tree, rng:Range(2, 2.6), Vec3(pole[1], 0, pole[3]))
			drops[#drops + 1] = {nearest, center.x, center.y - WALK_Y, center.z, {center.x, center.z, radius}}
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
				meters = {2, 8},
				boxes = {0, 2},
				bundle = {16, 40},
				lamp = 0.4,
				flyers = {1, 5},
				coils = {1, 3},
				drop_cables = {3, 7},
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
local pending_signs = {}

local function sign(name, config, x, y, z, yaw)
	pending_signs[#pending_signs + 1] = {
		props.RegisterModel("models/props/signs/street_scene_" .. name .. ".lua", "sign", config),
		x,
		y,
		z,
		yaw,
	}
end

-- each sign draws its textures with render2d, whose uniform rings only hold so many uploads per frame
event.AddListener("Update", "street_scene_signs", function()
	if not root:IsValid() then return event.destroy_tag end

	for _ = 1, 4 do
		local entry = table.remove(pending_signs, 1)

		if not entry then return end

		place(entry[1], entry[2], entry[3], entry[4], entry[5])
	end
end)

local POLE_SIGNS = {
	{8, 1, "street_name", 2.6},
	{36, 1, "crossing", 2.3},
	{82, 1, "curve_left", 2.3},
	{96, 1, "speed", 2.3},
	{12, -1, "no_parking", 2.3, "hours"},
	{26, -1, "bus", 2.4, nil, 180},
	{45, -1, "curve_right", 2.3},
	{86, -1, "no_stopping", 2.3},
	{104, -1, "street_name", 2.6},
}

shop_signs.LoadFonts(function(F)
	if not root:IsValid() then return end

	for _, house in ipairs(houses) do
		local resolved = props.Resolve("tube_house", house.config)
		local y0, y1 = resolved.opening + 0.06, resolved.ground - 0.1
		local info = {
			age = house.config.age,
			phone = house.phone,
			address = shop_signs.Address(house.number),
		}
		local b = house.business
		local x, z = to_world(house, 0, -0.01)

		if b then
			local strip = b.led and not b.led.stand and b.led.rows * LED_PITCH + 0.07 or 0
			sign(
				"shop_" .. house.number,
				shop_signs.Design(b, F, resolved.width - 0.12, y1 - y0 - 0.04 - strip, info),
				x,
				WALK_Y + (y0 + strip + y1) / 2,
				z,
				house.yaw + 180
			)

			if b.led then
				local columns, lx, lz, y = b.led.columns, 0, -0.05, WALK_Y + y0 + strip / 2

				if b.led.stand then
					lx, lz, y = rng:Sign() * (resolved.width / 2 - 0.6), -1.7, WALK_Y + 1.05
					local bx, bz = to_world(house, lx, lz + 0.05)
					shapes.Box{
						Name = "street_scene_led_stand_" .. house.number,
						Parent = root,
						Position = Vec3(bx, WALK_Y + 0.45, bz),
						Rotation = QuatFromAxis(rad(house.yaw), UP),
						Size = Vec3(0.05, 0.9, 0.05),
						Material = {Color = Color(0.2, 0.2, 0.21, 1), Roughness = 0.45, Metallic = 1},
					}
				else
					columns = math.floor((resolved.width - 0.4) / LED_PITCH / 16) * 16
				end

				local ex, ez = to_world(house, lx, lz)
				local ent = Entity.New{Name = "street_scene_led_" .. house.number, Parent = root}
				ent:AddComponent("transform")
				ent.transform:SetPosition(Vec3(ex, y, ez))
				ent.transform:SetRotation(QuatFromAxis(rad(house.yaw + 180), UP))
				ent:AddComponent(
					"led_screen",
					{
						Columns = columns,
						Rows = b.led.rows,
						ColorMode = b.led.mode or "full",
						MonoColor = Color(1, 0.08, 0.02, 1),
						Brightness = 8000,
					}
				):SetLayers(shop_signs.LedLayers(b.led, F, info))
			end

			if b.blade then
				local bx, bz = to_world(house, -(resolved.width / 2 - 0.15), -0.45)
				local blade = shop_signs.Blade(b, F, info)

				for _, turn in ipairs{90, -90} do
					sign(
						"blade_" .. house.number,
						blade,
						bx,
						WALK_Y + resolved.ground + 1.1,
						bz,
						house.yaw + turn
					)
				end
			end
		elseif sign_rng:Next() < 0.25 then
			sign(
				"notice_" .. house.number,
				shop_signs.ForRent(sign_rng:Choose{"rent", "rent", "sale"}, info, F),
				x,
				WALK_Y + 1.55,
				z,
				house.yaw + 180
			)
		end

		if b and house.stand then
			local x, z = to_world(house, house.stand[1], house.stand[2])
			pending_signs[#pending_signs + 1] = {
				props.RegisterModel(
					"models/props/furniture/street_scene_stand_" .. house.number .. ".lua",
					"sign_stand",
					{
						seed = house.number,
						face = shop_signs.Stand(b, F, info),
						age = house.config.age,
					}
				),
				x,
				ground(x, z),
				z,
				house.yaw + house.stand[3],
			}
		end

		local px, pz = to_world(house, resolved.width / 2 - resolved.pier / 2, -0.005)
		sign(
			"number_" .. house.number,
			shop_signs.HouseNumber(house.number, F),
			px,
			WALK_Y + 2.3,
			pz,
			house.yaw + 180
		)
	end

	local designs = shop_signs.StreetSigns(F)
	designs.curve_left = table.copy(designs.curve)
	designs.curve_right = designs.curve

	for _, layer in ipairs(designs.curve_left.layers) do
		for i = 1, #layer.points, 2 do
			layer.points[i] = -layer.points[i]
		end
	end

	for i, entry in ipairs(POLE_SIGNS) do
		local s, side = entry[1], entry[2]

		for _, station in ipairs(TREE_STATIONS) do
			if station[1] == side and math.abs(station[2] - s) < 1.6 then
				s = station[2] + (s >= station[2] and 1.6 or -1.6)
			end
		end

		local x, z = path:Point(s, side * POLE_D)
		local nx, nz = path:Point(s + 0.5, side * POLE_D)
		local dx, dz = (nx - x) * side, (nz - z) * side
		local length = math.sqrt(dx * dx + dz * dz)
		dx, dz = dx / length, dz / length

		if entry[6] then dx, dz = -dx, -dz end

		local config = table.copy(designs[entry[3]])
		config.post = entry[4]
		config.post_radius = 0.045
		config.post_material = "metal_painted_white"
		config.post_stripes = {"metal_painted_red", 0.45}
		config.age = 0.5
		sign("pole_" .. i, config, x, ground(x, z), z, math.deg(math.atan2(dx, dz)))

		if entry[5] then
			local plate = designs[entry[5]]
			sign(
				"pole_" .. i .. "_" .. entry[5],
				plate,
				x + dx * 0.04,
				ground(x, z) + entry[4] - 0.45,
				z + dz * 0.04,
				math.deg(math.atan2(dx, dz))
			)
		end
	end
end)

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
