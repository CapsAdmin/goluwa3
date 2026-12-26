local T = import("test/environment.lua")
local Random = import("goluwa/math/random.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")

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
	local textures = import("goluwa/render3d/procedural/textures.lua")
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

T.Test3D("a built procedural model is read back from the disk cache until a generator it used changes", function()
	local library = import("goluwa/render3d/procedural/library.lua")
	local Material = import("goluwa/render3d/material/material.lua")
	local fs = import("goluwa/filesystem/fs.lua")
	local lib = library.New("procedural_test")
	local builds = 0

	lib.AddMaterialKind("tint", function(data)
		local material = Material.New{RoughnessMultiplier = data.roughness}
		material:SetName("procedural_test/tint")
		return material
	end)

	lib.AddGenerator(
		"slab",
		{
			category = "test",
			defaults = {size = 1},
			build = function(config)
				builds = builds + 1
				local builder = MeshBuilder.New()
				builder:Box(0, 0, 0, config.size, 0.1, config.size, 0, 1)
				return {
					{
						mesh = builder:Build{name = "slab"},
						material = lib.MakeMaterial("tint", {roughness = 0.25}),
					},
					anchors = {top = {0, 0.05, 0}},
				}
			end,
		}
	)
	local config = {size = 1 + os.clock() % 1}
	lib.Build("slab", config)
	T(builds)["=="](1)
	lib.cache = {}
	local parts = lib.Build("slab", config)
	T(builds)["=="](1)
	T(parts[1].material:GetRoughnessMultiplier())["=="](0.25)
	T(parts[1].mesh:GetName())["=="]("slab")
	T(parts.anchors.top[2])["=="](0.05)
	local get_version = lib.GetVersion
	lib.GetVersion = function()
		return "changed"
	end
	lib.cache = {}
	lib.Build("slab", config)
	lib.GetVersion = get_version
	T(builds)["=="](2)
	fs.remove_directory_recursive("storage/cache/procedural_models/procedural_test")
end)

T.Test3D("a generator without its asset is replaced by its fallback until the asset is there", function()
	local library = import("goluwa/render3d/procedural/library.lua")
	local vfs = import("goluwa/vfs.lua")
	local fs = import("goluwa/filesystem/fs.lua")
	local resource = import("goluwa/resource.lua")
	local Color = import("goluwa/structs/color.lua")
	local directory = vfs.GetStorageDirectory("temp") .. "library_asset_test/"
	fs.create_directory_recursive(directory)
	vfs.Mount("os:" .. directory)
	local made = library.New("library_asset_test")
	made.AddMaterial("plain", {textures = {}, material = {ColorMultiplier = Color(1, 1, 1, 1)}})

	local function add(name, size, assets, fallback)
		made.AddGenerator(
			name,
			{
				category = "test",
				defaults = {},
				assets = assets,
				fallback = fallback,
				build = function()
					local builder = MeshBuilder.New()
					builder:Box(0, 0, 0, size, size, size, 0.1, 1)
					return {{mesh = builder:Build(), material = made.GetMaterial("plain")}}
				end,
			}
		)
	end

	add("simple", 1)
	add("detailed", 2, {"library_asset_test.bin"}, "simple")
	local repository, providers = resource.repository, resource.providers
	resource.providers = {}
	resource.repository = {
		IsInside = function()
			return false
		end,
		Find = function() end,
		Get = function(_, path, on_success, on_error)
			on_error("no network")
		end,
	}
	local prepared = 0

	local function prepare()
		made.PrepareAssets("detailed", function()
			prepared = prepared + 1
		end)

		T.WaitUntil(function()
			return prepared > 0
		end, 5)

		prepared = 0
		return made.Build("detailed")
	end

	T(prepare() == made.Build("simple"))["=="](true)
	resource.repository.Get = function(_, path, on_success)
		fs.write_file(directory .. path, "data")
		vfs.ClearCallCache()
		on_success(directory .. path, true)
	end
	local found = prepare()
	T(found ~= made.Build("simple"))["=="](true)
	T(found == made.Build("detailed"))["=="](true)
	resource.repository, resource.providers = repository, providers
	vfs.Unmount("os:" .. directory)
	fs.remove_directory_recursive(directory:sub(1, -2))
	fs.remove_directory_recursive("storage/cache/procedural_models/library_asset_test")
end)
