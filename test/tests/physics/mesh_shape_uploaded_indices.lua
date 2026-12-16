local T = import("test/environment.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local triangle_mesh = import("goluwa/physics/triangle_mesh.lua")

-- a static builder mesh keeps packed 0 based indices and unpacks them 1 based, collision has to see the same triangles
T.Test3D("collision triangles of an unpacked builder mesh are the ones it was built from", function()
	local mesh = MeshBuilder.New()

	for i = 0, 2 do
		local x = i * 2

		mesh:Polygon(
			{{x, 0, 0}, {x + 1, 0, 0}, {x + 1, 0, 1}, {x, 0, 1}},
			function(px, _, pz)
				return px, pz
			end,
			{x, -1, 0}
		)
	end

	local polygon = mesh:Build{name = "mesh_shape_uploaded_indices", static = true}
	local triangles = triangle_mesh.GetPolygonTriangles(polygon)
	T(#triangles)["=="](6)

	for _, triangle in ipairs(triangles) do
		T(triangle.max_x - triangle.min_x)["=="](1)
	end
end)
