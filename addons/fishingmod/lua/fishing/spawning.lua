local physics = import("goluwa/physics.lua")
local system = import("goluwa/system.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local FishingSeagull = import("lua/components/fishing_seagull.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local spawning = {}
-- the deepest water, where sizes are rarest
spawning.MaxDepth = fishing.Units(3200)
spawning.MaxSeagulls = 30
-- seagulls come once this many baits are out
spawning.SeagullBaits = 10
-- how far from the bait a fish that swims to it shows up, and how long it may take before another can come
spawning.MinDistance = 1
spawning.MaxDistance = 2.5
spawning.ApproachTime = 30
spawning.Approaching = table.weak("k")

local function is_ground(entity)
	return not (
		entity and
		(
			entity.fishing_item or
			entity.fishing_hook or
			entity.fishing_seagull
		)
	)
end

function spawning.Reset()
	spawning.Approaching = table.weak("k")
end

-- how deep the water is where the hook hangs: from the surface down to the ground below it, as the first fishing mod
-- measured it from the bobber
function spawning.GetDepth(hook)
	local position = hook:GetPosition()
	local hit = physics.RayCast(position, Vec3(0, -1, 0), spawning.MaxDepth, nil, is_ground)
	local below = hit and (position - hit.position):GetLength() or spawning.MaxDepth
	return (hook:GetWaterDepth() or 0) + below
end

-- the first fishing mod's rules: the bait model on the hook (any bait or none when the catch names none, though a fish
-- that swims needs bait to swim to), the depth of the water and the angler's level
function spawning.CanCatch(class, bait_model, depth, level)
	local info = fishing.GetInfo(class)
	local catch = info.Catch

	if not catch or info.Swims and not bait_model then return false end

	if catch.Bait then
		local found = false

		for _, path in ipairs(catch.Bait) do
			if bait_model and path:lower() == bait_model:lower() then found = true end
		end

		if not found then return false end
	end

	return depth >= catch.MinDepth and depth <= catch.MaxDepth and level >= catch.Level
end

-- the first fishing mod rolled every catch once a second, a moving bobber helping: random(rareness - speed / 4) < 75
function spawning.GetCatchChance(class, hook)
	local rareness = fishing.GetInfo(class).Catch.Rareness
	local speed = hook:GetVelocity():GetLength() / fishing.Units(1)
	local sides = math.max(rareness - math.min(math.ceil(speed / 4), rareness / 2) - 1, 1)
	return math.min(74 / sides, 1)
end

-- deeper water grows bigger fish: the size rareness goes from 15 at the surface down to 0 at MaxDepth
function spawning.GetSizeRareness(depth)
	return math.max(1 - depth / spawning.MaxDepth, 0) * 15
end

-- somewhere in the water around the hook, short of any ground in between
function spawning.FindApproachPosition(hook)
	local from = hook:GetPosition()
	local direction = Vec3(math.randomf(-1, 1), math.randomf(-0.5, 0.2), math.randomf(-1, 1)):GetNormalized()
	local distance = math.randomf(spawning.MinDistance, spawning.MaxDistance)
	local hit = physics.RayCast(from, direction, distance, nil, is_ground)

	if hit then distance = math.max((hit.position - from):GetLength() - 0.3, 0) end

	local position = from + direction * distance

	if not fishing.GetWaterDepth(position) then return from:Copy() end

	return position
end

function spawning.IsApproaching(hook)
	local approach = spawning.Approaching[hook]
	return approach ~= nil and
		approach.fish:IsValid() and
		approach.fish.Hook == "" and
		system.GetElapsedTime() < approach.until_time
end

-- rolls the catches the hook can take, in random order, and brings the first that comes up: a fish that swims shows up
-- near the bait and goes for it, anything else is on the hook at once
function spawning.SpawnCatch(rod, hook)
	local level = fishing.GetLevel(fishing.GetStats(rod:GetPlayer()).experience)
	local bait = hook:GetAttached("bait")
	local bait_model = bait and bait.ShapeModel
	local depth = spawning.GetDepth(hook)

	for _, class in table.random_pairs(fishing.GetClasses("fish")) do
		local info = fishing.GetInfo(class)

		if
			spawning.CanCatch(class, bait_model, depth, level) and
			#FishingItem.FindByClass(class) < info.MaxSpawned and
			math.random() < spawning.GetCatchChance(class, hook)
		then
			local options = {Rareness = spawning.GetSizeRareness(depth)}

			if not info.Swims then
				local entity = fishing.Create(class, hook:GetPosition():Copy(), options)
				rod:Attach(entity.fishing_item)
				return entity
			end

			local entity = fishing.Create(class, spawning.FindApproachPosition(hook), options)
			local fish = entity.fishing_fish
			fish.move = "Bite"
			fish.bait = bait
			entity.fishing_item:DelayRemove(100)
			spawning.Approaching[hook] = {
				fish = entity.fishing_item,
				until_time = system.GetElapsedTime() + spawning.ApproachTime,
			}
			return entity
		end
	end
end

-- once a second: every hook in the water with nothing on it yet and nothing on its way may get a catch
function spawning.SpawnFish()
	for _, rod in ipairs(fishing.GetRods()) do
		local hook = rod:GetHook()

		if
			hook and
			hook:IsInWater() and
			not hook:GetAttached("fish")
			and
			not spawning.IsApproaching(hook)
		then
			spawning.SpawnCatch(rod, hook)
		end
	end
end

function spawning.SpawnSeagull()
	if
		not fishing.IsSomeoneFishing() or
		#FishingItem.FindInRadius(Vec3(), math.huge, "bait") <= spawning.SeagullBaits
	then
		return
	end

	local seagulls = FishingSeagull.Instances or {}

	if #seagulls >= spawning.MaxSeagulls then return end

	local position

	if seagulls[1] then
		position = seagulls[math.random(#seagulls)]:GetPosition()
	else
		local players = fishing.GetPlayers()
		position = bullets.GetEye(players[math.random(#players)]) + Vec3(0, fishing.Units(50), 0)
	end

	return Entity.New{
		Name = "fishing_seagull",
		transform = {Position = position},
		prefab = {Inputs = {Size = math.randomf(0.75, 4)}, Path = "fishing_seagull"},
		network = SERVER and {} or nil,
	}
end

return spawning
