local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local ribbons = import("goluwa/render3d/vfx/blade_ribbons.lua")
local system = import("goluwa/system.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
-- dark magic rots: roots that grow out of what is hit, a frayed wound along the cut, and under heavy hits and spells a hole
-- that opens and falls shut over roots that run out over the ground
local UP = Vec3(0, 1, 0)
local DOWN = Vec3(0, -1, 0)
local DRAG = 3.2
local REST = 0.25
local last_burst = -math.huge
-- from p.position in the plane of p.way and p.across with the speed p.reach, p.wide apart, or all around with p.round
clips.RegisterScript(
	"dark_roots",
	{
		Init = function(p, i)
			local angle = p.round and i * 2.4 or math.randomf(-1, 1) * p.wide * 1.4
			return {
				position = p.position + (
						p.way * math.randomf(-1, 1) + p.across * math.randomf(-1, 1)
					) * 0.08,
				angle = angle,
				bend = math.randomf(-3, 3),
				speed = p.reach * math.randomf(0.5, 1.4),
				left = math.randomf(0.02, 0.1),
			}
		end,
		Push = function(p, v, trail, data, dt)
			data.speed = data.speed * math.exp(-DRAG * dt)
			local distance = data.speed * dt
			local position = data.position

			while distance > 0 do
				local step = math.min(distance, data.left)
				local along, across = math.cos(data.angle) * step, math.sin(data.angle) * step
				position.x = position.x + p.way.x * along + p.across.x * across
				position.y = position.y + p.way.y * along + p.across.y * across
				position.z = position.z + p.way.z * along + p.across.z * across
				trail:ShiftXYZ(position.x, position.y, position.z)
				distance = distance - step
				data.left = data.left - step
				data.angle = data.angle + data.bend * step

				if data.left <= 0 then
					-- a kink, and it bends the other way
					data.angle = data.angle + math.randomf(-0.7, 0.7)
					data.bend = -math.sign(data.bend) * math.randomf(1, 9)
					data.left = math.randomf(0.02, 0.13)
				end
			end
		end,
	}
)
local WOUND = {
	Color = {0.42, 0.07, 0.95, 1},
	CoreColor = {0.8, 0.5, 1, 1},
	Corrupt = 0.7,
	Crescent = 1,
	Dark = 1,
	EndColor = {0.1, 0.01, 0.25, 1},
	ExposureCompensation = 1.1,
	From = 118,
	Life = 0.4,
	Samples = 32,
	Strength = 0.4,
	Taper = 0,
	Time = 0.04,
	To = 62,
}

local function get_across(way)
	local across = way:GetCross(math.abs(way.y) > 0.9 and Vec3(1, 0, 0) or UP)
	return across:GetCross(way):GetNormalized()
end

local function grow_roots(position, reach, size)
	clips.Play(
		"jrpg_dark_ground",
		{
			position = position,
			way = Vec3(1, 0, 0),
			across = Vec3(0, 0, 1),
			reach = reach,
			round = true,
			size = size,
			spread = 40,
			up = UP,
			wide = 1,
		}
	)
end

clips.RegisterScript(
	"dark_ground",
	{
		Event = function(p)
			grow_roots(p.position + UP * 0.03, 7 * p.size, p.size)
		end,
	}
)
-- out of a move of the blade: along a thrust, or to all sides
clips.RegisterScript(
	"dark_burst_roots",
	{
		Event = function(p)
			local thrust = p.burst == p.forward
			clips.Play(
				"jrpg_dark_roots",
				{
					position = p.position,
					way = thrust and p.forward or p.right,
					across = UP,
					wide = 0.18,
					round = not thrust,
					reach = (thrust and 11 or 7) * p.size,
				}
			)
		end,
	}
)

local function collapse(p)
	clips.Play(
		"jrpg_dark_collapse",
		{position = p.position, power = p.heavy and 1.2 or 0.8, up = UP}
	)
	local hit = physics.RayCast(p.position, DOWN, 3)

	if not hit then return end

	grow_roots(
		p.position + DOWN * (hit.distance - 0.03),
		p.heavy and 8 or 5,
		p.heavy and 1.5 or 0.9
	)
end

clips.RegisterScript(
	"dark_burst",
	{
		Event = function(p)
			local way = p.lean or p.burst
			clips.Play(
				"jrpg_dark_roots",
				{
					position = p.position,
					way = way,
					across = get_across(way),
					wide = p.cut and 0.7 or 2,
					reach = 4 + 2 * p.strength,
				}
			)

			if p.cut then
				local out = (p.normal - p.cut * p.normal:GetDot(p.cut)):GetNormalized()
				local radius = 1.5 + 0.4 * p.strength
				local config = table.shallow_copy(WOUND)
				config.Outer = radius
				config.Inner = radius - 0.55
				ribbons.Arc(config, p.position - out * (radius - 0.12), p.cut, out)

				if not p.heavy then
					return blade_sounds.Play("dark_hit", p.position, p.volume)
				end
			end

			local now = system.GetElapsedTime()

			if now - last_burst < REST then return end

			last_burst = now
			collapse(p)
			blade_sounds.Play("dark_chord", p.position, p.volume * 1.1)
		end,
	}
)
