local T = import("test/environment.lua")
local Random = import("lua/procedural/random.lua")
local MeshBuilder = import("lua/procedural/mesh_builder.lua")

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
