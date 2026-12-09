local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local climate = import("goluwa/render3d/sky/climate.lua")
local foliage = import("lua/foliage/foliage.lua")

if _G.snow_edge_cases then _G.snow_edge_cases:Remove() end

local root = Entity.New{Name = "snow_edge_cases", Parent = Entity.World}
root:AddComponent("transform")
_G.snow_edge_cases = root
local dark = Material.FromConfig{Color = Color(0.08, 0.06, 0.05, 1), Roughness = 0.8, Metallic = 0}
local metal = Material.FromConfig{Color = Color(0.1, 0.1, 0.11, 1), Roughness = 0.5, Metallic = 0}
local stone = Material.FromConfig{Color = Color(0.3, 0.29, 0.27, 1), Roughness = 0.9, Metallic = 0}

local function box(name, position, size, material, rotation)
	return shapes.Box{
		Name = name,
		Parent = root,
		Position = position,
		Size = size,
		Rotation = rotation,
		Material = material or dark,
		RigidBody = {MotionType = "static"},
	}
end

box("ground", Vec3(0, -0.25, 0), Vec3(40, 0.5, 40), stone)

-- a railing: 5 cm posts and top rail, a 3 cm middle rail
for i = -3, 3 do
	box("railing_post", Vec3(i * 1.2, 0.5, 3), Vec3(0.05, 1, 0.05), metal)
end

box("railing_top", Vec3(0, 1.0, 3), Vec3(7.3, 0.05, 0.05), metal)
box("railing_middle", Vec3(0, 0.55, 3), Vec3(7.3, 0.03, 0.03), metal)
-- bars 10 and 20 cm wide
box("bar_10cm", Vec3(-1, 1.0, 4.2), Vec3(2.0, 0.05, 0.1), metal)
box("bar_20cm", Vec3(1.5, 1.0, 4.2), Vec3(2.0, 0.05, 0.2), metal)

-- branches: horizontal round bars 3, 8 and 20 cm thick
for i, radius in ipairs({0.015, 0.04, 0.1}) do
	shapes.Capsule{
		Name = "branch",
		Parent = root,
		Position = Vec3(-3 + i * 2, 1.6, 5.5),
		Rotation = QuatDeg3(0, 0, 90),
		Radius = radius,
		Height = 1.6,
		Material = dark,
		RigidBody = {MotionType = "static"},
	}
end

-- a bench: seat plank and back
box("bench_seat", Vec3(3.5, 0.45, 1), Vec3(1.6, 0.05, 0.4))
box("bench_back", Vec3(3.5, 0.8, 1.2), Vec3(1.6, 0.4, 0.04))
-- a lamp: pole and head
box("lamp_head", Vec3(-3.5, 2.2, 1), Vec3(0.5, 0.12, 0.3), metal)
box("lamp_pole", Vec3(-3.5, 1.1, 1), Vec3(0.04, 2.2, 0.04), metal)
-- a roof slab on posts: snow on top out to its edge, a sheltered patch under it
box("roof", Vec3(-1, 2.4, -3), Vec3(3, 0.15, 2), stone)

for _, x in ipairs({-2.4, 0.4}) do
	box("roof_post", Vec3(x, 1.2, -3), Vec3(0.12, 2.4, 0.12), stone)
end

-- a large sphere: snow on its crown thinning down its curving sides
shapes.Sphere{
	Name = "sphere",
	Parent = root,
	Position = Vec3(-6, 1.5, 2),
	Radius = 1.5,
	Material = stone,
	RigidBody = {MotionType = "static"},
}
-- a flat slab with a pattern on it: a checker of 20 cm blocks 8 cm tall and a row of thin ribs, to see how relief
-- under the snow shows through at its top
box("pattern_slab", Vec3(6.5, 0.05, 3), Vec3(3, 0.1, 3), stone)

for ix = 0, 6 do
	for iz = 0, 6 do
		if (ix + iz) % 2 == 0 then
			box(
				"pattern_block",
				Vec3(5.3 + ix * 0.4, 0.14, 1.8 + iz * 0.4),
				Vec3(0.2, 0.08, 0.2),
				dark
			)
		end
	end
end

for i = 0, 5 do
	box("pattern_rib", Vec3(5.3 + i * 0.45, 0.14, 4.4), Vec3(0.04, 0.08, 0.5), metal)
end

-- a curb step and a plank sloping at 30 degrees
box("curb", Vec3(3.5, 0.08, -3), Vec3(3, 0.16, 1), stone)
box("slope", Vec3(6.5, 0.5, -3), Vec3(2, 0.05, 1), dark, QuatDeg3(0, 0, 30))

-- a tree: snow on a crown of twigs and leaf cards, sheltering the ground under it
do
	local tree = Entity.New{Name = "tree", Parent = root}
	tree:AddComponent("transform"):SetPosition(Vec3(1, 0, 9))
	tree:AddComponent("visual"):SetModelPath(foliage.RegisterModel("models/foliage/trees/snow_edge_cases_oak.lua", "oak", {seed = 5}))
	-- a bare tree: every branch open to the sky, carrying a ridge of snow
	local bare = Entity.New{Name = "bare_tree", Parent = root}
	bare:AddComponent("transform"):SetPosition(Vec3(-5, 0, 9))
	bare:AddComponent("visual"):SetModelPath(
		foliage.RegisterModel("models/foliage/trees/snow_edge_cases_bare.lua", "dead_tree", {seed = 3})
	)
	-- a pine: needle sprays on crossed cards, the shape snow loads most
	local pine = Entity.New{Name = "pine", Parent = root}
	pine:AddComponent("transform"):SetPosition(Vec3(9, 0, 9))
	pine:AddComponent("visual"):SetModelPath(
		foliage.RegisterModel("models/foliage/trees/snow_edge_cases_pine.lua", "pine", {seed = 2})
	)
end

climate.SetPreset("snow", 0)
weather.SetSnowDepth(0.3)
weather.SetTime(1791640800 - 10 * 3600)
weather.SetTimeScale(0)
local cam = render3d.GetCamera()
cam:SetPosition(Vec3(0, 2.4, -6))
cam:SetAngles(Deg3(-15, 180, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())

	if rig.player_input and rig.player_input.SyncFromCamera then
		rig.player_input:SyncFromCamera(cam)
	end
end

return root
