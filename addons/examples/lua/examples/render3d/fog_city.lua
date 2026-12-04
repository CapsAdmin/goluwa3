local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local commands = import("goluwa/cli/commands.lua")
local shell = import("lua/examples/render3d/fog_scenes/shell.lua")
import("lua/saved_views.lua").SetScene()

if _G.fog_city then _G.fog_city:Remove() end

local root = Entity.New{Name = "fog_city", Parent = Entity.World}
root:AddComponent("transform")
_G.fog_city = root
local CENTER = Vec3(0, 7, 0)
shell.Box(root, "ground", Vec3(0, -0.5, 500), Vec3(3000, 1, 3000), shell.Matte(0.25))
local light = shell.Build(root, CENTER)
shell.SetLight(light, "emitter")
local rand = shell.Random(11)
local block = shell.Matte(0.35)

for i = 1, 160 do
	local a = rand() * math.pi * 2
	local d = 15 + rand() * 180
	local size = Vec3(2 + rand() * 8, 3 + rand() * 25, 2 + rand() * 8)
	shell.Box(
		root,
		"city_block",
		Vec3(math.cos(a) * d, size.y / 2, math.sin(a) * d),
		size,
		block,
		QuatDeg3(0, rand() * 360, 0)
	)
end

for i = 1, 120 do
	local z = 200 + rand() * 700
	local x = (rand() < 0.5 and -1 or 1) * (20 + rand() * 120)
	local size = Vec3(4 + rand() * 10, 3 + rand() * 12, 4 + rand() * 10)
	shell.Box(
		root,
		"city_block",
		Vec3(x, size.y / 2, z),
		size,
		block,
		QuatDeg3(0, rand() * 360, 0)
	)
end

shell.SetNight(2500, 6000)

commands.Add("fog_city_light=string[emitter]", function(kind)
	shell.SetLight(light, kind)
end)

shell.Box(root, "viewpoint", Vec3(0, 4, 1000), Vec3(6, 8, 6), block)
shell.Spawn(root, Vec3(0, 8, 1000), 0)
