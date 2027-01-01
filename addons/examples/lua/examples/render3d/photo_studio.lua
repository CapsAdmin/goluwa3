local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local commands = import("goluwa/cli/commands.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local studio = import("lua/studio/studio.lua")
local shell = import("lua/examples/render3d/fog_scenes/shell.lua")
import("lua/examples/photo_studio/presets.lua")
import("lua/saved_views.lua").SetScene()

if _G.photo_studio then _G.photo_studio:Remove() end

local WIDTH, HEIGHT, DEPTH, WALL = 12, 5, 12, 0.3
local room = Entity.New{Name = "photo studio room", Parent = Entity.World}
room:AddComponent("transform")
_G.photo_studio = room
-- it is night outside: without ray tracing nothing keeps the light of the sky out of the room
weather.SetTime(1791640800)
local floor, wall = shell.Matte(0.12), shell.Matte(0.25)
shell.Box(
	room,
	"floor",
	Vec3(0, -WALL / 2, 0),
	Vec3(WIDTH + WALL * 2, WALL, DEPTH + WALL * 2),
	floor
)
shell.Box(
	room,
	"ceiling",
	Vec3(0, HEIGHT + WALL / 2, 0),
	Vec3(WIDTH + WALL * 2, WALL, DEPTH + WALL * 2),
	wall
)
shell.Box(
	room,
	"back",
	Vec3(0, HEIGHT / 2, -DEPTH / 2 - WALL / 2),
	Vec3(WIDTH + WALL * 2, HEIGHT, WALL),
	wall
)
shell.Box(
	room,
	"front",
	Vec3(0, HEIGHT / 2, DEPTH / 2 + WALL / 2),
	Vec3(WIDTH + WALL * 2, HEIGHT, WALL),
	wall
)
shell.Box(
	room,
	"left",
	Vec3(-WIDTH / 2 - WALL / 2, HEIGHT / 2, 0),
	Vec3(WALL, HEIGHT, DEPTH),
	wall
)
shell.Box(
	room,
	"right",
	Vec3(WIDTH / 2 + WALL / 2, HEIGHT / 2, 0),
	Vec3(WALL, HEIGHT, DEPTH),
	wall
)
local panel = Entity.New{Name = "control panel", Parent = room, prefab = {Path = "studio/control_panel"}}
panel.transform:SetPosition(Vec3(3, 0, 2.5))
panel.transform:SetRotation(QuatDeg3(0, 20, 0))

commands.Add("studio_subjects=boolean", function(on)
	studio.SetSubjects(on)
end)

commands.Add("studio_preset=string", function(name)
	studio.Apply(name)
end)

studio.Apply(studio.presets[1].Name)
