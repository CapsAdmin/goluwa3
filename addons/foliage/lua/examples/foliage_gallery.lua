local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local foliage = import("lua/foliage/foliage.lua")
local anchors = import("lua/foliage/anchors.lua")
local gallery = import("lua/procedural/gallery.lua")
local props = import("lua/props/props.lua")
import("lua/saved_views.lua").SetScene()
local UP = Vec3(0, 1, 0)
local GOLDEN = math.rad(137.5)
local LABEL_DISTANCE = 40
local WIND_STEP = 1
local SUN_STEP = 10
local GROVE_DEPTH = 26
local BANYAN_DEPTH = 34
local WHITEWASH = {
	material = "banyan_bark_whitewash",
	height = 1.4,
	fade = 0.35,
	wave = 0.15,
	reach = 0.9,
	falloff = 3,
}
local LIGHTS = {
	material = "fairy_bulb_warm",
	top = 3.4,
	wire_length = 110,
	pitch = 0.26,
}
local STREET_NAMES = {
	barringtonia = "CÂY LỘC VỪNG",
	peltophorum = "CÂY LIM XẸT",
	delonix = "CÂY PHƯỢNG",
	banyan = "CÂY ĐA",
}
local SIGN_HEIGHT = 1.9
local SIGN_WHITE = {0.9, 0.93, 0.88}
local state = {
	seed = 1,
	wind = 4,
	elevation = 40,
	azimuth = 150,
	whitewash = true,
	lights = false,
}

if _G.foliage_gallery then _G.foliage_gallery:Remove() end

local root = Entity.New{Name = "foliage_gallery", Parent = Entity.World}
root:AddComponent("transform")
_G.foliage_gallery = root
local labels = {}
local _, placements, far_z = gallery.Spawn(
	foliage,
	foliage.gallery_blocks,
	root,
	Vec3(0, 0, -6),
	{banana = true, banyan = true}
)

do
	local seen = {}

	for _, placement in ipairs(placements) do
		if not seen[placement.category] then
			seen[placement.category] = true
			labels[#labels + 1] = {title = placement.category, position = Vec3(0, 0, placement.position.z + 3)}
		end
	end
end

local street_signs = 0

-- the numbered green plate nailed to Vietnamese street trees, on the trunk side facing +z
local function street_sign(parent, generator, config, position)
	street_signs = street_signs + 1
	local trunk = foliage.Build(generator, config).anchors.trunk
	local point = anchors.TrunkPoint(trunk, SIGN_HEIGHT, 0, 1, 0.01)
	local ent = Entity.New{Name = "foliage_gallery_sign", Parent = parent}
	ent:AddComponent("transform"):SetPosition(position + point)
	ent:AddComponent("visual"):SetModelPath(
		props.RegisterModel(
			("models/props/signs/foliage_gallery_%s_%d.lua"):format(generator, street_signs),
			"sign",
			{
				size = {0.3, 0.22},
				radius = 0.012,
				color = {0.03, 0.3, 0.17},
				age = 0.45,
				border = {margin = 0.008, width = 0.005, color = SIGN_WHITE},
				layers = {
					{
						text = STREET_NAMES[generator],
						y = 0.058,
						size = 0.032,
						fit = 0.24,
						color = SIGN_WHITE,
					},
					{
						shape = "line",
						points = {-0.135, 0.026, 0.135, 0.026},
						width = 0.005,
						color = SIGN_WHITE,
					},
					{text = tostring(street_signs), y = -0.038, size = 0.085, color = SIGN_WHITE},
				},
			}
		)
	)
	return ent
end

for _, placement in ipairs(placements) do
	local model = foliage.models[placement.path]

	if STREET_NAMES[model.generator] then
		street_sign(root, model.generator, model.config, placement.position)
	end
end

local grove_z = far_z - 4
labels[#labels + 1] = {title = "banana grove", position = Vec3(0, 0, grove_z + 3)}

do
	local CLUMPS = {
		Vec3(-5, 0, -3),
		Vec3(1.5, 0, -6),
		Vec3(7, 0, -3.5),
		Vec3(-9, 0, -10),
		Vec3(4, 0, -12),
		Vec3(11, 0, -10),
		Vec3(-3, 0, -16),
		Vec3(8.5, 0, -18),
	}
	local LONE = {
		Vec3(-1, 0, -1),
		Vec3(3.5, 0, -2),
		Vec3(-6.5, 0, -7),
		Vec3(10, 0, -6.5),
		Vec3(0, 0, -11),
	}
	local rng = foliage.Random.New(11)
	local count = 0

	local function plant(position, maturity, lean_away)
		count = count + 1
		local path = ("models/foliage/banana_grove/%d.lua"):format(count)
		foliage.RegisterModel(path, "banana", {seed = count, maturity = math.floor(maturity * 100 + 0.5) / 100})
		local rotation = QuatFromAxis(rng:Next() * math.pi * 2, UP)

		if lean_away then
			rotation = QuatFromAxis(math.rad(rng:Range(4, 12)), UP:GetCross(lean_away):GetNormalized()) * rotation
		end

		local ent = Entity.New{Name = path, Parent = root}
		ent:AddComponent("transform"):SetPosition(position + Vec3(0, 0, grove_z))
		ent.transform:SetRotation(rotation)
		ent:AddComponent("visual"):SetModelPath(path)
	end

	for _, center in ipairs(CLUMPS) do
		plant(center, rng:Range(0.85, 1))
		local spin = rng:Next() * math.pi * 2

		for i = 1, rng:Int(1, 2) do
			local angle = spin + i * GOLDEN
			local out = Vec3(math.cos(angle), 0, math.sin(angle))
			plant(center + out * rng:Range(0.5, 0.9), rng:Range(0.5, 0.8), out)
		end

		for i = 1, rng:Int(2, 4) do
			local angle = spin + (i + 3) * GOLDEN + rng:Range(-0.3, 0.3)
			local out = Vec3(math.cos(angle), 0, math.sin(angle))
			plant(center + out * rng:Range(0.4, 0.85), rng:Range(0.12, 0.35), out)
		end
	end

	for _, position in ipairs(LONE) do
		plant(position, rng:Range(0.15, 0.45))
	end
end

local banyan_z = grove_z - GROVE_DEPTH - BANYAN_DEPTH / 2
labels[#labels + 1] = {title = "cây đa (banyan)", position = Vec3(0, 0, banyan_z + BANYAN_DEPTH / 2)}
local banyan = Entity.New{Name = "foliage_gallery_banyan", Parent = root}
banyan:AddComponent("transform"):SetPosition(Vec3(0, 0, banyan_z))
banyan:AddComponent("visual")
local banyan_lights = Entity.New{Name = "foliage_gallery_banyan_lights", Parent = banyan}
banyan_lights:AddComponent("transform")
banyan_lights:AddComponent("visual")
local far_edge = banyan_z - BANYAN_DEPTH / 2
shapes.Box{
	Name = "foliage_gallery_ground",
	Parent = root,
	Position = Vec3(0, -1, far_edge / 2),
	Size = Vec3(160, 2, -far_edge + 40),
	Material = Material.FromConfig{Color = Color(0.3, 0.3, 0.3, 1), Roughness = 0.9, Metallic = 0},
	RigidBody = {MotionType = "static", Friction = 0.8, Restitution = 0},
}
local banyan_sign

local function apply()
	local banyan_config = {seed = state.seed, whitewash = state.whitewash and WHITEWASH}

	if banyan_sign then banyan_sign:Remove() end

	banyan_sign = street_sign(banyan, "banyan", banyan_config, Vec3(0, 0, 0))
	banyan.visual:SetModelPath(
		foliage.RegisterModel(
			(
				"models/foliage/trees/banyan_gallery_%d_%s.lua"
			):format(state.seed, tostring(state.whitewash)),
			"banyan",
			banyan_config
		)
	)

	if state.lights then
		banyan_lights.visual:SetModelPath(
			foliage.RegisterModel(
				("models/foliage/lights/banyan_gallery_%d.lua"):format(state.seed),
				"tree_lights",
				table.merge({seed = state.seed, tree = {"banyan", {seed = state.seed}}}, LIGHTS)
			)
		)
	end

	banyan_lights.visual:SetVisible(state.lights)
	weather.SetWind(Vec3(state.wind, 0, state.wind * 0.3))
	local elevation, azimuth = math.rad(state.elevation), math.rad(state.azimuth)
	weather.SetSunDirection(
		Vec3(
			-math.sin(azimuth) * math.cos(elevation),
			math.sin(elevation),
			-math.cos(azimuth) * math.cos(elevation)
		)
	)
end

apply()

event.AddListener("KeyInput", "foliage_gallery", function(key, press)
	if not press then return end

	if key == "]" then
		state.seed = state.seed + 1
	elseif key == "[" then
		state.seed = math.max(state.seed - 1, 1)
	elseif key == "pageup" then
		state.wind = state.wind + WIND_STEP
	elseif key == "pagedown" then
		state.wind = math.max(state.wind - WIND_STEP, 0)
	elseif key == "home" then
		state.elevation = math.min(state.elevation + SUN_STEP, 90)
	elseif key == "end" then
		state.elevation = math.max(state.elevation - SUN_STEP, 0)
	elseif key == "p" then
		state.whitewash = not state.whitewash
	elseif key == "l" then
		state.lights = not state.lights
	elseif key == "insert" then
		state.azimuth = (state.azimuth + SUN_STEP * 3) % 360
	else
		return
	end

	apply()
end)

event.AddListener("Update", "foliage_gallery", function()
	if render2d.IsHudHidden() then return end

	local position = render3d.GetCamera():GetPosition()

	for _, label in ipairs(labels) do
		if (label.position - position):GetLength() < LABEL_DISTANCE then
			debug_draw.DrawText{
				id = "foliage_gallery_" .. label.title,
				position = label.position + Vec3(0, 2.2, 0),
				lines = {label.title},
				time = 0.2,
				padding = 6,
				background_alpha = 0.66,
				title_color = Color(0.8, 1, 0.7, 1),
			}
		end
	end
end)

event.AddListener("Draw2D", "foliage_gallery", function()
	if render2d.IsHudHidden() then return end

	debug_draw.DrawTextBlock(
		{
			"foliage gallery",
			(
				"banyan seed %d   [ ] change"
			):format(state.seed),
			(
				"wind %d m/s   pageup/pagedown"
			):format(state.wind),
			(
				"sun %d° up, %d°   home/end, insert turns"
			):format(state.elevation, state.azimuth),
			(
				"whitewash %s   p"
			):format(state.whitewash and "on" or "off"),
			(
				"fairy lights %s   l"
			):format(state.lights and "on" or "off"),
		},
		16,
		16,
		{title_color = Color(0.8, 1, 0.7, 1)}
	)
end)

root:CallOnRemove(function()
	event.RemoveListener("KeyInput", "foliage_gallery")
	event.RemoveListener("Update", "foliage_gallery")
	event.RemoveListener("Draw2D", "foliage_gallery")
end)

local cam = render3d.GetCamera()
cam:SetPosition(Vec3(0, 1.7, 2))
cam:SetAngles(Deg3(-5, 0, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())
	rig.player_input:SyncFromCamera(cam)
end

return root
