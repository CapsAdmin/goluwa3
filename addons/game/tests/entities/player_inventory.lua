local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local prefab = import("goluwa/entities/prefab.lua")
local weapons = import("lua/weapons.lua")
local player_inventory = import("lua/player_inventory.lua")
import("lua/components/weapon_holder.lua")
local PROBES = {
	inventory_probe_sword = {Slot = 1},
	inventory_probe_wand = {Slot = 2},
	inventory_probe_shield = {Slot = 3, Offhand = true},
	inventory_probe_lamp = {Slot = 4, Mount = "chest"},
}
local PROBE = [[
local objects = import("goluwa/objects/objects.lua")
return objects.CreateTemplate("inventory_probe"):Register()
]]

local function setup()
	for name, values in pairs(PROBES) do
		weapons.Register(name, values, {}, PROBE)
	end

	local saved = {}
	player_inventory.SetStorage{
		Load = function(id)
			return saved[id] and table.copy(saved[id])
		end,
		Save = function(id, data)
			saved[id] = table.copy(data)
		end,
		Delete = function(id)
			saved[id] = nil
		end,
	}
	local loadout = weapons.Loadout
	weapons.Loadout = {"inventory_probe_sword", "inventory_probe_lamp"}
	local player = Entity.New{transform = {}, weapon_holder = {}}

	local function names()
		local out = {}

		for _, weapon in ipairs(player.weapon_holder:GetWeapons()) do
			out[#out + 1] = weapon:GetName() .. (
					weapon.weapon.Equipped ~= "" and
					"@" .. weapon.weapon.Equipped or
					""
				)
		end

		return table.concat(out, " ")
	end

	local function done()
		player:Remove()
		weapons.Loadout = loadout

		for name in pairs(PROBES) do
			weapons.Definitions[name] = nil
			prefab.definitions[name] = nil
		end
	end

	return player, saved, names, done
end

T.Test("a player with nothing saved starts with the loadout, and keeps what they collect and equip", function()
	local player, saved, names, done = setup()
	player_inventory.Restore(player)
	T(names())["=="]("inventory_probe_sword@right inventory_probe_lamp@chest")
	T(#saved["local"].weapons)["=="](2)
	local holder = player.weapon_holder
	holder:Give("inventory_probe_wand")
	holder:Give("inventory_probe_shield")
	holder:Equip(holder:FindWeapon("inventory_probe_wand"), "right")
	player_inventory.Flush()
	T(#saved["local"].weapons)["=="](4)
	-- dying takes the weapons away but not the inventory
	holder:RemoveWeapons()
	player_inventory.Flush()
	T(#saved["local"].weapons)["=="](4)
	player_inventory.Restore(player)
	T(names())["=="](
		"inventory_probe_sword inventory_probe_wand@right inventory_probe_shield@left inventory_probe_lamp@chest"
	)
	done()
end)

T.Test("resetting the inventory forgets it and gives the loadout again", function()
	local player, saved, names, done = setup()
	player_inventory.Restore(player)
	player.weapon_holder:Give("inventory_probe_wand")
	player_inventory.Flush()
	player_inventory.Reset(player)
	T(names())["=="]("inventory_probe_sword@right inventory_probe_lamp@chest")
	T(#saved["local"].weapons)["=="](2)
	done()
end)

T.Test("a saved weapon that no longer exists is left out", function()
	local player, saved, names, done = setup()
	saved["local"] = {
		weapons = {{name = "inventory_probe_wand", equipped = "right"}, {name = "gone_weapon"}},
	}
	player_inventory.Restore(player)
	T(names())["=="]("inventory_probe_wand@right")
	done()
end)
