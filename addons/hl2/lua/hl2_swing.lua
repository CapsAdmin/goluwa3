local animations = import("lua/animations.lua")
local character_scale = import("lua/character_scale.lua")
local damage = import("lua/damage.lua")
local bullets = import("lua/bullets.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local hl2_swing = {}
hl2_swing.Action = "hl2_swing"
hl2_swing.Duration = 0.5
-- what gmod plays for the melee hold type. A body without the clip swings its aim
animations.Register(
	hl2_swing.Action,
	{
		Kind = "action",
		FadeIn = 0.06,
		Exit = 0.12,
		Layer = {Clip = "range_melee", Keys = {{0, 0}, {1, 1, ease = "linear"}}},
		AimKeys = {{0, 0, 0}, {0.2, 0.15, 0.7}, {0.5, -0.2, -0.45}, {1, 0, 0}},
	}
)
-- where that has the crowbar while it comes down: the hand and the tip from the eye, with the view along -z. Measured
-- from the drawn character, because a server does not pose the ones it has
local PATH = {
	{0.3, 0.248, 0.181, -0.333, 0.308, 0.131, 0.132},
	{0.325, 0.192, 0.119, -0.496, 0.315, 0.228, -0.055},
	{0.35, 0.074, -0.02, -0.689, 0.237, 0.358, -0.46},
	{0.375, -0.076, -0.269, -0.778, -0.041, 0.161, -0.965},
	{0.4, -0.15, -0.434, -0.756, -0.383, -0.17, -1.068},
	{0.425, -0.213, -0.51, -0.738, -0.672, -0.489, -0.839},
	{0.45, -0.291, -0.613, -0.665, -0.684, -0.797, -0.483},
	{0.475, -0.362, -0.681, -0.557, -0.623, -0.815, -0.188},
	{0.5, -0.41, -0.724, -0.427, -0.484, -0.754, 0.037},
}
local MEASURED_LENGTH = 0.47
local FIRST, LAST = PATH[1][1], PATH[#PATH][1]

for _, key in ipairs(PATH) do
	key.ease = "linear"
end

-- what the arms turn about when the character looks up and down, from the eye
local PIVOT = Vec3(0, -0.13, 0.13)
local RADIUS = 0.1
-- the parts of the weapon that hit, from the hand to the tip. The tip is first
local POINTS = {1, 0.7, 0.35}
local sample = {0, 0, 0, 0, 0, 0}

-- length is from the hand to the tip
function hl2_swing.Start(character, length)
	return {character = character, length = length, time = 0, points = nil, struck = {}}
end

local function get_points(swing, phase, aim)
	local character = swing.character
	local scale = character_scale.Get(character)
	local pivot = bullets.GetEye(character) + character.transform:GetRotation():VecMul(PIVOT) * scale
	animations.SampleKeys(PATH, phase, sample, 6)
	local hand = Vec3(sample[1], sample[2], sample[3])
	local reach = (Vec3(sample[4], sample[5], sample[6]) - hand) * (swing.length / MEASURED_LENGTH)
	local points = {}

	for i, along in ipairs(POINTS) do
		points[i] = pivot + aim:VecMul(hand + reach * along - PIVOT) * scale
	end

	return points
end

-- something between the character and what was hit is hit in its place, so the weapon does not reach through a wall it
-- was already past
local function get_unobstructed(character, hit)
	local eye = bullets.GetEye(character)
	local path = hit.point - eye
	local first = damage.Sweep(eye, path, character)

	if first and (first.point - eye):GetLength() < path:GetLength() - RADIUS * 2 then
		return first
	end

	return hit
end

-- moves the weapon on by dt and calls on_hit(hit, direction, victim) for what it runs into: every victim once, until it
-- meets something that is not one. Returns false when the swing is over
function hl2_swing.Update(swing, dt, aim, on_hit)
	local character = swing.character
	local pose = character.character_pose

	if pose and pose:IsStunned() then return false end

	swing.time = swing.time + dt * (pose and pose:GetTimeScale() or 1)
	local phase = swing.time / hl2_swing.Duration

	if phase < FIRST then return true end

	local from = swing.points or get_points(swing, FIRST, aim)
	local to = get_points(swing, math.min(phase, LAST), aim)
	swing.points = to

	for i = 1, #POINTS do
		local movement = to[i] - from[i]

		if movement:GetLength() > 1e-4 then
			local hit = damage.Sweep(from[i], movement, character, RADIUS)

			if hit then
				hit = get_unobstructed(character, hit)
				local victim = hit.entity and damage.GetVictim(hit.entity)

				if not (victim and victim.health) then
					on_hit(hit, movement:GetNormalized())
					return false
				end

				if not swing.struck[victim] then
					swing.struck[victim] = true
					on_hit(hit, movement:GetNormalized(), victim)
				end
			end
		end
	end

	return phase < LAST
end

return hl2_swing
