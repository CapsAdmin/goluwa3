local weapons = import("lua/weapons.lua")
local keyframes = import("lua/keyframes.lua")
local movesets = import("lua/movesets.lua")
weapons.Roller = import("lua/jrpg/weapon_stats.lua")
weapons.Guide = import("lua/jrpg/weapon_guide.lua")
import("lua/jrpg/stagger.lua")
local spells = import("lua/jrpg/spells.lua")
weapons.AddRootComponent("item_highlight", {})

for _, name in ipairs{"projectile", "strike", "nova", "beam"} do
	spells.Register(name, import("lua/jrpg/spells/" .. name .. ".lua"))
end

keyframes.AddPoses(import("lua/jrpg/movesets/poses.lua"))

for _, name in ipairs{"sword", "greatsword", "rapier", "reaper", "shovel", "staff"} do
	local path = "lua/jrpg/movesets/" .. name .. ".lua"
	movesets.Register(name, import(path), path)
end

for _, name in ipairs{"sword", "greatsword", "rapier", "reaper", "shovel", "staff", "shield", "debug"} do
	local definition = import("lua/weapons/" .. name .. ".lua")
	weapons.Register(
		"weapon_" .. name,
		definition.Values,
		definition.Nodes,
		definition.Source,
		definition.ScriptValues
	)
end

local potion = import("lua/weapons/potion.lua")

for i, kind in ipairs(potion.Kinds) do
	local values = table.shallow_copy(potion.Values)
	values.Slot = potion.Values.Slot + i - 1
	values.DisplayName = kind.DisplayName
	weapons.Register(
		"weapon_potion_" .. kind.Name,
		values,
		potion.CreateNodes(kind.Color),
		potion.Source,
		{Kind = kind.Name}
	)
end
