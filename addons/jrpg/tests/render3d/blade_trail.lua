local T = import("test/environment.lua")
local Color = import("goluwa/structs/color.lua")

T.Test3D("the blade trail clip follows the base and tip params and fades out when it is ended", function()
	local Vec3 = import("goluwa/structs/vec3.lua")
	local Color = import("goluwa/structs/color.lua")
	local Entity = import("goluwa/entities/entity.lua")
	local clips = import("goluwa/render3d/animation/clips.lua")
	import("lua/jrpg/effects.lua")
	local params = {
		color = Color(1, 0.5, 0.2, 1),
		color_end = Color(1, 0.1, 0, 1),
		power = 1,
		base = Vec3(0, 1, 0),
		tip = Vec3(0, 2, 0),
		center = Vec3(0, 1, 1),
		position = Vec3(0, 2, 0),
	}
	local clip = clips.Play("jrpg_blade_trail", params, true)
	T(clip.states[1].ribbon ~= nil)["=="](true)

	for i = 1, 5 do
		params.tip:Set(i * 0.2, 2, 0)
		params.position:Set(i * 0.2, 2, 0)
		T(clip:Update(0, 0.016))["=="](true)
	end

	T(clip.values.release)["=="](1)
	T(clip.states[1].tip:Distance(params.tip))["<"](0.001)
	clip:End(0.5)
	T(clip:Update(0, 0.25))["=="](true)
	T(math.abs(clip.values.release - 0.5) < 0.001)["=="](true)
	T(clip:Update(0, 0.3))["=="](false)
	clip:Remove()

	for _, child in ipairs(Entity.World:GetChildrenList()) do
		child:Remove()
	end
end)

T.Test3D("a swinging melee weapon plays one blade trail clip, feeds it the blade, turns its edge to the swing and ends the trail with it", function()
	local Vec3 = import("goluwa/structs/vec3.lua")
	local Quat = import("goluwa/structs/quat.lua")
	local Entity = import("goluwa/entities/entity.lua")
	local surface_overlays = import("goluwa/render3d/surfaces/overlays.lua")
	local movesets = import("lua/movesets.lua")
	local actors = import("lua/actors.lua")
	local BladeVisuals = import("lua/jrpg/blade_visuals.lua")
	local swinging = true
	local tip = Vec3(0, 2, 0)
	local base = Vec3(0, 1, 0)
	local edge

	local function node(position)
		return {
			transform = {
				GetWorldMatrix = function()
					return {GetTranslation = ||->position:Unpack()}
				end,
				GetWorldRotation = ||->Quat(0, 0, 0, 1),
				SetRotation = function(_, rotation)
					edge = rotation
				end,
			},
		}
	end

	local nodes = {
		blade_base = node(base),
		blade_tip = node(tip),
		sword = node(base),
		grip_shift = node(base),
		blade_energy = {},
	}
	local visuals = BladeVisuals.New{
		Owner = {
			weapon = {IsSheathed = ||->false, Attributes = {}},
			prefab = {GetNode = |_,name|->nodes[name]},
		},
		SwingPitch = 1,
		EffectSize = 1,
		EdgeCount = 1,
		SwingSounds = {},
		Sound = "sword",
		TrailColor = Color(1, 1, 1, 1),
		TrailEndColor = Color(0, 0, 1, 1),
	}
	local saved = {movesets.GetMove, movesets.IsSwinging, actors.GetCenter, surface_overlays.Add}
	movesets.GetMove = ||->{Events = {}}
	local swing = {Damage = 1}
	movesets.IsSwinging = ||->swinging and swing or nil
	actors.GetCenter = ||->Vec3(0, 1, 1)
	surface_overlays.Add = ||->{
		SetIntensity = function() end,
		Remove = function() end,
	}
	local holder = {}
	visuals:Update(0.016, holder, "swing", 0.1)
	local clip = visuals.trail
	T(clip ~= nil)["=="](true)

	for i = 1, 20 do
		tip:Set(0, 2 + i * 0.3, 0)
		visuals:Update(0.016, holder, "swing", 0.1 + i * 0.01)
	end

	T(visuals.trail)["=="](clip)
	T(clip.params.tip.y)["=="](8)
	T(clip.params.base.y)["=="](1)
	T(clip.params.position.y)["=="](8)
	T((edge:VecMul(Vec3(-1, 0, 0)) - Vec3(0, 1, 0)):GetLength() < 0.05)["=="](true)
	swinging = false
	visuals:Update(0.016, holder, "swing", 0.5)
	T(visuals.trail)["=="](nil)
	T(clip.release_duration ~= nil)["=="](true)
	clip:Stop()
	movesets.GetMove, movesets.IsSwinging, actors.GetCenter, surface_overlays.Add = unpack(saved)

	for _, child in ipairs(Entity.World:GetChildrenList()) do
		child:Remove()
	end
end)
