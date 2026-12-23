local Vec3 = import("goluwa/structs/vec3.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local sprites = import("goluwa/render3d/vfx/sprites.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local system = import("goluwa/system.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
-- what holy adds to a hit: soft rays, a shaft of light from above for the heavy ones, and the choir
local CHORD_REST = 0.3
local SHAFT_LENGTH = 7
-- as strong in the sun as in the dark
local LIGHT = {ExposureCompensation = 1.1}
local last_chord = -math.huge
-- a blow that hits several at once is one chord
clips.RegisterScript(
	"holy_voice",
	{
		Event = function(p)
			if not p.heavy then
				return blade_sounds.Play("holy_hit", p.position, p.volume, 1)
			end

			local now = system.GetElapsedTime()

			if now - last_chord < CHORD_REST then return end

			last_chord = now
			blade_sounds.Play("holy_chord", p.position, p.volume, 1)
		end,
	}
)
clips.RegisterScript(
	"holy_rays",
	{
		Setup = function(p, state)
			state.batch = sprites.GetBatch(nil, LIGHT)
			state.rays = {}

			for i = 1, 9 do
				local direction

				if p.cut then
					local side = i <= 6 and 1 or -0.5
					direction = Vec3(
						p.cut.x * side + math.randomf(-0.4, 0.4),
						p.cut.y * side + math.randomf(-0.3, 0.4),
						p.cut.z * side + math.randomf(-0.4, 0.4)
					)
				else
					direction = Vec3(math.randomf(-1, 1), math.randomf(-1, 1), math.randomf(-1, 1))
				end

				state.rays[i] = {
					direction = direction:GetNormalized(),
					reach = math.randomf(0.5, 1.5) * (0.6 + 0.4 * p.strength),
					width = math.randomf(0.006, 0.022),
					delay = math.randomf(0, 0.15),
				}
			end
		end,
		Update = function(p, v, state)
			local position, color = p.position, p.color

			for _, ray in ipairs(state.rays) do
				local t = (v.f - ray.delay) / (0.75 - ray.delay)

				if t > 0 and t < 1 then
					local reach = ray.reach * (1 - (1 - t) ^ 3)
					local direction = ray.direction
					local bright = 0.45 * (1 - t) ^ 1.6
					state.batch:AddStreak(
						position.x + direction.x * reach * 0.5,
						position.y + direction.y * reach * 0.5,
						position.z + direction.z * reach * 0.5,
						direction.x,
						direction.y,
						direction.z,
						reach * 0.42,
						ray.width * (1 + t),
						color.r * bright,
						color.g * bright,
						color.b * 0.8 * bright,
						1
					)
				end
			end
		end,
	}
)
clips.RegisterScript(
	"holy_shaft",
	{
		Setup = function(p, state)
			state.batch = sprites.GetBatch(vfx.GetTexture("light_shaft"), LIGHT)
			state.shafts = {}
			local lean_x, lean_z = math.randomf(-0.12, 0.12), math.randomf(-0.12, 0.12)

			for i = 1, 5 do
				state.shafts[i] = {
					x = math.randomf(-0.35, 0.35),
					z = math.randomf(-0.35, 0.35),
					lean_x = lean_x + math.randomf(-0.03, 0.03),
					lean_z = lean_z + math.randomf(-0.03, 0.03),
					width = i == 1 and 0.75 or math.randomf(0.1, 0.4),
					bright = i == 1 and 0.16 or math.randomf(0.08, 0.2),
					rate = math.randomf(1.5, 3.5),
					phase = math.randomf(0, 6.28),
				}
			end
		end,
		Update = function(p, v, state)
			local position, color = p.position, p.color
			local f = v.f
			local shown = math.min(f / 0.06, 1) * (1 - f) ^ 1.6

			for _, shaft in ipairs(state.shafts) do
				local bright = shaft.bright * shown * (
						0.75 + 0.25 * math.sin(shaft.phase + f * shaft.rate * 6.28)
					)
				local half = SHAFT_LENGTH / 2
				state.batch:AddStreak(
					position.x + shaft.x + shaft.lean_x * half,
					position.y - 1.2 + half,
					position.z + shaft.z + shaft.lean_z * half,
					shaft.lean_x,
					1,
					shaft.lean_z,
					half,
					shaft.width * (0.7 + 0.3 * math.min(f / 0.1, 1)),
					color.r * bright,
					color.g * bright,
					color.b * 0.85 * bright,
					1
				)
			end
		end,
	}
)
