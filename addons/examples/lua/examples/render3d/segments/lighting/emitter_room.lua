local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Emitter room",
	lines = {"a sealed room lit only by 160 small coloured emissive tiles", "chrome and rough metal spheres reflect them"},
	size = Vec3(14, 6, 14),
	build = function(seg)
		local w, h, d, t = 14, 6, 14, 0.4
		local inner_x, inner_y, inner_z = w / 2 - t / 2, h - t / 2, d / 2 - t / 2
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("front", Vec3(0, h / 2, d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Sphere("chrome", Vec3(-2, 1.5, 0), 1.5, m.chrome)
		seg:Sphere("rough", Vec3(2.5, 1, 1), 1, gallery.Material(Color(0.9, 0.9, 0.9, 1), 0.4, 1))
		seg:Box("box", Vec3(0, 0.75, -3.5), Vec3(1.5, 1.5, 1.5), m.white)
		local palette = {}

		for i, c in ipairs{
			Color(1, 0.55, 0.2, 1),
			Color(1, 0.9, 0.7, 1),
			Color(0.6, 0.8, 1, 1),
			Color(1, 0.2, 0.2, 1),
			Color(0.2, 1, 0.35, 1),
			Color(0.4, 0.3, 1, 1),
			Color(1, 0.3, 0.9, 1),
		} do
			palette[i] = gallery.Emissive(c, 4 + i * 1.5)
		end

		local groups = {}

		for i = 1, #palette do
			groups[i] = {}
		end

		local seed = 7

		local function random()
			seed = (seed * 16807) % 2147483647
			return seed / 2147483647
		end

		local surfaces = {
			{pos = Vec3(0, 0.1, 0), u = w / 2, v = d / 2, axis = "y", sign = 1},
			{pos = Vec3(0, inner_y, 0), u = w / 2, v = d / 2, axis = "y", sign = -1},
			{pos = Vec3(0, h / 2, -inner_z), u = w / 2, v = h / 2, axis = "z", sign = 1},
			{pos = Vec3(0, h / 2, inner_z), u = w / 2, v = h / 2, axis = "z", sign = -1},
			{pos = Vec3(-inner_x, h / 2, 0), u = d / 2, v = h / 2, axis = "x", sign = 1},
			{pos = Vec3(inner_x, h / 2, 0), u = d / 2, v = h / 2, axis = "x", sign = -1},
		}

		for _ = 1, 160 do
			local s = surfaces[math.floor(random() * #surfaces) + 1]
			local size = 0.04 + random() ^ 3 * 0.5
			local thickness = 0.03
			local a = (random() * 2 - 1) * (s.u - 0.3)
			local b = (random() * 2 - 1) * (s.v - 0.3)
			local depth = s.sign * thickness / 2
			local position, extent

			if s.axis == "y" then
				position = s.pos + Vec3(a, depth, b)
				extent = Vec3(size, thickness, size * (0.5 + random()))
			elseif s.axis == "z" then
				position = s.pos + Vec3(a, b, depth)
				extent = Vec3(size, size * (0.5 + random()), thickness)
			else
				position = s.pos + Vec3(depth, b, a)
				extent = Vec3(thickness, size * (0.5 + random()), size)
			end

			if position.y < 0.2 then position.y = 0.2 end

			local group = groups[math.floor(random() * #palette) + 1]
			group[#group + 1] = {position = position, half = extent / 2}
		end

		for i, group in ipairs(groups) do
			seg:Shape(
				"Polygon",
				{
					Name = "emitters_" .. i,
					Material = palette[i],
					RigidBody = gallery.static_body,
					Polygon = function(poly)
						for _, emitter in ipairs(group) do
							local p, e = emitter.position, emitter.half
							shapes.BuildPlane(poly, p + Vec3(e.x, 0, 0), Vec3(1, 0, 0), e.z, e.y)
							shapes.BuildPlane(poly, p - Vec3(e.x, 0, 0), Vec3(-1, 0, 0), e.z, e.y)
							shapes.BuildPlane(poly, p + Vec3(0, e.y, 0), Vec3(0, 1, 0), e.x, e.z)
							shapes.BuildPlane(poly, p - Vec3(0, e.y, 0), Vec3(0, -1, 0), e.x, e.z)
							shapes.BuildPlane(poly, p + Vec3(0, 0, e.z), Vec3(0, 0, 1), e.x, e.y)
							shapes.BuildPlane(poly, p - Vec3(0, 0, e.z), Vec3(0, 0, -1), e.x, e.y)
						end
					end,
				}
			)
		end
	end,
}
