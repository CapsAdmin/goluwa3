local event = import("goluwa/event.lua")
local message = import("goluwa/network/message.lua")
local network = import("goluwa/network/network.lua")
local players = import("goluwa/network/players.lua")
local commands = import("goluwa/cli/commands.lua")
local vfs = import("goluwa/vfs.lua")
local luadata = import("goluwa/codecs/luadata.lua")
local weapons = import("lua/weapons.lua")
local player_stats = import("lua/player_stats.lua")
-- a player's inventory is kept whole between sessions and deaths: the weapons they have, with their rolls, and where
-- each is equipped. The authority writes it after every change and builds a player's weapons from it on joining and
-- respawning; a player with none saved starts with the loadout, so what someone collects becomes what they start with.
-- Resetting deletes it, back to the loadout. NPCs are never saved
local player_inventory = {}
local saved_players = setmetatable({}, {__mode = "k"})
local dirty = setmetatable({}, {__mode = "k"})
local restoring = setmetatable({}, {__mode = "k"})

local function get_path(id)
	return "data/players/" .. id .. ".inventory.lua"
end

player_inventory.Storage = {
	Load = function(id)
		local str = vfs.Read(get_path(id))
		return str and luadata.Decode(str) or nil
	end,
	Save = function(id, data)
		vfs.Write(get_path(id), luadata.Encode(data, true))
	end,
	Delete = function(id)
		vfs.Delete(get_path(id))
	end,
}

-- tests keep inventories in memory
function player_inventory.SetStorage(storage)
	player_inventory.Storage = storage
end

function player_inventory.Snapshot(player)
	local list = {}

	for _, weapon in ipairs(player.weapon_holder:GetWeapons()) do
		local info = weapon.weapon
		list[#list + 1] = {
			name = weapon:GetName(),
			roll = info.Roll,
			equipped = info.Equipped ~= "" and info.Equipped or nil,
		}
	end

	return {weapons = list}
end

function player_inventory.Save(player)
	dirty[player] = nil
	player_inventory.Storage.Save(player_stats.GetID(player), player_inventory.Snapshot(player))
end

local function equip_order(a, b)
	local function rank(entry)
		return entry.equipped == "right" and 1 or entry.equipped == "left" and 2 or 3
	end

	return rank(a) < rank(b)
end

-- on the authority: the player's weapons from what was saved, or the loadout. From now on their changes are saved
function player_inventory.Restore(player)
	local holder = player.weapon_holder
	local data = player_inventory.Storage.Load(player_stats.GetID(player))
	saved_players[player] = true
	restoring[player] = true
	holder:RemoveWeapons()

	if data then
		local equipped = {}

		for _, entry in ipairs(data.weapons) do
			if weapons.Definitions[entry.name] and not holder:FindWeapon(entry.name) then
				local weapon = holder:Give(entry.name, entry.roll)

				if entry.equipped then
					equipped[#equipped + 1] = {weapon = weapon, equipped = entry.equipped}
				end
			end
		end

		table.sort(equipped, equip_order)

		for _, entry in ipairs(equipped) do
			if entry.weapon.weapon:CanEquip(entry.equipped) then
				holder:Equip(entry.weapon, entry.equipped)
			end
		end
	else
		holder:GiveLoadout()
	end

	restoring[player] = nil
	player_inventory.Save(player)
end

-- on the authority: forgets the player's inventory and gives them the loadout again
function player_inventory.Reset(player)
	player_inventory.Storage.Delete(player_stats.GetID(player))
	player_inventory.Restore(player)
end

-- writes every inventory changed since the last call; runs every frame
function player_inventory.Flush()
	for player in pairs(dirty) do
		if player:IsValid() then player_inventory.Save(player) end

		dirty[player] = nil
	end
end

event.AddListener("WeaponsChanged", "player_inventory", function(owner)
	if saved_players[owner] and not restoring[owner] and network.HasAuthority() then
		dirty[owner] = true
	end
end)

event.AddListener("Update", "player_inventory", player_inventory.Flush)

if SERVER then
	message.AddListener("player_inventory_reset", function(client)
		local player = players.Get(client)

		if player and player:IsValid() then player_inventory.Reset(player) end
	end)
end

commands.Add("reset_inventory", function()
	if network.HasAuthority() then
		player_inventory.Reset(players.GetLocal())
	else
		message.Send("player_inventory_reset")
	end
end)

return player_inventory
