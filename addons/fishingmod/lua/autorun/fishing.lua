local vfs = import("goluwa/vfs.lua")
local commands = import("goluwa/cli/commands.lua")
local message = import("goluwa/network/message.lua")
local network = import("goluwa/network/network.lua")
local players = import("goluwa/network/players.lua")
local timer = import("goluwa/timer.lua")
local weapons = import("lua/weapons.lua")
local fishing = import("lua/fishing.lua")
local spawning = import("lua/fishing/spawning.lua")
fishing.Mount()

for _, file in ipairs(vfs.Find("lua/fishing/prefabs/%.lua$")) do
	import("lua/fishing/prefabs/" .. file)
end

do -- what the inventory menu shows of fishing
	local player_stats = import("lua/player_stats.lua")
	local upgrades = import("lua/fishing/upgrades.lua")
	player_stats.RegisterDisplay{
		Key = "fishing.money",
		Label = "Money",
		Category = "Fishing",
		Default = 0,
		Format = function(money)
			return "$" .. money
		end,
	}
	player_stats.RegisterDisplay{
		Key = "fishing.experience",
		Label = "Level",
		Category = "Fishing",
		Default = 0,
		Format = function(experience)
			return fishing.GetLevel(experience) .. "  (" .. math.floor(experience) .. " xp)"
		end,
	}
	player_stats.RegisterDisplay{Key = "fishing.catches", Label = "Catches", Category = "Fishing", Default = 0}

	for _, upgrade in ipairs(upgrades.List) do
		local default = fishing.DefaultStats[upgrade.Key]
		player_stats.RegisterDisplay{
			Key = "fishing." .. upgrade.Key,
			Label = upgrade.Label,
			Category = "Fishing",
			Default = default,
			Format = function(value)
				return upgrade.Format(value) .. "  (level " .. math.floor((value - default) / upgrade.Step + 0.5) .. ")"
			end,
		}
	end
end

do
	local rod = import("lua/weapons/fishing_rod.lua")
	weapons.Register("weapon_fishing_rod", rod.Values, rod.Nodes, rod.Source, nil, rod.Components)
end

timer.Repeat(
	"fishing_spawner",
	1,
	0,
	function()
		if network.HasAuthority() then
			spawning.SpawnFish()
			spawning.SpawnSeagull()
		end
	end
)

if AUDIO then
	local event = import("goluwa/event.lua")
	local sounds = import("lua/sounds.lua")

	event.AddListener("FishingLevelUp", "fishing_level_up", function(player)
		if player:IsValid() then
			sounds.Emit(player, "ambient/levels/canals/windchime2.wav", 70, 1)
		end
	end)

	event.AddListener("FishingUpgradeBought", "fishing_upgrade_bought", function(player)
		if player:IsValid() then
			sounds.Emit(player, "ambient/levels/labs/coinslot1.wav", 70, 1.2)
		end
	end)
end

-- gives the rod and a few of every bait, like the original's fishing_test
local function give_test_kit(player)
	if not player.weapon_holder:FindWeapon("weapon_fishing_rod") then
		player.weapon_holder:Give("weapon_fishing_rod")
	end

	for _, class in ipairs(fishing.GetClasses("bait")) do
		fishing.SetItemCount(player, class, math.random(10, 50))
	end
end

if SERVER then
	message.AddListener("fishing_test", function(client)
		give_test_kit(players.Get(client))
	end)
end

commands.Add("fishing_test", function()
	if network.HasAuthority() then
		give_test_kit(players.GetLocal())
	else
		message.Send("fishing_test")
	end
end)

-- fishing_bite [name]: whatever would bite your hook next bites it now, or the named catch (dumb_fish,
-- fishing_dumb_fish) whatever the rules say
local function force_bite(player, name)
	if name and not name:find("^fishing_") then name = "fishing_" .. name end

	local entity, reason = spawning.ForceCatch(player, name)

	if entity then
		logn("fishing_bite: ", entity.prefab.Path)
	else
		logn("fishing_bite: ", reason)
	end
end

if SERVER then
	message.AddListener("fishing_bite", function(client, name)
		force_bite(players.Get(client), name)
	end)
end

commands.Add("fishing_bite=string|nil", function(name)
	if network.HasAuthority() then
		force_bite(players.GetLocal(), name)
	else
		message.Send("fishing_bite", name)
	end
end)
