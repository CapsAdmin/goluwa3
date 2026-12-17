local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")

local function new_player()
	local saved = {}
	fishing.SetStorage{
		Load = function(key)
			return saved[key]
		end,
		Save = function(key, stats)
			saved[key] = table.copy(stats)
		end,
	}
	return Entity.New{Name = "angler", transform = {}}
end

T.Test("levels follow the original's curve and a level up is announced once", function()
	T(fishing.GetLevel(0))["=="](0)
	T(fishing.GetLevel(100))["=="](1)
	T(fishing.GetLevel(263))["=="](1)
	T(fishing.GetLevel(264))["=="](2)
	T(fishing.GetLevelExperience(5))["~"](951.8, 0.1)
	local player = new_player()
	local levels = {}

	event.AddListener("FishingLevelUp", "economy_test", function(_, level)
		levels[#levels + 1] = level
	end)

	fishing.AddExperience(player, 150)
	fishing.AddExperience(player, 50)
	fishing.AddExperience(player, 100)
	event.RemoveListener("FishingLevelUp", "economy_test")
	T(fishing.GetStats(player).experience)["=="](300)
	T(#levels)["=="](2)
	T(levels[1])["=="](1)
	T(levels[2])["=="](2)
	player:Remove()
end)

T.TestPhysics("a catch is its catcher's and rewards them once, and is worth its value by size or its cash in", function()
	local player = new_player()
	local fish = fishing.Create("fishing_dumb_fish", Vec3(0, 5, 0), {Size = 2}).fishing_item
	fishing.RewardCatch(player, fish)
	fishing.RewardCatch(player, fish)
	T(fish:GetCatcher())["=="](player)
	T(fishing.GetStats(player).catches)["=="](1)
	T(fishing.GetStats(player).experience)["=="](300)
	T(fishing.GetValue(fish))["=="](700 * 2 * 1.5)
	local money = fishing.Create("fishing_small_money", Vec3(2, 5, 0), {Size = 1}).fishing_item

	for _ = 1, 20 do
		local value = fishing.GetValue(money)
		T(value >= 1 and value <= 300)["=="](true)
	end

	local bait = fishing.Create("fishing_melon", Vec3(4, 5, 0), {Size = 1}).fishing_item
	T(fishing.GetValue(bait))["=="](0)
	fish.Owner:Remove()
	money.Owner:Remove()
	bait.Owner:Remove()
	player:Remove()
end)

T.TestPhysics("the merchant buys a caught catch set on his pallet and pays its catcher", function()
	local player = new_player()
	local merchant = Entity.New{
		Name = "merchant",
		transform = {Position = Vec3(0, 0, 0)},
		prefab = {Path = "fishing_merchant"},
	}
	local component = merchant.fishing_merchant
	local on_pallet = component:GetPalletPosition() + Vec3(0, 0.3, 0)

	local function create(class, position, caught)
		local item = fishing.Create(class, position, {Size = 1}).fishing_item

		if caught then fishing.RewardCatch(player, item) end

		return item
	end

	local caught = create("fishing_dumb_fish", on_pallet, true)
	local uncaught = create("fishing_dumb_fish", on_pallet + Vec3(0.3, 0, 0), false)
	local beside = create("fishing_dumb_fish", on_pallet + Vec3(3, 0, 0), true)
	local wares = component:GetWares()
	T(#wares)["=="](1)
	T(wares[1])["=="](caught)

	T.WaitUntil(function()
		return not caught.Owner:IsValid()
	end)

	T(fishing.GetStats(player).money)["=="](700 * 1.5)
	T(uncaught.Owner:IsValid())["=="](true)
	T(beside.Owner:IsValid())["=="](true)
	uncaught.Owner:Remove()
	beside.Owner:Remove()
	merchant:Remove()
	player:Remove()
end)
