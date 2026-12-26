local T = import("test/environment.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local iso_surface = import("goluwa/render3d/model/iso_surface.lua")

T.Test3D("a distance field becomes a closed surface that faces outward", function()
	local mesh = MeshBuilder.New()

	iso_surface.Build(
		mesh,
		function(x, y, z)
			return iso_surface.Ellipsoid(x - 1, y, z, 0.8, 0.8, 0.8)
		end,
		{-0.2, -1, -1},
		{2, 1, 1},
		0.1
	)

	local polygon = mesh:Build()
	local vertices, indices = polygon.packed.vertices, polygon.packed.indices
	local volume, off = 0, 0

	for i = 0, polygon.packed.vertex_count - 1 do
		local p = vertices[i].position
		off = math.max(off, math.abs(math.sqrt((p[0] - 1) ^ 2 + p[1] ^ 2 + p[2] ^ 2) - 0.8))
	end

	for i = 0, polygon.packed.index_count - 1, 3 do
		local a, c, b = vertices[indices[i]].position,
		vertices[indices[i + 1]].position,
		vertices[indices[i + 2]].position
		volume = volume + a[0] * (
				b[1] * c[2] - b[2] * c[1]
			) + a[1] * (
				b[2] * c[0] - b[0] * c[2]
			) + a[2] * (
				b[0] * c[1] - b[1] * c[0]
			)
	end

	T(off < 0.02)["=="](true)
	T(math.abs(volume / 6 / (4 / 3 * math.pi * 0.8 ^ 3) - 1) < 0.05)["=="](true)
end)
