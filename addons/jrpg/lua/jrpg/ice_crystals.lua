local Vec3 = import("goluwa/structs/vec3.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local emitter_data = import("goluwa/render3d/vfx/emitter_data.lua")
local DOWN = Vec3(0, -1, 0)
local STEPS = 7
local CUT_LENGTH = 0.8
-- metres between the places it breaks at
local BREAK_SPACING = 0.22
-- crystals along the way a blade went through something: short ones stand up where it went in, long ones lean out where
-- it left. An emitter takes one burst a frame, so they come up one after the other in that direction
clips.RegisterScript(
	"ice_cut_crystals",
	{
		Event = function(p)
			for i = 1, STEPS do
				local f = (i - 1) / (STEPS - 1)
				local position = p.position + p.cut * ((f - 0.4) * CUT_LENGTH * p.strength)
				local lean = (p.normal * (0.45 - f * 0.35) + p.cut * (0.4 + f)):GetNormalized()
				emitter_data.Burst("ice_cut_spines", position, lean, math.random(1, 2))

				if f >= 0.5 then
					emitter_data.Burst("ice_cut_spikes", position, lean, math.random(1, 2))
				end
			end
		end,
	}
)
-- the ice behind the tip breaks from its oldest end on. Each stretch is a clip of its own, for they outlast the swing
clips.RegisterScript(
	"ice_tail_breaks",
	{
		Setup = function(p, state)
			state.last = p.tip:Copy()
		end,
		Update = function(p, v, state)
			if (p.tip - state.last):GetLength() < BREAK_SPACING then return end

			clips.Play("jrpg_ice_tail_break", {position = (p.tip + state.last) / 2, down = DOWN})
			state.last = p.tip:Copy()
		end,
		Remove = function() end,
	}
)
