local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local bolts = import("goluwa/render3d/vfx/bolts.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local system = import("goluwa/system.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
local DOWN = Vec3(0, -1, 0)
local SKY = 9
local LEAD = Vec3(0, SKY, 0)
local STRIKE_REST = 0.25
local last_strike = -math.huge

local function get_random_direction()
	local z = math.randomf(-1, 1)
	local angle = math.random() * math.pi * 2
	local r = math.sqrt(1 - z * z)
	return Vec3(math.cos(angle) * r, z, math.sin(angle) * r)
end

local function get_ground(position)
	local hit = physics.RayCast(position, DOWN, 3)
	return hit and position + DOWN * hit.distance
end

-- sparks that jump along the blade, several in quick succession and then none for a while
clips.RegisterScript(
	"lightning_blade",
	{
		Setup = function(p, state)
			state.wait = math.randomf(0, 0.3)
			state.left = 0
		end,
		Update = function(p, v, state, dt)
			state.wait = state.wait - dt

			if state.wait > 0 then return end

			if state.left <= 0 then
				state.left = math.random(1, 4)
				state.wait = math.randomf(0.15, 0.7) / math.max(p.heat, 0.3)
				return
			end

			state.left = state.left - 1
			state.wait = math.randomf(0.01, 0.07)
			local along = p.tip - p.base
			local reach = math.randomf(0.1, 0.4)
			local from = math.randomf(0.02, 0.98 - reach)
			local side = get_random_direction() * reach * 0.14
			bolts.Strike(
				p.base + along * from + side * 0.15,
				p.base + along * (from + reach) + side * 0.15,
				{
					Anchor = {p.base, p.tip},
					Between = {from, from + reach},
					Bow = side,
					Branches = {0, 2},
					Brightness = {0.35, 0.9},
					Halo = 0.6,
					Rough = 0.15,
					Strokes = {1, 2},
					Width = {0.0012, 0.0024},
				}
			)
		end,
		Remove = function() end,
	}
)
-- a channel along the way something went, which strikes again while it goes on
clips.RegisterScript(
	"lightning_path",
	{
		Setup = function(p, state)
			state.last = p.position:Copy()
		end,
		Update = function(p, v, state)
			local distance = (p.position - state.last):GetLength()

			if distance < 0.12 then return end

			local power = p.power or 1
			bolts.Strike(
				state.last,
				p.position,
				{
					Branches = distance * 3.5,
					Brightness = 0.8 * power,
					Fade = 0.045,
					Halo = 0.8,
					Reach = 0.7,
					Rough = 0.13,
					Strokes = {1, 4},
					Width = 0.0028 * power,
				}
			)
			state.last = p.position:Copy()
		end,
		Remove = function() end,
	}
)
clips.RegisterScript(
	"lightning_ball",
	{
		Setup = function(p, state)
			state.wait = 0
		end,
		Update = function(p, v, state, dt)
			state.wait = state.wait - dt

			if state.wait > 0 then return end

			state.wait = math.randomf(0.02, 0.06)
			local direction = get_random_direction()
			bolts.Strike(
				p.position + direction * 0.02,
				p.position + direction * p.size * math.randomf(0.8, 2.4),
				{
					Anchor = {p.position, p.position},
					Branches = {1, 3},
					Brightness = {0.4, 0.9},
					Strokes = 1,
					Width = {0.0015, 0.0028},
				}
			)
		end,
		Remove = function() end,
	}
)

local function crawl(ground, strength, count)
	for i = 1, count do
		local angle = (i + math.randomf(-0.35, 0.35)) / count * math.pi * 2
		local reach = math.randomf(0.5, 1.3) * strength
		bolts.Strike(
			ground + Vec3(0, 0.03, 0),
			ground + Vec3(math.cos(angle) * reach, 0.03, math.sin(angle) * reach),
			{
				Bow = Vec3(0, reach * 0.12, 0),
				Branches = {2, 4},
				Brightness = {0.4, 0.8},
				Strokes = {1, 3},
				Width = {0.002, 0.0035},
			}
		)
	end
end

-- a cut discharges along the way it went, anything else to all sides, and a heavy one calls down a bolt
clips.RegisterScript(
	"lightning_discharge",
	{
		Event = function(p)
			local position, strength = p.position, p.strength
			local way = p.cut and p.lean or p.burst
			local near = position + p.normal * 0.06

			if p.cut then
				bolts.Strike(
					near - way * 0.45 * strength,
					near + way * 1.05 * strength,
					{Branches = {4, 7}, Strokes = {2, 4}, Width = 0.0045, Brightness = 1.1}
				)
			end

			for _ = 1, p.cut and 4 or 9 do
				local direction = (get_random_direction() + way * (p.cut and 0.7 or 0.25)):GetNormalized()
				bolts.Strike(
					near,
					near + direction * math.randomf(0.3, 0.95) * strength,
					{
						Branches = {1, 4},
						Brightness = {0.5, 1},
						Strokes = {1, 3},
						Width = {0.002, 0.0035},
					}
				)
			end

			local ground = get_ground(position + p.normal * 0.35)

			if ground then
				bolts.Strike(
					near,
					ground,
					{Branches = {2, 4}, Brightness = 0.8, Strokes = {1, 3}, Width = 0.0032}
				)
				crawl(ground, strength * (p.heavy and 1 or 0.45), p.heavy and 7 or 3)
			end

			if not p.heavy then return end

			local top = position + LEAD + Vec3(math.randomf(-1.6, 1.6), 0, math.randomf(-1.6, 1.6))
			bolts.Strike(
				top,
				near,
				{
					Branches = {7, 10},
					Brightness = 1.5,
					Fade = 0.04,
					Reach = 0.4,
					Rough = 0.1,
					Strokes = {3, 5},
					Width = 0.012,
				}
			)
			vfx.Flash(
				position + Vec3(0, 1.6, 0),
				p.color,
				260 * strength,
				0.35,
				{Flicker = 0.8, Range = 24}
			)
		end,
	}
)
-- a blade that hits the ground discharges into it
clips.RegisterScript(
	"lightning_ground",
	{
		Event = function(p)
			crawl(p.position, p.size * 1.6, 11)
		end,
	}
)
clips.RegisterScript(
	"lightning_burst",
	{
		Event = function(p)
			for _ = 1, 9 do
				bolts.Strike(
					p.position,
					p.position + get_random_direction() * math.randomf(0.8, 2.2) * p.size,
					{
						Branches = {2, 5},
						Brightness = {0.6, 1.1},
						Strokes = {1, 3},
						Width = {0.0025, 0.0045},
					}
				)
			end
		end,
	}
)
clips.RegisterScript(
	"lightning_lance",
	{
		Event = function(p)
			bolts.Strike(
				p.position - p.forward * 0.5,
				p.position + (p.forward * 3 + get_random_direction() * 0.25) * p.size,
				{
					Branches = {5, 9},
					Brightness = 1.2,
					Rough = 0.08,
					Strokes = {2, 4},
					Width = 0.006,
				}
			)
		end,
	}
)
-- between two places on a body
clips.RegisterScript(
	"lightning_body",
	{
		Event = function(p)
			local from, to, center = p.position, p.other, p.center
			local gap = (to - from):GetLength()

			if gap < 0.08 or gap > 0.85 then return end

			local out = ((from + to) * 0.5 - center):GetNormalized() * gap * 0.25
			bolts.Strike(
				from,
				to,
				{
					Anchor = {center, center},
					Bow = out,
					Branches = {1, 3},
					Brightness = {0.4, 0.9},
					Strokes = {1, 3},
					Width = {0.0015, 0.003},
				}
			)
		end,
	}
)
-- a blow that hits several at once is one strike
clips.RegisterScript(
	"lightning_voice",
	{
		Event = function(p)
			if not p.heavy then
				return blade_sounds.Play("lightning_hit", p.position, p.volume, math.randomf(0.92, 1.1))
			end

			local now = system.GetElapsedTime()

			if now - last_strike < STRIKE_REST then return end

			last_strike = now
			blade_sounds.Play("lightning_strike", p.position, 1.25, math.randomf(0.94, 1.05))
		end,
	}
)
