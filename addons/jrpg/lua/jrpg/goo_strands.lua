local Vec3 = import("goluwa/structs/vec3.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
-- strings of slime that are thrown out and fall, each a gpu trail behind a point that flies
local GRAVITY = 9.81
local DRAG = 0.8

local function get_random_direction()
	local z = math.randomf(-1, 1)
	local angle = math.random() * math.pi * 2
	local r = math.sqrt(1 - z * z)
	return Vec3(math.cos(angle) * r, z, math.sin(angle) * r)
end

-- out of p.position along p.way, p.wide apart, with the speed p.reach
clips.RegisterScript(
	"goo_strand",
	{
		Init = function(p)
			local direction = (p.way + get_random_direction() * p.wide):GetNormalized()
			return {
				position = p.position + get_random_direction() * 0.04,
				velocity = direction * p.reach * math.randomf(0.5, 1.3),
			}
		end,
		Push = function(p, v, trail, data, dt)
			local velocity, position = data.velocity, data.position
			local slow = math.exp(-DRAG * dt)
			velocity.x = velocity.x * slow
			velocity.y = velocity.y * slow - GRAVITY * dt
			velocity.z = velocity.z * slow
			position.x = position.x + velocity.x * dt
			position.y = position.y + velocity.y * dt
			position.z = position.z + velocity.z * dt
			trail:ShiftXYZ(position.x, position.y, position.z)
		end,
	}
)
clips.RegisterScript(
	"goo_burst_strands",
	{
		Event = function(p)
			clips.Play(
				"jrpg_poison_strands",
				{
					position = p.position,
					way = p.burst,
					wide = 0.9,
					reach = 2.5 + 1.5 * p.strength,
				}
			)
		end,
	}
)
clips.RegisterScript(
	"goo_cut_strands",
	{
		Event = function(p)
			clips.Play(
				"jrpg_poison_strands",
				{position = p.position, way = p.lean, wide = 0.45, reach = 3 + 2 * p.strength}
			)
		end,
	}
)
