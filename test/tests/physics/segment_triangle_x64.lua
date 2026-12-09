local T = import("test/environment.lua")
local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local triangle_scalar = import("goluwa/physics/triangle_scalar.lua")

T.Test("segment triangle x64 kernel matches the lua version", function()
	if ffi.arch ~= "x64" or ffi.os == "Windows" then
		return T.Unavailable("the kernel uses the System V x64 calling convention")
	end

	local reference = triangle_scalar.SegmentToTriangleSqLua
	local kernel = import("goluwa/physics/segment_triangle_x64.lua")
	local v0, v1, v2, normal = Vec3(), Vec3(), Vec3(), Vec3()
	local random = math.random
	math.randomseed(1234)

	local function r(scale)
		return (random() * 2 - 1) * scale
	end

	for i = 1, 20000 do
		local scale = ({1, 10, 0.01, 1000})[i % 4 + 1]
		v0.x, v0.y, v0.z = r(scale), r(scale), r(scale)
		v1.x, v1.y, v1.z = r(scale), r(scale), r(scale)
		v2.x, v2.y, v2.z = r(scale), r(scale), r(scale)
		local ax, ay, az = r(scale), r(scale), r(scale)
		local bx, by, bz = r(scale), r(scale), r(scale)
		local kind = i % 7

		if kind == 1 then
			v2.x, v2.y, v2.z = v1.x, v1.y, v1.z
		elseif kind == 2 then
			v2.x, v2.y, v2.z = (v0.x + v1.x) / 2, (v0.y + v1.y) / 2, (v0.z + v1.z) / 2
		elseif kind == 3 then
			bx, by, bz = ax, ay, az
		elseif kind == 4 then
			bx, by, bz = ax + v1.x - v0.x, ay + v1.y - v0.y, az + v1.z - v0.z
		elseif kind == 5 then
			local cx, cy, cz = (v0.x + v1.x + v2.x) / 3, (v0.y + v1.y + v2.y) / 3, (v0.z + v1.z + v2.z) / 3
			ax, ay, az = cx + r(scale), cy + r(scale), cz + r(scale)
			bx, by, bz = 2 * cx - ax, 2 * cy - ay, 2 * cz - az
		elseif kind == 6 then
			ax, ay, az, bx, by, bz = v0.x, v0.y, v0.z, v1.x, v1.y, v1.z
		end

		local face_normal = nil

		if i % 2 == 0 then
			local nx, ny, nz, length_sq = triangle_scalar.TriangleNormalRaw(v0, v1, v2)

			if length_sq > 1e-20 then
				local inverse_length = 1 / math.sqrt(length_sq)
				normal.x, normal.y, normal.z = nx * inverse_length, ny * inverse_length, nz * inverse_length
				face_normal = normal
			end
		end

		local epsilon = ({0.00001, 0.001, nil})[i % 3 + 1]
		local expected = {reference(ax, ay, az, bx, by, bz, v0, v1, v2, face_normal, epsilon)}
		local got = {kernel(ax, ay, az, bx, by, bz, v0, v1, v2, face_normal, epsilon)}

		for j = 1, 7 do
			if got[j] ~= expected[j] then
				error(
					(
						"case %d output %d: expected %s got %s\nexpected %s\ngot %s"
					):format(
						i,
						j,
						expected[j],
						got[j],
						list.concat(expected, ", "),
						list.concat(got, ", ")
					)
				)
			end
		end
	end
end)
