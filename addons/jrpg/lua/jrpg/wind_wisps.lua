local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local ribbons = import("goluwa/render3d/vfx/blade_ribbons.lua")
local system = import("goluwa/system.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
-- wind is only seen by what it does: strands of air that curl up, a whirl over the ground and cuts that come after the
-- blade has passed
local UP = Vec3(0, 1, 0)
local DOWN = Vec3(0, -1, 0)
local DRAG = 2.4
local SHED_SPACING = 0.75
local GUST_REST = 0.25
-- radians between two points of a trail that goes round
local STEP_ANGLE = 0.25
local last_gust = -math.huge

local function get_random_direction()
	local z = math.randomf(-1, 1)
	local angle = math.random() * math.pi * 2
	local r = math.sqrt(1 - z * z)
	return Vec3(math.cos(angle) * r, z, math.sin(angle) * r)
end

local function get_across(direction)
	local across = direction:GetCross(get_random_direction())
	return across:GetNormalized()
end

-- out of p.position along p.way, p.wide apart, with the speed p.reach. It goes straight and then rolls up
clips.RegisterScript(
	"wind_wisp",
	{
		Init = function(p)
			local direction = (p.way + get_random_direction() * p.wide):GetNormalized()
			return {
				position = p.position + get_random_direction() * p.wide * 0.2,
				velocity = direction * p.reach * math.randomf(0.5, 1.3),
				axis = get_across(direction),
				turn = math.randomf(9, 26),
			}
		end,
		Push = function(p, v, trail, data, dt)
			local velocity, position = data.velocity, data.position
			local turn = data.turn * math.min(v.time * 3.5, 1) ^ 1.3 * dt
			local around = data.axis:GetCross(velocity)
			local slow = math.exp(-DRAG * dt)
			velocity.x = (velocity.x + around.x * turn) * slow
			velocity.y = (velocity.y + around.y * turn) * slow
			velocity.z = (velocity.z + around.z * turn) * slow
			position.x = position.x + velocity.x * dt
			position.y = position.y + velocity.y * dt
			position.z = position.z + velocity.z * dt
			trail:ShiftXYZ(position.x, position.y, position.z)
		end,
	}
)
-- up and around p.position, which is on the ground, wider the higher it gets. p.size is about its height in meters
clips.RegisterScript(
	"wind_whirl",
	{
		Init = function(p, i)
			return {
				angle = i * 2.4,
				speed = math.randomf(9, 15),
				height = math.randomf(0, 0.35),
				rise = math.randomf(0.5, 1.15),
				wide = math.randomf(0.7, 1.25),
				phase = math.random() * 6.28,
			}
		end,
		Push = function(p, v, trail, data, dt)
			local steps = math.clamp(math.ceil(data.speed * dt / STEP_ANGLE), 1, 6)
			local position = p.position

			for step = 1, steps do
				local time = v.time - dt * (steps - step) / steps
				local height = data.height + data.rise * time
				local angle = data.angle + data.speed * time / (0.75 + height * 0.5)
				local radius = (
						0.2 + 0.36 * height + 0.05 * math.sin(time * 9 + data.phase)
					) * data.wide * p.size
				trail:ShiftXYZ(
					position.x + math.cos(angle) * radius,
					position.y + 0.05 + height * p.size,
					position.z - math.sin(angle) * radius
				)
			end
		end,
	}
)
-- strands and a leaf that come loose from the swing and go on the way the tip went
clips.RegisterScript(
	"wind_shed",
	{
		Setup = function(p, state)
			state.last = p.tip:Copy()
			state.left = SHED_SPACING * math.random()
		end,
		Update = function(p, v, state, dt)
			local moved = p.tip - state.last
			local distance = moved:GetLength()
			state.left = state.left - distance * p.power
			state.last = p.tip:Copy()

			if state.left > 0 or distance < 1e-3 then return end

			state.left = SHED_SPACING * math.randomf(0.6, 1.4)
			clips.Play(
				"jrpg_wind_curl",
				{
					position = p.base + (p.tip - p.base) * math.randomf(0.65, 1),
					way = moved / distance,
					wide = 0.3,
					reach = math.min(distance / dt, 14) * 0.2,
				}
			)
		end,
		Remove = function() end,
	}
)
clips.RegisterScript(
	"wind_burst_wisps",
	{
		Event = function(p)
			clips.Play(
				"jrpg_wind_curls",
				{
					position = p.position,
					way = p.lean or p.burst,
					wide = p.cut and 0.55 or 1.2,
					reach = 2.6 + 1.4 * p.strength,
				}
			)
		end,
	}
)

do
	local CUT = {
		Color = {0.62, 0.95, 0.82, 1},
		CoreColor = {0.95, 1, 0.98, 1},
		Crescent = 1,
		EndColor = {0.16, 0.4, 0.36, 1},
		ExposureCompensation = 1.1,
		From = 150,
		Life = 0.3,
		Samples = 32,
		Taper = 0.3,
		Time = 0.05,
		To = 30,
		Wind = 1,
	}
	-- the air cuts again behind the blade, each time at another angle
	clips.RegisterScript(
		"wind_cuts",
		{
			Event = function(p)
				local count = p.heavy and 5 or 3

				for i = 1, count do
					local along = (p.cut * (i % 2 == 0 and -1 or 1) + get_random_direction() * 0.45):GetNormalized()
					local out = (p.normal + get_random_direction() * 0.5)
					out = (out - along * out:GetDot(along)):GetNormalized()
					local radius = math.randomf(0.7, 1.15) * (0.7 + 0.3 * p.strength)
					local config = table.shallow_copy(CUT)
					config.Delay = 0.03 + (i - 1) * math.randomf(0.04, 0.07)
					config.Outer = radius
					config.Inner = radius * math.randomf(0.72, 0.86)
					config.Strength = math.randomf(0.35, 0.6)
					ribbons.Arc(
						config,
						p.position - out * radius * 0.85 + get_random_direction() * 0.12,
						along,
						out
					)
				end
			end,
		}
	)
end

-- a whirlwind on the ground below: under heavy blows, and a smaller one where a spell hits
clips.RegisterScript(
	"wind_rise",
	{
		Event = function(p)
			if p.cut and not p.heavy then return end

			local hit = physics.RayCast(p.position, DOWN, 3)

			if not hit then return end

			clips.Play(
				"jrpg_wind_whirl",
				{
					position = p.position + DOWN * hit.distance,
					color = p.color,
					up = UP,
					burst = UP,
					type_name = p.type_name,
					debris = p.heavy and 16 or 5,
					size = p.heavy and 2.2 or 1.3,
				}
			)
		end,
	}
)
clips.RegisterScript(
	"wind_voice",
	{
		Event = function(p)
			if p.cut and not p.heavy then
				return blade_sounds.Play("wind_hit", p.position, p.volume, math.randomf(0.94, 1.06))
			end

			local now = system.GetElapsedTime()

			if now - last_gust < GUST_REST then return end

			last_gust = now
			blade_sounds.Play("wind_gust", p.position, p.volume * 1.1, math.randomf(0.95, 1.05))
		end,
	}
)
