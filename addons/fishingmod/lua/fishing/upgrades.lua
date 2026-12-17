local event = import("goluwa/event.lua")
local message = import("goluwa/network/message.lua")
local network = import("goluwa/network/network.lua")
local players = import("goluwa/network/players.lua")
local fishing = import("lua/fishing.lua")
-- the merchant's rod upgrades, as the first fishing mod sold them: one level at a time for a flat price, each level
-- adding Step to a stat. Rod length and reel speed stop at Max, the line and its strength do not
local upgrades = {}
upgrades.List = {
	{
		Key = "rod_length",
		Label = "Rod length",
		Description = "A longer rod casts from further out.",
		Price = 800,
		Max = 30,
		Step = 0.1,
		Format = function(value)
			return string.format("x%.1f", value)
		end,
	},
	{
		Key = "string_length",
		Label = "Line length",
		Description = "More line on the reel, to fish further and deeper.",
		Price = 500,
		Step = fishing.Units(368.54),
		Format = function(value)
			return string.format("%d m", math.floor(value + 0.5))
		end,
	},
	{
		Key = "reel_speed",
		Label = "Reel speed",
		Description = "Reels in faster.",
		Price = 800,
		Max = 100,
		Step = 0.1,
		Format = function(value)
			return string.format("x%.1f", value)
		end,
	},
	{
		Key = "line_strength",
		Label = "Hook force",
		Description = "A stronger line takes a harder pull before it snaps.",
		Price = 600,
		Step = 175,
		Format = function(value)
			return string.format("%d N", math.floor(value + 0.5))
		end,
	},
}
local by_key = {}

for _, upgrade in ipairs(upgrades.List) do
	by_key[upgrade.Key] = upgrade
end

function upgrades.Get(key)
	return by_key[key]
end

function upgrades.GetLevel(stats, key)
	local upgrade = by_key[key]
	return math.floor((stats[key] - fishing.DefaultStats[key]) / upgrade.Step + 0.5)
end

function upgrades.GetValue(key, level)
	return fishing.DefaultStats[key] + level * by_key[key].Step
end

function upgrades.IsMaxed(stats, key)
	local max = by_key[key].Max
	return max ~= nil and upgrades.GetLevel(stats, key) >= max
end

-- on the authority: one more level of the upgrade. false and why when it cannot
function upgrades.Buy(player, key)
	local upgrade = by_key[key]

	if not upgrade then return false, "unknown" end

	local stats = fishing.GetStats(player)

	if upgrades.IsMaxed(stats, key) then return false, "max" end

	if stats.money < upgrade.Price then return false, "money" end

	fishing.AddMoney(player, -upgrade.Price)
	fishing.SetStat(player, key, upgrades.GetValue(key, upgrades.GetLevel(stats, key) + 1))
	fishing.Event("UpgradeBought", player, key, upgrades.GetLevel(fishing.GetStats(player), key))
	return true
end

if SERVER then
	message.AddListener("fishing_upgrade", function(client, key)
		local player = players.Get(client)

		if player and player:IsValid() and type(key) == "string" then
			upgrades.Buy(player, key)
		end
	end)
end

-- from the local player's side: buys on the authority, by message when connected to one
function upgrades.Request(key)
	if network.HasAuthority() then
		upgrades.Buy(players.GetLocal(), key)
	else
		message.Send("fishing_upgrade", key)
	end
end

return upgrades
