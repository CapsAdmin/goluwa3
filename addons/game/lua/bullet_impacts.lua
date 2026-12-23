local Vec2 = import("goluwa/structs/vec2.lua")
local runtime_decals = import("goluwa/render3d/surfaces/runtime_decals.lua")
local blood = import("lua/blood.lua")
local impact_decals = import("lua/impact_decals.lua")
local sound_profiles = import("lua/sound_profiles.lua")
local sounds = import("lua/sounds.lua")
-- what a bullet leaves where it lands: a sound and a hole of the surface, and blood out of flesh. What flies off is in
-- impact_debris.lua
local bullet_impacts = {}
local SPL = 105
local KEEP = 0.08
local MAX_HOLES = 256
local HOLE_DEPTH = 0.05
local HOLE_FADE = 2
local HOLE_LIFE = 120
local holes = {}
local hole_cursor = 0

local function add_hole(position, normal, target, size, kind)
	hole_cursor = hole_cursor % MAX_HOLES + 1

	if holes[hole_cursor] then runtime_decals.Remove(holes[hole_cursor]) end

	local material, width = impact_decals.Get(kind)
	width = width * size * math.randomf(0.85, 1.15)
	local body = target:IsValid() and target.rigid_body
	holes[hole_cursor] = runtime_decals.Add{
		Position = position,
		Normal = normal,
		Material = material,
		Size = Vec2(width, width),
		Depth = HOLE_DEPTH,
		Angle = math.randomf(0, math.pi * 2),
		Lifetime = HOLE_LIFE,
		Fade = HOLE_FADE,
		Parent = body and not body:IsStatic() and target or nil,
	}
end

function bullet_impacts.CountHoles()
	return #holes
end

function bullet_impacts.ClearHoles()
	for i = #holes, 1, -1 do
		runtime_decals.Remove(holes[i])
		holes[i] = nil
	end

	hole_cursor = 0
end

function bullet_impacts.Show(info)
	local position, normal, force = info.Position, info.Normal, info.Force
	local paths = sound_profiles.Get().GetBulletImpact(info.Surface)
	sounds.Play(
		paths[math.random(#paths)],
		position,
		sounds.SPLToVolume(SPL),
		math.randomf(0.95, 1.05),
		nil,
		nil,
		nil,
		KEEP
	)
	local kind = impact_decals.GetKind(info.Surface)
	add_hole(position, normal, info.Other, info.Size, kind)

	if kind == "flesh" then
		local length = force:GetLength()
		-- out of the far side along the shot, and a little back toward the shooter
		blood.Burst(position, length > 0 and force / length or normal * -1)
		blood.Burst(position, normal, 4)
	end
end

function bullet_impacts.ShowStrike(info)
	if impact_decals.GetKind(info.Surface) == "flesh" then
		blood.Burst(info.Position, info.Normal, 5)
	end
end

return bullet_impacts
