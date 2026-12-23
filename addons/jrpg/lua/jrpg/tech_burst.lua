local Vec3 = import("goluwa/structs/vec3.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local ribbons = import("goluwa/render3d/vfx/blade_ribbons.lua")
local system = import("goluwa/system.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
-- tech breaks the picture itself: a torn slice of it along the cut, and heavy hits and spells crash it
local UP = Vec3(0, 1, 0)
local REST = 0.25
local last_crash = -math.huge
local CUT = {
	Color = {1, 1, 1, 1},
	CoreColor = {1, 1, 1, 1},
	Corrupt = 0.7,
	CorruptPixels = 0.02,
	CorruptSplit = 0.04,
	Crescent = 1,
	EndColor = {1, 1, 1, 1},
	ExposureCompensation = 1.1,
	From = 118,
	Life = 0.4,
	Samples = 32,
	Strength = 0.7,
	Taper = 0,
	Tech = 1,
	Time = 0.04,
	To = 62,
}
clips.RegisterScript(
	"tech_burst",
	{
		Event = function(p)
			if p.cut then
				local out = (p.normal - p.cut * p.normal:GetDot(p.cut)):GetNormalized()
				local radius = 1.5 + 0.4 * p.strength
				local config = table.shallow_copy(CUT)
				config.Outer = radius
				config.Inner = radius - 0.55
				ribbons.Arc(config, p.position - out * (radius - 0.12), p.cut, out)

				if not p.heavy then
					return blade_sounds.Play("tech_hit", p.position, p.volume)
				end
			end

			local now = system.GetElapsedTime()

			if now - last_crash < REST then return end

			last_crash = now
			clips.Play(
				"jrpg_tech_crash",
				{
					position = p.position,
					echo = p.heavy and 0.8 or 0.55,
					power = p.heavy and 1.2 or 0.8,
					up = UP,
				}
			)
			blade_sounds.Play("tech_crash", p.position, p.volume * 1.1)
		end,
	}
)
