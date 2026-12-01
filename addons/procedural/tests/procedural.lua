local T = import("test/environment.lua")
local Random = import("lua/procedural/random.lua")
local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local weathering_bake = import("goluwa/render3d/model/weathering_bake.lua")

T.Test("procedural random numbers come from the seed alone", function()
	local a, b, c = Random.New(7), Random.New(7), Random.New(8)
	local same, different = true, false

	for _ = 1, 100 do
		local x, y, z = a:Next(), b:Next(), c:Next()
		same = same and x == y
		different = different or x ~= z
		T(x >= 0 and x < 1)["=="](true)
	end

	T(same)["=="](true)
	T(different)["=="](true)
	local first = Random.New(3):Fork("leaves"):Next()
	local parent = Random.New(3)
	parent:Next()
	parent:Next()
	T(parent:Fork("leaves"):Next())["=="](first)
	T(Random.New(3):Fork("trunk"):Next() ~= first)["=="](true)
end)

T.Test3D("a mesh builder writes the chain it was given into every vertex and the root into the mesh", function()
	local builder = MeshBuilder.New()
	builder:SetChain(0, 1, 0, 0.5, 1, 0, 1, 1, 0)
	builder:SetColor(0, 0, 1)
	local a = builder:Vertex(0, 1, 0, 0, 1, 0, 0, 0)
	local b = builder:Vertex(1, 1, 0, 0, 1, 0, 1, 0)
	local c = builder:Vertex(1, 2, 0, 0, 1, 0, 1, 1)
	builder:ClearChain()
	local loose = builder:Vertex(5, 5, 5, 0, 1, 0, 0, 0)
	builder:Triangle(a, b, c)
	builder:Triangle(a, c, loose)
	local root = {pivot = {0, 0, 0}, mid = {0, 1, 0}, tip = {0, 2, 0}, flex = 0.2}
	local polygon = builder:Build{root_chain = root}
	T(polygon:GetRootChain())["=="](root)
	local vertices = polygon.packed.vertices

	for i = 0, 2 do
		T(vertices[i].pivot[3])["=="](1)
		T(vertices[i].pivot[1])["=="](1)
		T(vertices[i].chain_mid[0])["=="](0.5)
		T(vertices[i].chain_tip[0])["=="](1)
	end

	T(builder.chain_vertices)["=="](3)
	T(vertices[3].pivot[3])["=="](1)
end)

T.Test3D("a bevelled box has its size and every face points away from its centre", function()
	local builder = MeshBuilder.New()
	builder:Box(1, 2, 3, 0.2, 0.1, 0.25, 0.02, 1)
	local min_x, max_x, min_y, max_y, min_z, max_z = math.huge, -math.huge, math.huge, -math.huge, math.huge, -math.huge

	for i = 0, builder:GetVertexCount() - 1 do
		local x, y, z = builder:GetPosition(i)
		local nx, ny, nz = builder:GetNormal(i)
		T((x - 1) * nx + (y - 2) * ny + (z - 3) * nz > 0)["=="](true)
		min_x, max_x = math.min(min_x, x), math.max(max_x, x)
		min_y, max_y = math.min(min_y, y), math.max(max_y, y)
		min_z, max_z = math.min(min_z, z), math.max(max_z, z)
	end

	T(math.abs(max_x - min_x - 0.2) < 1e-6)["=="](true)
	T(math.abs(max_y - min_y - 0.1) < 1e-6)["=="](true)
	T(math.abs(max_z - min_z - 0.25) < 1e-6)["=="](true)
	T(builder:GetIndexCount() / 3)["=="](6 * 2 + 12 * 2 + 8)
end)

T.Test("triangulating an outline with holes covers exactly the area between them", function()
	local outer = MeshBuilder.Subdivide({{0, 0}, {1, 0}, {1, 1}, {0, 1}}, 0.25)
	local holes = {
		{{0.2, 0.2}, {0.2, 0.4}, {0.4, 0.4}, {0.4, 0.2}},
		{{0.6, 0.6}, {0.8, 0.6}, {0.8, 0.8}, {0.6, 0.8}},
	}
	local points, triangles = MeshBuilder.Triangulate{outer, holes[1], holes[2]}
	local total = 0

	for _, t in ipairs(triangles) do
		local a, b, c = points[t[1]], points[t[2]], points[t[3]]
		local area = ((b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1])) / 2
		T(area >= -1e-9)["=="](true)
		total = total + area
	end

	T(math.abs(total - (1 - 0.04 - 0.04)) < 1e-9)["=="](true)
end)

T.Test("texture sources keep only the branches of their own style", function()
	local textures = import("lua/procedural/textures.lua")
	local glsl = table.concat(
		{
			"common",
			"#if STYLE == 0 || STYLE == 2",
			"zero or two",
			"#elif STYLE == 1",
			"one",
			"#ifndef KEEP",
			"nested",
			"#endif",
			"#else",
			"other",
			"#endif",
			"tail",
		},
		"\n"
	)
	T(textures.PruneStyle(glsl, 2))["=="]("common\nzero or two\ntail")
	T(textures.PruneStyle(glsl, 1))["=="]("common\none\n#ifndef KEEP\nnested\n#endif\ntail")
	T(textures.PruneStyle(glsl, 5))["=="]("common\nother\ntail")
end)

T.Test3D("the weathering bake puts cavity into corners and convexity onto edges, not onto open faces", function()
	local builder = MeshBuilder.New()
	builder:Box(0, 0.05, 0, 2, 0.1, 2, 0, 1)
	builder:Box(0, 0.35, 0, 0.5, 0.5, 0.5, 0, 1)
	local packed = builder:Build{static = true}.packed
	local mesh = {
		vertices = packed.vertices,
		vertex_count = packed.vertex_count,
		indices = packed.indices,
		index_count = packed.index_count,
	}
	weathering_bake.BakeModel({mesh})
	local vertices = mesh.vertices
	local corner_cavity, open_cavity, edge_convex = 0, 1, 0

	for i = 0, mesh.vertex_count - 1 do
		local p, n, w = vertices[i].position, vertices[i].normal, vertices[i].weathering

		if math.abs(n[0]) > 0.9 and math.abs(p[0]) < 0.26 and math.abs(p[1] - 0.1) < 1e-4 then
			corner_cavity = math.max(corner_cavity, w[0])
		end

		if
			n[1] > 0.9 and
			math.abs(p[1] - 0.1) < 1e-4 and
			math.abs(p[0]) > 0.85 and
			math.abs(p[2]) > 0.85
		then
			open_cavity = math.min(open_cavity, 1 - w[0])
		end

		if n[1] > 0.9 and math.abs(p[1] - 0.6) < 1e-4 then
			if math.abs(p[0]) > 0.24 and math.abs(p[2]) > 0.24 then
				edge_convex = math.max(edge_convex, w[1])
			end
		end
	end

	T(corner_cavity > 0.2)["=="](true)
	T(open_cavity > 0.95)["=="](true)
	T(edge_convex > 0.3)["=="](true)
end)

T.Test3D("the weathering bake finds the seam where one part stands on another part's wide face", function()
	local meshes = {}

	for i, box in ipairs{{0, 0.05, 0, 4, 0.1, 4}, {0, 0.6, 0, 0.2, 1, 3}} do
		local builder = MeshBuilder.New()
		builder:Box(box[1], box[2], box[3], box[4], box[5], box[6], 0, 1)
		local packed = builder:Build{static = true}.packed
		meshes[i] = {
			vertices = packed.vertices,
			vertex_count = packed.vertex_count,
			indices = packed.indices,
			index_count = packed.index_count,
		}
	end

	local slab_vertices = meshes[1].vertex_count
	weathering_bake.BakeModel(meshes)
	T(meshes[1].vertex_count > slab_vertices)["=="](true)
	local seam, open = 0, 1

	for i = 0, meshes[1].vertex_count - 1 do
		local p, n, w = meshes[1].vertices[i].position, meshes[1].vertices[i].normal, meshes[1].vertices[i].weathering

		if n[1] > 0.9 and math.abs(p[1] - 0.1) < 1e-4 then
			if math.abs(math.abs(p[0]) - 0.1) < 0.15 and math.abs(p[2]) < 1.2 then
				seam = math.max(seam, w[0])
			end

			if math.abs(p[0]) > 1.5 then open = math.min(open, 1 - w[0]) end
		end
	end

	T(seam > 0.2)["=="](true)
	T(open > 0.9)["=="](true)
end)
