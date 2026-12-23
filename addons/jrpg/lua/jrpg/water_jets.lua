local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local system = import("goluwa/system.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
-- what a splash of water adds to its particles: jets, a column out of the ground below heavy hits and spells, and the sound
local UP = Vec3(0, 1, 0)
local DOWN = Vec3(0, -1, 0)
local REST = 0.25
local last_burst = -math.huge

local function rise(p)
	local hit = physics.RayCast(p.position, DOWN, 3)

	if not hit then return end

	clips.Play(
		"jrpg_water_geyser",
		{
			position = p.position + DOWN * hit.distance,
			size = p.heavy and 1.7 or 0.9,
			spread = 24,
			up = UP,
		}
	)
end

clips.RegisterScript(
	"water_burst",
	{
		Event = function(p)
			clips.Play(
				"jrpg_water_jets",
				{
					position = p.position,
					way = p.lean or p.burst,
					wide = p.cut and 0.4 or 0.9,
					reach = 3 + 1.8 * p.strength,
				}
			)

			if p.cut and not p.heavy then
				return blade_sounds.Play("water_hit", p.position, p.volume, math.randomf(0.94, 1.06))
			end

			rise(p)
			local now = system.GetElapsedTime()

			if now - last_burst < REST then return end

			last_burst = now
			blade_sounds.Play("water_burst", p.position, p.volume * 1.1, math.randomf(0.95, 1.05))
		end,
	}
)
