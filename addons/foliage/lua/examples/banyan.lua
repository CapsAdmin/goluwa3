local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local foliage = import("lua/foliage/foliage.lua")
import("lua/saved_views.lua").SetScene()
local WIND_STEP = 1
local SUN_STEP = 10
local state = {seed = 1, wind = 4, elevation = 40, azimuth = 150}

if _G.banyan_example then _G.banyan_example:Remove() end

local root = Entity.New{Name = "banyan_example", Parent = Entity.World}
root:AddComponent("transform")
_G.banyan_example = root
shapes.Box{
	Name = "banyan_example_ground",
	Parent = root,
	Position = Vec3(0, -1, 0),
	Size = Vec3(120, 2, 120),
	Material = shapes.Material{Color = Color(0.32, 0.28, 0.24, 1), Roughness = 0.95, Metallic = 0},
	RigidBody = {MotionType = "static", Friction = 0.8, Restitution = 0},
}
local tree = Entity.New{Name = "banyan_example_tree", Parent = root}
tree:AddComponent("transform")
tree:AddComponent("visual")

local function apply()
	local path = foliage.RegisterModel(
		("models/foliage/trees/banyan_example_%d.lua"):format(state.seed),
		"banyan",
		{seed = state.seed}
	)
	tree.visual:SetModelPath(path)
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

event.AddListener("KeyInput", "banyan_example", function(key, press)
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
	elseif key == "insert" then
		state.azimuth = (state.azimuth + SUN_STEP * 3) % 360
	else
		return
	end

	apply()
end)

event.AddListener("Draw2D", "banyan_example", function()
	debug_draw.DrawTextBlock(
		{
			"cây đa (banyan)",
			(
				"seed %d   [ ] change"
			):format(state.seed),
			(
				"wind %d m/s   pageup/pagedown"
			):format(state.wind),
			(
				"sun %d° up, %d°   home/end, insert turns"
			):format(state.elevation, state.azimuth),
		},
		16,
		16,
		{title_color = Color(0.8, 1, 0.7, 1)}
	)
end)

root:CallOnRemove(function()
	event.RemoveListener("KeyInput", "banyan_example")
	event.RemoveListener("Draw2D", "banyan_example")
end)

local cam = render3d.GetCamera()
cam:SetPosition(Vec3(6, 1.7, 13))
cam:SetAngles(Deg3(-2, 25, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())
	rig.player_input:SyncFromCamera(cam)
end

return root
