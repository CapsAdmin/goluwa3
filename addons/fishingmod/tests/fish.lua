local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local damage = import("lua/damage.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")

local function create_water()
	return Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		water_volume = {Size = Vec3(40, 10, 40)},
	}
end

local function step(seconds)
	for _ = 1, seconds * 60 do
		physics.UpdateFixed(1 / 60)
	end
end

local function average_distance(fish, from)
	local sum = 0

	for _, entity in ipairs(fish) do
		sum = sum + entity.transform:GetPosition():Distance(from)
	end

	return sum / #fish
end

T.TestPhysics("a hungry fish goes for bait in the water and bites it", function()
	create_water()
	local melon = fishing.Create("fishing_melon", Vec3(0, -2, 0), {Size = 1})
	local fish = fishing.Create("fishing_dumb_fish", Vec3(2.5, -2, 0), {Size = 1})
	fish.ai_controller:SetHunger(1)
	local health = melon.health:GetHealth()
	local bitten = false

	for _ = 1, 20 do
		step(0.5)

		if not melon:IsValid() or melon.health:GetHealth() < health then
			bitten = true

			break
		end
	end

	T(bitten)["=="](true)
end)

T.TestPhysics("fish scatter when one of them is killed near them", function()
	create_water()
	local school = {}

	for i = 1, 4 do
		local angle = i * math.pi / 2
		school[i] = fishing.Create(
			"fishing_dumb_fish",
			Vec3(math.cos(angle) * 1.5, -3, math.sin(angle) * 1.5),
			{Size = 1}
		)
	end

	local victim = fishing.Create("fishing_dumb_fish", Vec3(0, -3, 0), {Size = 1})
	step(0.5)
	local center = victim.transform:GetPosition()
	local before = average_distance(school, center)
	local hunter = Entity.New{transform = {Position = Vec3(0, 2, 0)}, health = {}}
	damage.Deal(victim, {Damage = 10, Type = "generic", Attacker = hunter})
	step(0.3)
	local afraid = 0

	for _, entity in ipairs(school) do
		if entity.ai_controller:GetMood() == "afraid" then afraid = afraid + 1 end
	end

	T(afraid)["=="](#school)
	step(2)
	T(average_distance(school, center))[">"](before + 1)
end)
