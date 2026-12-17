local physics = import("goluwa/physics.lua")
local system = import("goluwa/system.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local FishingSeagull = import("lua/components/fishing_seagull.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local spawning = {}
-- hooks in the water leave samples of the bottom below them, one per sample cell
spawning.SampleCell = fishing.Units(128)
-- every spot cell with a sample in it holds one kind of fish for a while
spawning.SpotCell = fishing.Units(1500)
spawning.SpotLifetime = 1200
-- the deepest water, where sizes are rarest
spawning.MaxDepth = fishing.Units(3200)
spawning.MaxSeagulls = 30
-- seagulls come once this many baits are out
spawning.SeagullBaits = 10
spawning.Samples = {}
spawning.SampledCells = {}
spawning.Spots = {}

local function cell_key(position, size)
	return string.format(
		"%d %d %d",
		math.ceil(position.x / size),
		math.ceil(position.y / size),
		math.ceil(position.z / size)
	)
end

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
	spawning.Samples = {}
	spawning.SampledCells = {}
	spawning.Spots = {}
end

function spawning.AddSample(position)
	local key = cell_key(position, spawning.SampleCell)

	if spawning.SampledCells[key] then return end

	spawning.SampledCells[key] = true
	local hit = physics.RayCast(position, Vec3(0, -1, 0), 50, nil, is_ground)
	spawning.Samples[#spawning.Samples + 1] = hit and hit.position + Vec3(0, 0.3, 0) or position:Copy()
end

function spawning.SampleHooks()
	for _, rod in ipairs(fishing.GetRods()) do
		local hook = rod:GetHook()

		if hook and hook:IsInWater() then spawning.AddSample(hook:GetPosition()) end
	end
end

-- the spot a sample is in, given a fish kind and the water depth there when first seen or after it expired
function spawning.GetSpot(position)
	local key = cell_key(position, spawning.SpotCell)
	local spot = spawning.Spots[key]
	local now = system.GetElapsedTime()

	if not spot or spot.expires < now then
		local classes = fishing.GetClasses("fish")
		spot = {
			class = classes[math.random(#classes)],
			expires = now + spawning.SpotLifetime,
			depth = fishing.GetWaterDepth(position) or 0,
		}
		spawning.Spots[key] = spot
	end

	return spot
end

-- deeper spots grow bigger fish: the size rareness goes from 15 at the surface down to 0 at MaxDepth
function spawning.GetSizeRareness(depth)
	return math.max(1 - depth / spawning.MaxDepth, 0) * 15
end

function spawning.SpawnFish()
	if not fishing.IsSomeoneFishing() or not spawning.Samples[1] then return end

	local position = spawning.Samples[math.random(#spawning.Samples)]
	local spot = spawning.GetSpot(position)
	local info = fishing.GetInfo(spot.class)

	if
		#FishingItem.FindByClass(spot.class) >= info.MaxSpawned or
		math.random() <= info.Rareness
	then
		return
	end

	local entity = fishing.Create(spot.class, position, {Rareness = spawning.GetSizeRareness(spot.depth)})
	entity.fishing_item:DelayRemove(100)
	return entity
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
