local Vec3 = import("goluwa/structs/vec3.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
-- ropes of fire: points that fly in curls, each leaving a trail. Scripts for gpu_trail layers
local TURN_RATE = 13
local TURN_CHANGE = 5
local DRAG = 2.6
local RISE = 2.4

local function get_random_direction()
	local z = math.randomf(-1, 1)
	local angle = math.random() * math.pi * 2
	local r = math.sqrt(1 - z * z)
	return Vec3(math.cos(angle) * r, z, math.sin(angle) * r)
end

-- out of p.position along p.burst, with the speed p.reach
clips.RegisterScript(
	"fire_tendril",
	{
		Init = function(p)
			local direction = (p.burst + get_random_direction() * 0.9):GetNormalized()
			return {
				position = p.position + get_random_direction() * 0.05,
				velocity = direction * p.reach * math.randomf(0.5, 1.3),
				axis = get_random_direction(),
				turn = math.randomf(-0.35, 0.35) * TURN_RATE,
				wobble = math.randomf(0.6, 1.4) * TURN_CHANGE,
				phase = math.random() * 6.28,
			}
		end,
		Push = function(p, v, trail, data, dt)
			local velocity = data.velocity
			-- it keeps changing its mind, a steady turn would draw a circle
			local t = v.time * data.wobble + data.phase
			local turn = (data.turn + (math.sin(t * 2.3) + math.sin(t * 5.7 + 1) * 0.8) * TURN_RATE) * dt
			local axis = data.axis
			axis.x = axis.x + math.sin(t * 1.7) * dt * 4
			axis.z = axis.z + math.cos(t * 2.9) * dt * 4
			local around = axis:GetNormalized():GetCross(velocity)
			local slow = math.exp(-DRAG * dt)
			velocity.x = (velocity.x + around.x * turn) * slow
			velocity.y = (velocity.y + around.y * turn) * slow + RISE * dt
			velocity.z = (velocity.z + around.z * turn) * slow
			local position = data.position
			position.x = position.x + velocity.x * dt
			position.y = position.y + velocity.y * dt
			position.z = position.z + velocity.z * dt
			trail:ShiftXYZ(position.x, position.y, position.z)
		end,
	}
)
-- winds up and down between p.base and p.tip
clips.RegisterScript(
	"fire_wind",
	{
		Init = function(p, i)
			return {
				phase = i * 2.4 + math.random(),
				speed = math.randomf(0.8, 1.25),
				radius = math.randomf(0.025, 0.055),
			}
		end,
		Push = function(p, v, trail, data)
			local base, tip = p.base, p.tip
			local t = v.time * data.speed + data.phase
			local along = 0.55 + 0.45 * math.sin(t * 2.3)
			local radius = data.radius * (1.2 + math.sin(t * 5.1))
			trail:ShiftXYZ(
				base.x + (tip.x - base.x) * along + math.cos(t * 13) * radius,
				base.y + (tip.y - base.y) * along + math.sin(t * 9.7) * radius,
				base.z + (tip.z - base.z) * along + math.sin(t * 13) * radius
			)
		end,
	}
)
-- circles around p.position, which moves
clips.RegisterScript(
	"fire_orbit",
	{
		Init = function(p, i)
			return {
				phase = i * 2.1,
				speed = math.randomf(26, 40) * (i % 2 == 0 and 1 or -1),
				radius = math.randomf(0.7, 1.7),
			}
		end,
		Push = function(p, v, trail, data)
			local t = v.time * data.speed + data.phase
			local radius = data.radius * p.size * (0.8 + 0.4 * math.sin(t * 0.37))
			local position = p.position
			trail:ShiftXYZ(
				position.x + math.cos(t) * radius,
				position.y + math.sin(t) * radius,
				position.z + math.cos(t * 0.8 + 1) * radius
			)
		end,
	}
)
