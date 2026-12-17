local prefab = import("goluwa/entities/prefab.lua")
local rod = import("lua/weapons/fishing_rod.lua")
-- the rod's look and nothing else, for someone to hold up: the merchant shows your rod in his upgrades
local KEEP = {transform = true, visual = true}
local entities = {
	{guid = "root", components = {transform = {}}},
	{
		guid = "model",
		parent = "root",
		properties = {Name = "model"},
		components = {transform = {}},
	},
}

for _, record in ipairs(rod.Nodes) do
	local components = {}

	for name, values in pairs(record.components) do
		if KEEP[name] then components[name] = values end
	end

	entities[#entities + 1] = {
		guid = record.guid,
		parent = record.parent,
		properties = record.properties,
		components = components,
	}
end

prefab.Register("fishing_rod_display", {info = {Label = "fishing rod"}, entities = entities})
