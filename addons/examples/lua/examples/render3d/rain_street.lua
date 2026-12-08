local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local climate = import("goluwa/render3d/sky/climate.lua")

if _G.rain_street then _G.rain_street:Remove() end

local root = Entity.New{Name = "rain_street", Parent = Entity.World}
root:AddComponent("transform")
_G.rain_street = root
local STREET_LENGTH = 140
local ROAD_HALF = 4
local SIDEWALK = 3
local FACADE = ROAD_HALF + SIDEWALK
local LAMP_SPACING = 16
local LAMP_COLOR = Color(1, 0.78, 0.52, 1)

local function box(name, position, size, material)
	return shapes.Box{
		Name = name,
		Parent = root,
		Position = position,
		Size = size,
		Material = material,
		RigidBody = {MotionType = "static", Friction = 0.85},
	}
end

local function matte(color, roughness)
	return Material.FromConfig{Color = color, Roughness = roughness or 0.9, Metallic = 0}
end

local function emissive(color, luminance)
	local material = Material.FromConfig{Color = color, Roughness = 0.9, Metallic = 0, AlbedoAlphaIsEmissive = true}
	material:SetEmissiveMultiplier(
		Color(
			1,
			1,
			1,
			luminance / (color:GetLuminance() * render3d.EMISSIVE_REFERENCE_LUMINANCE)
		)
	)
	return material
end

local function light(kind, position, rotation, color, lumen)
	local ent = Entity.New{Name = kind, Parent = root}
	ent:AddComponent("transform")
	ent.transform:SetPosition(position)

	if rotation then ent.transform:SetRotation(rotation) end

	local component = ent:AddComponent(kind)
	component:SetColor(color)
	component:SetLumen(lumen)
	return component
end

local asphalt = matte(Color(0.05, 0.05, 0.055, 1), 0.35)
local concrete = matte(Color(0.25, 0.24, 0.23, 1), 0.8)
local brick = matte(Color(0.3, 0.14, 0.1, 1), 0.9)
local plaster = matte(Color(0.45, 0.42, 0.38, 1), 0.9)
local metal = matte(Color(0.1, 0.1, 0.11, 1), 0.45)
local canvas = matte(Color(0.12, 0.25, 0.3, 1), 0.9)
local glass_dark = matte(Color(0.02, 0.02, 0.025, 1), 0.1)
box(
	"road",
	Vec3(STREET_LENGTH / 2, -0.25, 0),
	Vec3(STREET_LENGTH + 40, 0.5, ROAD_HALF * 2),
	asphalt
)

for side = -1, 1, 2 do
	box(
		"sidewalk",
		Vec3(STREET_LENGTH / 2, -0.1, side * (ROAD_HALF + SIDEWALK / 2)),
		Vec3(STREET_LENGTH + 40, 0.3, SIDEWALK),
		concrete
	)
	local x = -20

	while x < STREET_LENGTH + 20 do
		local width = 9 + (x * 7.3 % 6)
		local height = 8 + (x * 3.1 % 14)
		local material = (math.floor(x / 9) % 2 == 0) and brick or plaster
		box(
			"building",
			Vec3(x + width / 2, height / 2, side * (FACADE + 6)),
			Vec3(width - 0.4, height, 12),
			material
		)

		for floor = 1, math.floor(height / 3.2) - 1 do
			box(
				"window",
				Vec3(x + width / 2, floor * 3.2 + 0.5, side * FACADE),
				Vec3(width * 0.6, 1.3, 0.1),
				glass_dark
			)
		end

		x = x + width
	end
end

-- an arcade on the north side: a roof over the sidewalk on columns, lit from under it
box(
	"arcade_roof",
	Vec3(40, 3.6, FACADE - SIDEWALK / 2),
	Vec3(36, 0.4, SIDEWALK + 0.4),
	concrete
)

for i = 0, 6 do
	box(
		"arcade_column",
		Vec3(23 + i * 5.66, 1.7, ROAD_HALF + 0.35),
		Vec3(0.4, 3.4, 0.4),
		concrete
	)
	light(
		"light_point",
		Vec3(25.8 + i * 5.66, 3.2, FACADE - SIDEWALK / 2),
		nil,
		Color(1, 0.85, 0.7, 1),
		400
	)
end

-- shop awnings and a bus shelter on the south side
for i, x in ipairs({70, 86, 102}) do
	box("awning", Vec3(x, 2.9, -(FACADE - 1.2)), Vec3(5, 0.12, 2.4), canvas)
	box(
		"shop_sign",
		Vec3(x, 3.6, -(FACADE - 0.05)),
		Vec3(3.6, 0.6, 0.1),
		emissive(({Color(1, 0.1, 0.08, 1), Color(0.1, 1, 0.35, 1), Color(0.2, 0.4, 1, 1)})[i], 2500)
	)
	light(
		"light_point",
		Vec3(x, 3.2, -(FACADE - 1.5)),
		nil,
		({Color(1, 0.2, 0.15, 1), Color(0.2, 1, 0.4, 1), Color(0.3, 0.5, 1, 1)})[i],
		250
	)
end

box(
	"shelter_roof",
	Vec3(54, 2.6, -(ROAD_HALF + 1.2)),
	Vec3(4.5, 0.1, 1.8),
	glass_dark
)
box("shelter_back", Vec3(54, 1.3, -(ROAD_HALF + 2.0)), Vec3(4.5, 2.6, 0.08), metal)
-- a footbridge across the street
box("bridge", Vec3(118, 6.2, 0), Vec3(4, 0.6, FACADE * 2), concrete)

-- street lamps down both sides, alternating
for i = 0, math.floor(STREET_LENGTH / LAMP_SPACING) do
	local x = i * LAMP_SPACING + 4
	local side = i % 2 == 0 and 1 or -1
	local z = side * (ROAD_HALF + 0.4)
	box("lamp_pole", Vec3(x, 3.5, z), Vec3(0.15, 7, 0.15), metal)
	box("lamp_arm", Vec3(x, 7, z - side * 0.8), Vec3(0.12, 0.12, 1.6), metal)
	box(
		"lamp_head",
		Vec3(x, 6.92, z - side * 1.5),
		Vec3(0.5, 0.12, 0.3),
		emissive(LAMP_COLOR, 60000)
	)
	local lamp = light("light_spot", Vec3(x, 6.8, z - side * 1.5), QuatDeg3(-90, 0, 0), LAMP_COLOR, 6000)
	lamp:SetInnerCone(50)
	lamp:SetOuterCone(75)
end

climate.SetPreset("rain", 0)
weather.SetRain(6)
weather.SetLocation(10.78, 106.7)
weather.SetTime(1791640800)
weather.SetTimeScale(0)
local cam = render3d.GetCamera()
cam:SetPosition(Vec3(-4, 1.7, -2))
cam:SetAngles(Deg3(0, -90, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())

	if rig.player_input and rig.player_input.SyncFromCamera then
		rig.player_input:SyncFromCamera(cam)
	end
end

return root
