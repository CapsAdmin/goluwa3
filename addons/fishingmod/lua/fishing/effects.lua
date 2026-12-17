local new_event = import("goluwa/network/replicated_event.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local blood = import("lua/blood.lua")
local effects = {}
local SPARK_COLOR = Color(0.55, 0.75, 1, 1)
local clips

local function enabled()
	return RENDER_3D and import("goluwa/render/render.lua").IsInitialized()
end

local function init()
	if clips then return end

	clips = import("goluwa/render3d/animation/clips.lua")
	clips.Define(
		"fishing_sparks",
		{
			Duration = 0.3,
			Bursts = {
				fishing_sparks = {
					Spread = 70,
					Speed = {1, 5},
					Lifetime = {0.1, 0.4},
					Size = {Keys = {{0, 0.012}, {1, 0}}},
					Drag = 1,
					GravityScale = 1,
					Sparkle = 1,
					Lit = false,
					Collision = "none",
					MaxParticles = 128,
					Emissive = 2e5,
					Color = {Keys = {{0, Color(0.8, 0.9, 1, 1)}, {1, Color(0.3, 0.5, 1, 0)}}},
				},
			},
			Events = {
				{0, Burst = "fishing_sparks", Count = 30, Direction = "normal"},
				{
					0,
					function(p)
						import("goluwa/render3d/vfx/vfx.lua").Flash(p.position, SPARK_COLOR, 4000, 0.15, {Range = 4})
					end,
				},
			},
		}
	)
end

-- the shock of an aqua mine
effects.Sparks = new_event(
	"fishing_sparks",
	function(position, normal)
		init()
		clips.Play(
			"fishing_sparks",
			{position = position:Copy(), normal = normal, color = SPARK_COLOR}
		)
	end,
	enabled
)
effects.Blood = new_event(
	"fishing_blood",
	function(position, count)
		for _ = 1, count do
			blood.Burst(
				position,
				Vec3(math.randomf(-1, 1), math.randomf(0, 1), math.randomf(-1, 1)):GetNormalized(),
				6
			)
		end
	end,
	enabled
)
return effects
