local Vec3 = import("goluwa/structs/vec3.lua")
local foliage = import("lua/foliage/foliage.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Foliage court",
	lines = {"a tree, bushes, reeds and grass under a slatted roof", "sunlight comes through in stripes and through the leaves"},
	size = Vec3(16, 5, 14),
	build = function(seg)
		local w, h, d, t = 16, 5, 14, 0.4
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.grey)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.orange)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)

		for i = 0, 15 do
			seg:Box("slat_" .. i, Vec3(-w / 2 + 0.5 + i * (w - 1) / 15, h, 0), Vec3(0.12, 0.25, d), m.grey)
		end

		for i, placement in ipairs{
			{"trees/birch_a", Vec3(-4, 0.1, -3.5)},
			{"plants/bush_a", Vec3(4, 0.1, -4)},
			{"plants/juniper_a", Vec3(5.5, 0.1, 1)},
			{"plants/berry_bush_a", Vec3(-5.5, 0.1, 2)},
			{"plants/reeds_a", Vec3(0, 0.1, -5)},
		} do
			seg:Entity("plant_" .. i, placement[2]):AddComponent("visual"):SetModelPath("models/foliage/" .. placement[1] .. ".lua")
		end

		local grass = foliage.GetModelPaths("grass")

		for i = 0, 47 do
			seg:Entity("grass_" .. i, Vec3(-6 + (i % 8) * 1.7, 0.1, -1 + math.floor(i / 8) * 1.1)):AddComponent("visual"):SetModelPath(grass[i % #grass + 1])
		end

		seg:Sphere("ball", Vec3(1, 0.8, 0), 0.7, m.white)
	end,
}
