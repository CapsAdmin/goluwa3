local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local water = import("goluwa/render3d/water/water.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local commands = import("goluwa/cli/commands.lua")
local props = import("lua/props/props.lua")
local shell = import("lua/examples/render3d/fog_scenes/shell.lua")
import("lua/saved_views.lua").SetScene()

if _G.fog_lighthouse then _G.fog_lighthouse:Remove() end

local root = Entity.New{Name = "fog_lighthouse", Parent = Entity.World}
root:AddComponent("transform")
_G.fog_lighthouse = root
local ROCK_TOP = 3
local MODEL = "models/props/building/lighthouse.lua"
local LAMP = Vec3(0, ROCK_TOP + 28 + 2.3, 0)
local BEAM_COLOR = Color(1, 0.93, 0.8, 1)
local rock = shell.Matte(0.22)
local rand = shell.Random(5)

for i = 1, 40 do
	local a = rand() * math.pi * 2
	local d = rand() * 16
	local size = Vec3(4 + rand() * 7, 3 + rand() * 4, 4 + rand() * 7)
	shell.Box(
		root,
		"rock",
		Vec3(math.cos(a) * d, ROCK_TOP - size.y / 2 + rand() * 0.6, math.sin(a) * d),
		size,
		rock,
		QuatDeg3((rand() - 0.5) * 20, rand() * 360, (rand() - 0.5) * 20)
	)
end

local tower = Entity.New{
	Name = "lighthouse",
	Parent = root,
	transform = {Position = Vec3(0, ROCK_TOP, 0)},
	rigid_body = {ShapeModelPath = MODEL, MotionType = "static"},
}
tower:AddComponent("visual"):SetModelPath(MODEL)
shell.Box(
	root,
	"keeper_house",
	Vec3(10, ROCK_TOP + 2, 7),
	Vec3(8, 4, 6),
	shell.Matte(0.7),
	QuatDeg3(0, 25, 0)
)

for _, info in ipairs{{LAMP + Vec3(0, 1.1, 0), 4000, 0.4}, {Vec3(12, ROCK_TOP + 3, 12.5), 150, 0.1}} do
	local lamp = Entity.New{Name = "lamp", Parent = root}
	lamp:AddComponent("transform"):SetPosition(info[1])
	local light = lamp:AddComponent("light_point")
	light:SetColor(Color(1, 0.8, 0.55, 1))
	light:SetLumen(info[2])
	light:SetSourceRadius(info[3])
end

local beams = {}

for i = 1, 2 do
	local beam = Entity.New{Name = "beam", Parent = root}
	beam:AddComponent("transform")
	local light = beam:AddComponent("light_spot")
	light:SetColor(BEAM_COLOR)
	light:SetLumen(30000)
	light:SetInnerCone(1.5)
	light:SetOuterCone(3.5)
	light:SetSourceRadius(0.3)
	light:SetRange(3000)
	beams[i] = beam
end

local period = 10

commands.Add("fog_lighthouse_period=number[10]", function(seconds)
	period = seconds
end)

event.AddListener("Update", "fog_lighthouse_beams", function()
	if not root:IsValid() then return event.destroy_tag end

	local yaw = system.GetElapsedTime() / period * 360

	for i, beam in ipairs(beams) do
		local rotation = QuatDeg3(-1.5, yaw + (i - 1) * 180, 0)
		-- the lens is glass and would stop the shadow rays toward a light inside it
		beam.transform:SetPosition(LAMP + rotation:VecMul(orientation.FORWARD_VECTOR))
		beam.transform:SetRotation(rotation)
	end
end)

render3d.SetOceanEnabled(true)
render3d.SetOceanLevel(0)
water.SetOcean{
	WindSpeed = 7,
	WindDirection = 0.6,
	SwellHeight = 0.4,
	SwellWavelength = 90,
	SwellDirection = 0.4,
}
shell.SetNight(1500, 4000)
shell.Spawn(root, Vec3(3, ROCK_TOP + 0.6, 15), 0)
