local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local player_stats = import("lua/player_stats.lua")

local function use_memory_storage()
	local saved = {}
	player_stats.SetStorage{
		Load = function(id)
			return saved[id] and table.copy(saved[id])
		end,
		Save = function(id, values)
			saved[id] = table.copy(values)
		end,
	}
	return saved
end

T.Test("player stats keep any value per player, save it and announce the change", function()
	local saved = use_memory_storage()
	local player = Entity.New{transform = {}}
	local changes = {}

	event.AddListener("PlayerStatChanged", "player_stats_test", function(who, key, value)
		changes[#changes + 1] = {who, key, value}
	end)

	T(player_stats.Get(player, "test.money", 5))["=="](5)
	player_stats.Set(player, "test.money", 10)
	player_stats.Add(player, "test.money", 3)
	player_stats.Set(player, "test.bag", {apple = 2})
	event.RemoveListener("PlayerStatChanged", "player_stats_test")
	T(player_stats.Get(player, "test.money"))["=="](13)
	T(player_stats.Get(player, "test.bag").apple)["=="](2)
	T(saved["local"]["test.money"])["=="](13)
	T(#changes)["=="](3)
	T(changes[2][1])["=="](player)
	T(changes[2][2])["=="]("test.money")
	T(changes[2][3])["=="](13)
	player_stats.SetStorage(player_stats.Storage)
	T(player_stats.Get(player, "test.money"))["=="](13)
	player:Remove()
end)

T.Test("registered stats are shown grouped, formatted and with their defaults", function()
	use_memory_storage()
	local player = Entity.New{transform = {}}
	player_stats.RegisterDisplay{
		Key = "display_test.gold",
		Label = "Gold",
		Category = "Test",
		Default = 0,
		Format = function(v)
			return v .. "g"
		end,
	}
	player_stats.RegisterDisplay{Key = "display_test.wins", Label = "Wins", Category = "Test", Default = 0}
	player_stats.Set(player, "display_test.gold", 12)
	local group

	for _, g in ipairs(player_stats.GetDisplayed(player)) do
		if g[1] == "Test" then group = g end
	end

	T(group[2][1][1])["=="]("Gold")
	T(group[2][1][2])["=="]("12g")
	T(group[2][2][2])["=="]("0")
	player:Remove()
end)
