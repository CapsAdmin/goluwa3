local event = import("goluwa/event.lua")
local prefab = import("goluwa/entities/prefab.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local npcs = import("lua/npcs.lua")
local calls = import("lua/seagull_calls.lua")
local brain = import("lua/seagull_brain.lua")
import("lua/components/seagull_real.lua")
import("lua/components/seagull_nest.lua")
prefab.Register(
		"seagull_real",
		{
			info = {Category = "npcs", Label = "seagull (real)", Spawnable = false},
			-- an age in years (under 0.12 is a chick that cannot fly yet), or below zero to roll one
			inputs = {
				{
					Name = "Age",
					Type = "number",
					Default = -1,
					Targets = {{Node = "root", Component = "seagull_real", Property = "Age"}},
				},
			},
			entities = {
				{
					guid = "root",
					components = {
						seagull_real = {},
						health = {Health = 30, MaxHealth = 30},
						ai_controller = {
							Kind = "seagull (real)",
							Motor = "wings",
							Faction = "wild",
							FearCap = 1,
							AngerCap = 1,
							HungerCap = 1,
							LoyaltyCap = 0,
						},
					},
				},
			},
		}
	).builtin = true
npcs.Register(
	"seagull (real)",
	{
		Motor = "wings",
		Prefab = "seagull_real",
		Behave = brain.Behave,
		Size = Vec3(0.22, 0.22, 0.22),
		FearCap = 1,
		AngerCap = 1,
		HungerCap = 1,
		HungerGrowth = 1 / 600,
		ScareDistance = 2.5,
		Attack = {Range = 0.5, MinDamage = 3, MaxDamage = 6, Interval = 0.6, Force = 1},
		MinSpeed = 0,
		MaxSpeed = 9,
		Agility = 1,
		WalkAcceleration = 10,
		WalkDamping = 8,
		StopDamping = 30,
		StopSpeed = 0.05,
		FlyAcceleration = 14,
		TurnAcceleration = 10,
		ObstacleAvoidance = true,
		FlyJitter = 0.6,
		FlyDamping = 0.3,
		WaterLift = 15,
		HeightMin = 0,
		HeightMax = 0.5,
		FieldOfView = 300,
		Align = 0,
		Cohesion = 0,
		Separation = 0,
		AttractMin = 1,
		AttractMax = 20,
		OriginFactor = 0,
	}
)

if not CLIENT or not AUDIO then return end

local sounds = import("lua/sounds.lua")
local pending = {}

for kind, info in pairs(calls.Kinds) do
	for variant = 1, info.variants do
		pending[#pending + 1] = {kind, variant}
	end
end

for kind, info in pairs(calls.Effects) do
	for variant = 1, info.variants do
		pending[#pending + 1] = {kind, variant}
	end
end

-- one buffer a frame, so the calls are ready a second or so after load without a hitch
event.AddListener("Update", "seagull_real_synthesize", function()
	local job = list.remove(pending)

	if not job then return event.destroy_tag end

	local kind, variant = job[1], job[2]
	local key = calls.GetKey(kind, variant)
	local data, frames = calls.Synthesize(kind, variant)
	sounds.Register(key, data, frames, calls.SampleRate)
	calls.Ready[key] = true
end)
