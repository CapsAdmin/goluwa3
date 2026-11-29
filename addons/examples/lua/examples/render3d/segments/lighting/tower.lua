local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Light well tower",
	lines = {"two closed floors under a small roof opening", "sunlight reaches the ground floor only by bouncing through a hole in the slab"},
	size = Vec3(8, 8, 8),
	build = function(seg)
		local w, d, t, hole, well = 8, 8, 0.5, 2.5, 1.5
		local floor1_h, floor2_h = 4, 4
		local h2 = floor1_h + floor2_h
		seg:Box("floor1", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.grey)
		seg:Box("wall1_back", Vec3(0, floor1_h / 2, -d / 2), Vec3(w, floor1_h, t), m.grey)
		seg:Box("wall1_front", Vec3(0, floor1_h / 2, d / 2), Vec3(w, floor1_h, t), m.grey)
		seg:Box("wall1_left", Vec3(-w / 2, floor1_h / 2, 0), Vec3(t, floor1_h, d), m.grey)
		seg:Box("wall1_right", Vec3(w / 2, floor1_h / 2, 0), Vec3(t, floor1_h, d), m.grey)
		local slab = (d - hole) / 2
		local slab_offset = d / 2 - slab / 2
		seg:Box("slab_back", Vec3(0, floor1_h, -slab_offset), Vec3(w, t, slab), m.grey)
		seg:Box("slab_front", Vec3(0, floor1_h, slab_offset), Vec3(w, t, slab), m.grey)
		seg:Box("slab_left", Vec3(-slab_offset, floor1_h, 0), Vec3(slab, t, hole), m.grey)
		seg:Box("slab_right", Vec3(slab_offset, floor1_h, 0), Vec3(slab, t, hole), m.grey)
		seg:Box("wall2_back", Vec3(0, floor1_h + floor2_h / 2, -d / 2), Vec3(w, floor2_h, t), m.grey)
		seg:Box("wall2_front", Vec3(0, floor1_h + floor2_h / 2, d / 2), Vec3(w, floor2_h, t), m.grey)
		seg:Box("wall2_left", Vec3(-w / 2, floor1_h + floor2_h / 2, 0), Vec3(t, floor2_h, d), m.grey)
		seg:Box("wall2_right", Vec3(w / 2, floor1_h + floor2_h / 2, 0), Vec3(t, floor2_h, d), m.grey)
		local roof = (d - well) / 2
		local roof_offset = d / 2 - roof / 2
		seg:Box("roof_back", Vec3(0, h2, -roof_offset), Vec3(w, t, roof), m.grey)
		seg:Box("roof_front", Vec3(0, h2, roof_offset), Vec3(w, t, roof), m.grey)
		seg:Box("roof_left", Vec3(-roof_offset, h2, 0), Vec3(roof, t, well), m.grey)
		seg:Box("roof_right", Vec3(roof_offset, h2, 0), Vec3(roof, t, well), m.grey)
		seg:Sphere("sphere1", Vec3(0, 1.2, 0), 1, m.white)
		seg:Sphere("sphere2", Vec3(0, floor1_h + 1.2, 0), 1, m.white)
	end,
}
