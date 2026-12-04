local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local commands = import("goluwa/cli/commands.lua")
local shell = import("lua/examples/render3d/fog_scenes/shell.lua")
import("lua/saved_views.lua").SetScene()

if _G.fog_cube_shell then _G.fog_cube_shell:Remove() end

local root = Entity.New{Name = "fog_cube_shell", Parent = Entity.World}
root:AddComponent("transform")
_G.fog_cube_shell = root
local CENTER = Vec3(0, 7, 0)
shell.Box(root, "ground", Vec3(0, -0.5, 0), Vec3(400, 1, 400), shell.Matte(0.25))
local light = shell.Build(root, CENTER)
shell.SetLight(light, "emitter")
shell.SetNight(120, 3000)

commands.Add("fog_cube_light=string[emitter]", function(kind)
	shell.SetLight(light, kind)
end)

shell.Spawn(root, Vec3(0, 0, 45), 0)
