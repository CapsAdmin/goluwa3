local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local gallery = import("lua/examples/gallery.lua")
local RADIUS, RINGS, SEGMENTS, SPIKES = 14, 64, 128, 70

local function noise(x, y, z)
	return math.sin(x * 1.7 + y * 0.3 + 1.3) * math.sin(y * 2.3 - z * 0.7 + 0.4) * math.sin(z * 1.9 + x * 0.5 + 2.1) + 0.5 * math.sin(x * 4.1 - z * 3.3 + 0.7) * math.sin(y * 3.7 + x * 2.9) + 0.25 * math.sin(z * 8.3 + y * 7.1 - 1.1) * math.sin(x * 9.7 - y * 5.3)
end

local function build_cave()
	local spikes = {}
	local seed = 1

	local function random()
		seed = (seed * 16807) % 2147483647
		return seed / 2147483647
	end

	for i = 1, SPIKES do
		local up = i % 3 ~= 0
		local y = up and 0.35 + random() * 0.6 or -(0.3 + random() * 0.6)
		local a = random() * math.pi * 2
		local r = math.sqrt(1 - y * y)
		spikes[i] = {
			dir = Vec3(math.cos(a) * r, y, math.sin(a) * r),
			width = math.rad(2 + random() * 4),
			length = RADIUS * (0.2 + random() * (up and 0.55 or 0.35)),
		}
	end

	local positions = {}

	for ring = 0, RINGS do
		local theta = ring / RINGS * math.pi

		for segment = 0, SEGMENTS do
			local phi = segment / SEGMENTS * math.pi * 2
			local dir = Vec3(math.sin(theta) * math.cos(phi), math.cos(theta), math.sin(theta) * math.sin(phi))
			local r = RADIUS * (1 + 0.08 * noise(dir.x * 3, dir.y * 3, dir.z * 3))

			for _, spike in ipairs(spikes) do
				local angle = math.acos(math.clamp(dir:Dot(spike.dir), -1, 1))

				if angle < spike.width then
					local t = 1 - angle / spike.width
					r = math.min(r, RADIUS - spike.length * t * t)
				end
			end

			positions[#positions + 1] = dir * r
		end
	end

	local stride = SEGMENTS + 1
	local indices = {}

	for ring = 0, RINGS - 1 do
		for segment = 0, SEGMENTS - 1 do
			local a = ring * stride + segment + 1
			local b = a + stride
			indices[#indices + 1] = a
			indices[#indices + 1] = a + 1
			indices[#indices + 1] = b
			indices[#indices + 1] = a + 1
			indices[#indices + 1] = b + 1
			indices[#indices + 1] = b
		end
	end

	local normals = {}

	for i = 1, #positions do
		normals[i] = Vec3(0, 0, 0)
	end

	for i = 1, #indices, 3 do
		local ia, ib, ic = indices[i], indices[i + 1], indices[i + 2]
		local pa = positions[ia]
		local n = (positions[ic] - pa):Cross(positions[ib] - pa)
		normals[ia] = normals[ia] + n
		normals[ib] = normals[ib] + n
		normals[ic] = normals[ic] + n
	end

	for i = 1, #positions do
		local n = normals[i]
		normals[i] = n:GetLength() > 0 and n:GetNormalized() or -positions[i]:GetNormalized()
	end

	local poly = Polygon3D.New()

	for i = 1, #indices do
		poly:AddVertex{pos = positions[indices[i]], normal = normals[indices[i]]}
	end

	return poly
end

return {
	title = "Caves",
	lines = {
		"three sealed spiky caves floating above the ground",
		"left: unlit, middle: unshadowed point light, right: shadowed point light",
	},
	size = Vec3(112, 36, 32),
	build = function(seg)
		local rock = Material.FromConfig{
			Color = Color(0.35, 0.55, 0.6, 1),
			Roughness = 0.8,
			Metallic = 0,
			DoubleSided = true,
		}
		local cave_polygon = build_cave()
		local warm = gallery.colors.warm

		for i, x in ipairs{-40, 0, 40} do
			local center = Vec3(x, RADIUS + 6, 0)
			seg:Shape(
				"Polygon",
				{
					Name = "cave_" .. i,
					Position = center,
					Material = rock,
					Polygon = cave_polygon,
					RigidBody = gallery.static_body,
				}
			)

			if i == 2 then
				local light = seg:Entity("light_2", center):AddComponent("light_point")
				light:SetColor(warm)
				light:SetLumen(8000)
				light:SetRange(RADIUS * 1.5)
			elseif i == 3 then
				seg:PointLight("light_3", center, warm, 8000, RADIUS * 1.5)
			end
		end
	end,
}
