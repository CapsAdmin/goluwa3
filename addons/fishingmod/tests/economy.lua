local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local vfs = import("goluwa/filesystem/vfs.lua")
local fishing = import("lua/fishing.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")

local function new_player()
	local saved = {}
	import("lua/player_stats.lua").SetStorage{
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

T.TestPhysics("the merchant buys a caught catch set on his red tarp and pays its catcher", function()
	local player = new_player()
	local ground = Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(40, 1, 40)), MotionType = "static"},
	}
	local merchant = Entity.New{
		Name = "merchant",
		transform = {Position = Vec3(0, 0, 0)},
		prefab = {Path = "fishing_merchant"},
	}
	local component = merchant.fishing_merchant
	local on_tarp = component:GetSellPosition() + Vec3(0, 0.3, 0)

	local function create(class, position, caught)
		local item = fishing.Create(class, position, {Size = 1}).fishing_item

		if caught then fishing.RewardCatch(player, item) end

		return item
	end

	local caught = create("fishing_dumb_fish", on_tarp, true)
	local uncaught = create("fishing_dumb_fish", on_tarp + Vec3(0.3, 0, 0), false)
	local beside = create("fishing_dumb_fish", on_tarp + Vec3(3, 0, 0), true)
	local catches = component:GetCatches()
	T(#catches)["=="](1)
	T(catches[1])["=="](caught)
	-- the entities, not their items: a removed entity's components lose their Owner
	local sold, kept, kept_beside = caught.Owner, uncaught.Owner, beside.Owner

	T.WaitUntil(function()
		return not sold:IsValid()
	end)

	T(fishing.GetStats(player).money)["=="](700 * 1.5)
	T(kept:IsValid())["=="](true)
	T(kept_beside:IsValid())["=="](true)
	kept:Remove()
	kept_beside:Remove()
	merchant:Remove()
	ground:Remove()
	player:Remove()
end)

T.Test("bait costs what the catches it brings are worth and needs the level of the easiest", function()
	local shop = import("lua/fishing/shop.lua")
	T(shop.GetCatches("fishing_bugbait")[1])["=="]("fishing_dumb_fish")
	-- the gnome's bottles count bugbait too
	T(shop.GetBasePrice("fishing_bugbait"))["=="]((700 + 500) / 2)
	T(shop.GetLevel("fishing_bugbait"))["=="](10)
	T(shop.GetBasePrice("fishing_melon"))["=="](233)
	T(shop.GetLevel("fishing_melon"))["=="](3)
	T(shop.GetBasePrice("fishing_chinese"))["=="](10)
	T(shop.GetLevel("fishing_chinese"))["=="](0)
	T(shop.GetBaits()[1])["=="]("fishing_chinese")

	for time = 0, 3000, 300 do
		local sale = shop.GetSale("fishing_bugbait", time)
		T(sale >= shop.MinSale and sale <= 1)["=="](true)
		T(shop.GetSale("fishing_bugbait", time + 1))["=="](sale)
	end

	T(shop.GetSale("fishing_bugbait", 0) ~= shop.GetSale("fishing_bugbait", 300))["=="](true)
end)

T.Test("buying bait takes the money and puts one in the inventory once the level allows it", function()
	local shop = import("lua/fishing/shop.lua")
	local player = new_player()
	local price = shop.GetPrice("fishing_bugbait", 0)
	fishing.AddMoney(player, price)
	T(select(2, shop.Buy(player, "fishing_bugbait", 0)))["=="]("level")
	fishing.AddExperience(player, fishing.GetLevelExperience(10) + 1)
	T(shop.Buy(player, "fishing_bugbait", 0))["=="](true)
	T(fishing.GetStats(player).money)["=="](0)
	T(fishing.GetInventory(player).fishing_bugbait)["=="](1)
	T(select(2, shop.Buy(player, "fishing_bugbait", 0)))["=="]("money")
	player:Remove()
end)

T.TestPhysics("the merchant lays out a ware for every bait that sells it when used", function()
	local shop = import("lua/fishing/shop.lua")

	for _, class in ipairs(shop.GetBaits()) do
		if not vfs.IsFile(fishing.GetInfo(class).Models[1]) then
			return T.Unavailable("the models of the baits are not mounted")
		end
	end

	local player = new_player()
	local merchant = Entity.New{Name = "merchant", transform = {}, prefab = {Path = "fishing_merchant"}}
	local ware

	for _, child in ipairs(merchant:GetChildrenList()) do
		if child.fishing_ware and child.fishing_ware.Class == "fishing_chinese" then
			ware = child
		end
	end

	T(ware ~= nil)["=="](true)
	T(#merchant.fishing_merchant.wares >= 18)["=="](true)
	fishing.AddMoney(player, 100)
	T(ware:CallLocalEvent("OnUse", player))["=="](true)
	T(fishing.GetInventory(player).fishing_chinese)["=="](1)
	T(fishing.GetStats(player).money)["=="](100 - shop.GetPrice("fishing_chinese"))
	T(ware.fishing_ware:GetPrompt():find("chinese") ~= nil)["=="](true)
	merchant:Remove()
	player:Remove()
end)

T.Test("rod upgrades sell a level at a time at the first fishing mod's prices, up to their cap", function()
	local upgrades = import("lua/fishing/upgrades.lua")
	local player = new_player()
	fishing.AddMoney(player, 2000)
	T(upgrades.GetLevel(fishing.GetStats(player), "reel_speed"))["=="](0)
	T(upgrades.Buy(player, "reel_speed"))["=="](true)
	T(upgrades.Buy(player, "reel_speed"))["=="](true)
	local ok, why = upgrades.Buy(player, "reel_speed")
	T(ok)["=="](false)
	T(why)["=="]("money")
	local stats = fishing.GetStats(player)
	T(stats.money)["=="](400)
	T(upgrades.GetLevel(stats, "reel_speed"))["=="](2)
	T(stats.reel_speed)["~"](1.2)
	fishing.SetStat(player, "rod_length", upgrades.GetValue("rod_length", 30))
	fishing.AddMoney(player, 10000)
	ok, why = upgrades.Buy(player, "rod_length")
	T(ok)["=="](false)
	T(why)["=="]("max")
	T(upgrades.Buy(player, "line_strength"))["=="](true)
	T(fishing.GetStats(player).line_strength)["=="](425)
	T(upgrades.Buy(player, "nonsense"))["=="](false)
end)
