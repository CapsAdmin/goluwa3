local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local pac_outfit = import("lua/source_loader/pac_outfit.lua")
local X = Vec3(1, 0, 0)
local Z = Vec3(0, 0, 1)
-- the rod is the pac3 outfit from the original, from the gravity gun model down; it was posed on the hand bone,
-- here the whole rod is placed in the weapon's hand frame (forward is -z) and tilted up
local records = pac_outfit.ToRecords(fishing.LoadOutfit("rod"), {Parent = "model", Root = "w physics", Prefix = "rod_"})
records[1].components.transform = {
	Position = Vec3(0, -0.02, 0.12),
	Rotation = QuatFromAxis(math.rad(35), X),
}

-- the outfit's screen was a plate textured with a render target; the plate is a pivot here and the rod puts its ui surface on it
for _, record in ipairs(records) do
	if record.guid == "rod_screen_model" then
		record.guid = "screen"
		record.properties.Name = "screen"
		-- the plate's face points along its z, the surface's along its own z, upright for the one holding it
		record.components = {
			transform = {Rotation = QuatFromAxis(-math.pi / 2, X) * QuatFromAxis(math.pi, Z)},
		}
	end
end

return {
	Values = {
		DisplayName = "Fishing Rod",
		Category = "tools",
		Slot = 3,
		WorldSize = Vec3(0.12, 0.25, 2.6),
		WorldCenter = Vec3(0, 0.5, -1.1),
		WorldMass = 2,
		ScrollInput = true,
	},
	Nodes = records,
	Components = {fishing_rod = {}},
}
