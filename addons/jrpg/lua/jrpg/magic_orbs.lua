local Vec3 = import("goluwa/structs/vec3.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local sprites = import("goluwa/render3d/vfx/sprites.lua")
local LIGHT = {ExposureCompensation = 1.1}

local function get_random_direction()
	local z = math.randomf(-1, 1)
	local angle = math.random() * math.pi * 2
	local r = math.sqrt(1 - z * z)
	return Vec3(math.cos(angle) * r, z, math.sin(angle) * r)
end

-- a small sun: rays of different lengths that turn slowly and come and go
do
	local RAYS = 14
	clips.RegisterScript(
		"orb_holy",
		{
			Setup = function(p, state)
				state.batch = sprites.GetBatch(nil, LIGHT)

				for i = 1, RAYS do
					state[i] = {
						way = get_random_direction(),
						reach = math.randomf(1.4, 4.2),
						rate = math.randomf(3, 8),
						phase = math.random() * 6.28,
					}
				end
			end,
			Update = function(p, v, state)
				local position, size, color = p.position, p.size, p.color
				local turn = v.time * 0.9
				local c, s = math.cos(turn), math.sin(turn)

				for i = 1, RAYS do
					local ray = state[i]
					local d = ray.way
					local x, z = d.x * c - d.z * s, d.x * s + d.z * c
					local pulse = 0.55 + 0.45 * math.sin(v.time * ray.rate + ray.phase)
					local reach = ray.reach * size * (0.6 + 0.4 * pulse)
					local bright = 0.5 * pulse * p.fade
					state.batch:AddStreak(
						position.x + x * reach * 0.5,
						position.y + d.y * reach * 0.5,
						position.z + z * reach * 0.5,
						x,
						d.y,
						z,
						reach * 0.5,
						size * 0.04,
						color.r * bright,
						color.g * bright * 0.9,
						color.b * bright * 0.7,
						1
					)
				end
			end,
			Remove = function() end,
		}
	)
end
