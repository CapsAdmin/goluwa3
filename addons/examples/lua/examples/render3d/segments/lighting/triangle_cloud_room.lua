local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Triangle clouds",
	lines = {
		"clouds of loose see-through triangles at random angles",
		"one under a hole in the roof, one in the open in front of the door",
	},
	size = Vec3(12, 6, 18),
	center = Vec3(0, 0, 3),
	build = function(seg)
		local w, h, d, t, hole = 12, 6, 12, 0.4, 3
		local door_w, door_h = 1.6, 2.4
		local side = (w - door_w) / 2
		local rim = (w - hole) / 2
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("roof_left", Vec3(-(hole + rim) / 2, h, 0), Vec3(rim, t, d), m.white)
		seg:Box("roof_right", Vec3((hole + rim) / 2, h, 0), Vec3(rim, t, d), m.white)
		seg:Box("roof_back", Vec3(0, h, -(hole + rim) / 2), Vec3(hole, t, rim), m.white)
		seg:Box("roof_front", Vec3(0, h, (hole + rim) / 2), Vec3(hole, t, rim), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.red)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.green)
		seg:Box("front_left", Vec3(-w / 2 + side / 2, h / 2, d / 2), Vec3(side, h, t), m.white)
		seg:Box("front_right", Vec3(w / 2 - side / 2, h / 2, d / 2), Vec3(side, h, t), m.white)
		seg:Box(
			"front_top",
			Vec3(0, (h + door_h) / 2, d / 2),
			Vec3(door_w, h - door_h, t),
			m.white
		)
		local cloud_material = Material.FromConfig{
			Color = Color(0.85, 0.55, 0.3, 1),
			Roughness = 0.7,
			DoubleSided = true,
			DiffuseTransmission = 0.5,
			TransmissionColor = Color(1, 0.8, 0.5, 1),
			TransmissionScattering = 0.6,
		}

		for _, cloud in ipairs{
			{"inside", Vec3(0, 2.6, 0), 7},
			{"outside", Vec3(0, 2.6, d / 2 + 4), 11},
		} do
			local center, state = cloud[2], cloud[3]

			local function random()
				state = (state * 1103515245 + 12345) % 2147483648
				return state / 2147483648
			end

			local function random_direction()
				local z = random() * 2 - 1
				local a = random() * math.pi * 2
				local r = math.sqrt(1 - z * z)
				return Vec3(math.cos(a) * r, z, math.sin(a) * r)
			end

			seg:Shape(
				"Polygon",
				{
					Name = "cloud_" .. cloud[1],
					Material = cloud_material,
					RigidBody = gallery.static_body,
					Polygon = function(poly)
						for _ = 1, 700 do
							local p = center + random_direction() * (2 * random() ^ (1 / 3))
							local size = 0.15 + random() * 0.25
							local a = p + random_direction() * size
							local b = p + random_direction() * size
							local c = p + random_direction() * size
							local e1 = b - a
							local normal = (c - a):GetCross(e1):GetNormalized()
							local tangent_dir = e1:GetNormalized()
							local tangent = {x = tangent_dir.x, y = tangent_dir.y, z = tangent_dir.z, w = 1}
							poly:AddVertex{pos = a, uv = Vec2(0, 0), normal = normal, tangent = tangent}
							poly:AddVertex{pos = b, uv = Vec2(1, 0), normal = normal, tangent = tangent}
							poly:AddVertex{pos = c, uv = Vec2(0, 1), normal = normal, tangent = tangent}
						end
					end,
				}
			)
		end
	end,
}
