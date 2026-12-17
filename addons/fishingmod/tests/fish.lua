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

T.TestPhysics("angry babies hunt something splashing in the water together", function()
	create_water()
	local babies = {}

	for i = 1, 4 do
		babies[i] = fishing.Create("fishing_angry_baby", Vec3(i * 0.6, -2, 0), {Size = 1})
		babies[i].ai_controller:SetHunger(0)
	end

	local splasher = fishing.Create("fishing_gibs", Vec3(-6, -0.2, 0))
	local before = average_distance(babies, splasher.transform:GetPosition())

	for tick = 1, 180 do
		splasher.rigid_body:SetVelocity(Vec3(math.floor(tick / 15) % 2 == 0 and 2 or -2, 0, 0))
		physics.UpdateFixed(1 / 60)
	end

	local hunting = 0

	for _, baby in ipairs(babies) do
		local ai = baby.ai_controller

		if ai:GetMood() == "angry" and ai:GetGrudge() == splasher then
			hunting = hunting + 1
		end
	end

	T(hunting)["=="](#babies)
	T(average_distance(babies, splasher.transform:GetPosition()))["<"](before - 1)
end)

T.TestPhysics("an aqua mine goes for angry babies and they flee it", function()
	create_water()
	local baby = fishing.Create("fishing_angry_baby", Vec3(0, -3, 0), {Size = 1})
	baby.ai_controller:SetHunger(0)
	local mine = fishing.Create("fishing_aqua_mine", Vec3(1.8, -3, 0), {Size = 1})
	mine.ai_controller:SetHunger(1)
	step(0.3)
	T(mine.ai_controller:GetCraving())["=="](baby)
	T(baby.ai_controller:GetMood())["=="]("afraid")
	local velocity = baby.rigid_body:GetVelocity()
	T(velocity.x)["<"](0)
end)

T.Test("only the fish kind many catches share is not spawnable as an npc", function()
	local npcs = import("lua/npcs.lua")
	T(npcs.IsSpawnable("fish"))["=="](false)
	T(not not table.has_value(npcs.GetNames(), "fish"))["=="](false)
	T(not not table.has_value(npcs.GetNames(), "angry_baby"))["=="](true)
	T(not not table.has_value(npcs.GetNames(), "aqua_mine"))["=="](true)
end)

T.TestPhysics("an angry baby spawned as an npc is one, with the caps it was spawned with, and swims", function()
	local npcs = import("lua/npcs.lua")
	create_water()
	local baby = npcs.Spawn("angry_baby", Vec3(0, -2, 0), 0, {FearCap = 0.25, AngerCap = 0.5})
	local ai = baby.ai_controller
	T(ai:GetKind())["=="]("angry_baby")
	T(ai:GetFearCap())["=="](0.25)
	T(ai:GetAngerCap())["=="](0.5)
	local start = baby.transform:GetPosition():Copy()
	step(3)
	T(baby.transform:GetPosition():Distance(start))[">"](0.3)
end)

T.TestPhysics("idle rowing zombies row about the surface together", function()
	Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		water_volume = {Size = Vec3(150, 10, 150)},
	}
	local boats = {}

	for i = 1, 3 do
		boats[i] = fishing.Create("fishing_rowing_zombie", Vec3(i * 6 - 12, 0.5, 0), {Size = 1})
	end

	local rowed = {}
	local last = {}

	for i, boat in ipairs(boats) do
		rowed[i] = 0
		last[i] = boat.transform:GetPosition():Copy()
	end

	for _ = 1, 15 do
		step(1)

		for i, boat in ipairs(boats) do
			local position = boat.transform:GetPosition():Copy()
			rowed[i] = rowed[i] + Vec3(position.x - last[i].x, 0, position.z - last[i].z):GetLength()
			last[i] = position
		end
	end

	for i, boat in ipairs(boats) do
		local position = boat.transform:GetPosition()
		T(boat.ai_controller:GetMood())["=="]("calm")
		T(rowed[i])[">"](4)
		T(math.abs(position.y))["<"](1)

		for j = i + 1, #boats do
			T(position:Distance(boats[j].transform:GetPosition()))["<"](25)
		end
	end
end)

T.TestPhysics("tribal figurines far apart swim together", function()
	Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		water_volume = {Size = Vec3(80, 10, 80)},
	}
	local figurines = {}

	for i = 1, 4 do
		local angle = i * math.pi / 2
		figurines[i] = fishing.Create(
			"fishing_tribal_figurines",
			Vec3(math.cos(angle) * 12, -1, math.sin(angle) * 12),
			{Size = 1}
		)
		figurines[i].ai_controller:SetHunger(0)
	end

	local function spread()
		local center = Vec3()

		for _, figurine in ipairs(figurines) do
			center = center + figurine.transform:GetPosition()
		end

		return average_distance(figurines, center / #figurines)
	end

	local before = spread()
	step(20)
	T(spread())["<"](before * 0.75)
end)

T.TestPhysics("a fish that eats the last of a bait goes on to bite the next one", function()
	create_water()
	local fish = fishing.Create("fishing_dumb_fish", Vec3(1.5, -2, 0), {Size = 1})
	fish.ai_controller:SetHunger(1)
	local first = fishing.Create("fishing_melon", Vec3(0, -2, 0), {Size = 1})
	first.health:SetHealth(1)

	for _ = 1, 20 do
		step(0.5)

		if not first:IsValid() then break end
	end

	T(first:IsValid())["=="](false)
	fish.ai_controller:SetHunger(1)
	local second = fishing.Create("fishing_melon", fish.transform:GetPosition() + Vec3(1.5, 0, 0), {Size = 1})
	local bitten = false

	for _ = 1, 20 do
		step(0.5)

		if not second:IsValid() or second.health:GetHealth() < 100 then
			bitten = true

			break
		end
	end

	T(bitten)["=="](true)
end)
