local T = import("test/environment.lua")
local ffi = require("ffi")
local codec = import("goluwa/codec.lua")
local bc = import("goluwa/codecs/bc.lua")
local assets = import("goluwa/assets.lua")
local Entity = import("goluwa/entities/entity.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local foliage = import("lua/foliage/foliage.lua")
local textures = import("lua/foliage/textures.lua")
local Random = import("goluwa/math/random.lua")
local Vec3 = import("goluwa/structs/vec3.lua")

local function raises(fn, text)
	local ok, err = pcall(fn)
	T(ok)["=="](false)
	T(tostring(err))["contains"](text)
end

local function checksum(parts)
	local h = 0

	for _, part in ipairs(parts) do
		local packed = part.mesh.packed
		local floats = ffi.cast("const float *", packed.vertices)

		-- the jit fuses multiply-adds on arm64, so a jitted rebuild differs in the last bits
		for i = 0, ffi.sizeof(packed.vertices) / 4 - 1 do
			h = (h * 31 + math.floor(floats[i] * 10000 + 0.5)) % 4294967291
		end

		for i = 0, packed.index_count - 1 do
			h = (h * 31 + packed.indices[i]) % 4294967291
		end
	end

	return h
end

local function build(name, config)
	local resolved, generator = foliage.Resolve(name, config)
	return generator.build(resolved, Random.New(resolved.seed))
end

T.Test("foliage generators refuse keys they do not have", function()
	raises(function()
		foliage.Resolve("oak", {sede = 1})
	end, "unknown oak key sede")

	raises(
		function()
			foliage.Resolve("no_such_tree", {})
		end,
		"unknown foliage generator"
	)

	raises(
		function()
			textures.GetSource("bark", {colour = {1, 1, 1}})
		end,
		"unknown bark texture key colour"
	)
end)

T.Test3D("foliage assets are the same for the same seed and config and differ for another seed", function()
	for _, case in ipairs{
		{"oak", {seed = 4}},
		{"palm", {seed = 4}},
		{"grass_meadow", {seed = 4, blades = 20}},
		{"boulder", {seed = 4, resolution = 6}},
		{"daisies", {seed = 4}},
		{"mushrooms", {seed = 4}},
	} do
		local name, config = case[1], case[2]
		local first = checksum(build(name, config))
		T(checksum(build(name, config)))["=="](first)
		T(
			checksum(build(name, {seed = 5, blades = config.blades, resolution = config.resolution})) ~= first
		)["=="](true)
	end

	T(
		checksum(build("boulder", {seed = 4, resolution = 6, noise = 0.4})) ~= checksum(build("boulder", {seed = 4, resolution = 6}))
	)["=="](true)
	T(
		foliage.Build("boulder", {seed = 9, resolution = 4}) == foliage.Build("boulder", {resolution = 4, seed = 9})
	)["=="](true)
end)

T.Test3D("foliage trees bend in the wind and their leaves let light through", function()
	local parts = foliage.Build("birch", {seed = 1})
	local wood, leaves = parts[1], parts[2]
	T(wood.mesh:GetBendHeight())[">"](5)
	T(leaves.mesh:GetBendHeight())["=="](wood.mesh:GetBendHeight())
	T(wood.material:GetBending())[">"](0)
	T(leaves.material:GetBending())[">"](0)
	T(leaves.material:GetDetailBending())["=="]("leaves")
	T(leaves.material:GetDiffuseTransmission())[">"](0)
	T(leaves.material:GetAlphaTest())["=="](true)
	T(leaves.material:GetDoubleSided())["=="](true)
	T(leaves.material:GetTransmissionTexture() ~= nil)["=="](true)
	local grass = foliage.Build("grass_meadow", {seed = 1, blades = 10})[1]
	T(grass.material:GetDetailBending())["=="]("grass")
	T(grass.material:GetDiffuseTransmission())[">"](0)
	T(grass.material:GetBendDetailBranchAmplitude())["<="](0.05)
	T(grass.material:GetBendDetailPhase())["<="](2)
end)

T.Test("foliage branches measure how far out they reach", function()
	local trees = import("lua/foliage/trees.lua")
	local spec = {taper = 0.5}
	local up = trees.Grow(Random.New(1), Vec3(0, 0, 0), Vec3(0, 1, 0), 4, 0.1, spec, 8)
	local out = trees.Grow(Random.New(1), Vec3(0, 0, 0), Vec3(1, 0, 0), 4, 0.1, spec, 8)
	T(up[#up].reach)["~"](0)
	T(out[#out].reach)["~"](4)
	T(trees.Stiffness(out[#out].reach, 0.1))["~"](0.6)
	T(trees.StiffnessAlong(0.7, Vec3(0, 2, 0), 0.1))["~"](0.7)
	T(trees.StiffnessAlong(0.7, Vec3(1, 2, 0), 0.1))["~"](0.6)
end)

local function colors(part)
	local packed = part.mesh.packed
	local out = {}

	for i = 0, packed.vertex_count - 1 do
		local v = packed.vertices[i]
		out[i + 1] = {
			y = v.position[1],
			x = v.position[0],
			z = v.position[2],
			r = v.vertex_color[0],
			g = v.vertex_color[1],
			b = v.vertex_color[2],
		}
	end

	return out
end

local function cards(part)
	local packed = part.mesh.packed
	local starts = {}

	for i = 0, packed.index_count - 1, 3 do
		local a, b, c = packed.indices[i], packed.indices[i + 1], packed.indices[i + 2]
		starts[math.min(a, b, c) + 1] = true
	end

	local out = {}

	for start in pairs(starts) do
		out[#out + 1] = {start}
	end

	table.sort(out, function(a, b)
		return a[1] < b[1]
	end)

	for i, card in ipairs(out) do
		card[2] = out[i + 1] and out[i + 1][1] - 1 or packed.vertex_count
	end

	return out
end

T.Test3D("foliage trunks only sway in the wind and what grows on them turns about where it is held", function()
	for _, name in ipairs{"pine", "oak", "birch", "willow", "bush"} do
		for _, v in ipairs(colors(build(name, {seed = 1, levels = {}})[1])) do
			T(v.b)["=="](1)
		end
	end

	local pine = foliage.generators.pine.defaults

	for _, v in ipairs(colors(build("pine", {seed = 1, levels = {pine.levels[1]}})[1])) do
		T(v.b >= 1 - pine.flex * (math.sqrt(v.x * v.x + v.z * v.z) + 2))["=="](true)
	end

	for _, name in ipairs{"pine", "oak", "birch", "willow"} do
		local part = build(name, {seed = 1})[2]
		local leaves = colors(part)

		for _, card in ipairs(cards(part)) do
			local base = leaves[card[1]]

			for i = card[1], card[2] do
				if leaves[i].r < base.r then base = leaves[i] end
			end

			T(base.r)["=="](0)

			for i = card[1], card[2] do
				T(leaves[i].b <= base.b + 1e-6)["=="](true)
			end
		end
	end

	local palm = build("palm", {seed = 1})

	for _, v in ipairs(colors(palm[1])) do
		T(v.b)["=="](1)
	end

	local top = palm[1].mesh:GetAABB().max_y

	for _, v in ipairs(colors(palm[2])) do
		if v.r == 0 and math.abs(v.y - top) < 0.5 then T(v.b)["~"](1) end
	end
end)

T.Test3D("foliage leaves have their normals lean away from the trunk", function()
	local pine = foliage.generators.pine.defaults
	local leaves = {}

	for key, value in pairs(pine.leaves) do
		leaves[key] = value
	end

	leaves.bend = 1
	local parts = build("pine", {seed = 1, leaves = leaves})
	local top = 0

	for _, v in ipairs(colors(parts[1])) do
		if math.sqrt(v.x * v.x + v.z * v.z) < 0.3 then top = math.max(top, v.y) end
	end

	local packed = parts[2].mesh.packed
	local checked = 0

	for i = 0, packed.vertex_count - 1 do
		local v = packed.vertices[i]
		local x, y, z = v.position[0], v.position[1], v.position[2]
		local out = math.sqrt(x * x + z * z)

		if y < top * 0.9 and out > 2.5 then
			T(math.abs(v.normal[1]) < 0.3)["=="](true)
			T((v.normal[0] * x + v.normal[2] * z) / out > 0.8)["=="](true)
			checked = checked + 1
		end
	end

	T(checked)[">"](1000)
end)

T.Test3D("foliage grass and flowers are held at their roots", function()
	for _, name in ipairs{"grass_meadow", "grass_tussock", "daisies", "reeds"} do
		for _, part in ipairs(build(name, {seed = 1})) do
			for _, v in ipairs(colors(part)) do
				if v.y < 0 then
					T(v.b)["~"](1)
					T(v.r)["=="](0)
				end
			end
		end
	end
end)

T.Test3D("foliage models load by their asset path", function()
	local path = foliage.GetModelPath("rocks", "boulder_a")
	T(assets.ResolvePath(path, "models"))["=="](path)
	local entry = assets.GetModel(path)
	T(entry.is_ready)["=="](true)
	T(entry.value.kind)["=="]("procedural_model")
	local loaded

	model_loader.LoadModel(path, function(data)
		loaded = data
	end)

	T(loaded ~= nil)["=="](true)
	T(loaded[1].mesh)["=="](foliage.Build("boulder", {seed = 1})[1].mesh)
	local options = entry.value.create_primitives{seed = 2}
	T(options[1].mesh)["=="](foliage.Build("boulder", {seed = 2})[1].mesh)
	local ent = Entity.New{Name = "foliage_test_rock"}
	ent:AddComponent("transform")
	ent:AddComponent("visual"):SetModelPath(path)
	T(ent.visual:IsLoading())["=="](false)
	T(#ent.visual:GetRenderEntries())[">"](0)
	ent:Remove()
end)

T.Test3D("foliage textures and materials are assets and draw the same from the same seed", function()
	for _, name in ipairs{
		"oak_leaves",
		"oak_bark",
		"rock_granite",
		"grass_meadow",
		"flower_poppy",
		"mushroom_amanita",
	} do
		local material = assets.GetMaterial(foliage.GetMaterialPath(name))
		T(material:GetAlbedoTexture() ~= nil)["=="](true)
		T(material:GetNormalTexture() ~= nil)["=="](true)
		T(material:GetRoughnessTexture() ~= nil)["=="](true)
	end

	for name, definition in pairs(foliage.materials) do
		T(next(definition.textures) == nil or definition.textures.roughness ~= nil)["=="](true)
	end

	local path = foliage.GetTexturePath("oak_bark", "albedo")
	T(assets.ResolvePath(path, "textures"))["=="](path)
	local small = {seed = 3, width = 32, height = 32}
	local a = textures.BuildData("bark", "albedo", small)
	local b = textures.BuildData("bark", "albedo", small)
	local c = textures.BuildData("bark", "albedo", {seed = 4, width = 32, height = 32})
	T(a == b)["=="](true)
	T(a ~= c)["=="](true)

	local function decode(data, format)
		local info = assert(codec.DecodeData("x.dds", data))
		local mip = info.mip_info[1]
		return bc.Decode(format, info.data + mip.offset, mip.width, mip.height), mip
	end

	local leaves = decode(textures.BuildData("leaves", "albedo", {seed = 3, width = 128, height = 32}), "bc7")
	local clear, solid = 0, 0

	for i = 3, 128 * 32 * 4 - 1, 4 do
		if leaves[i] < 128 then clear = clear + 1 else solid = solid + 1 end
	end

	T(clear)[">"](0)
	T(solid)[">"](0)

	local function roughness_range(pixels, count)
		local low, high = 255, 0

		for i = 0, count - 1 do
			low = math.min(low, pixels[i * 4])
			high = math.max(high, pixels[i * 4])
		end

		return low, high
	end

	local bark, mip = decode(textures.BuildData("bark", "roughness", {seed = 3, width = 64, height = 64}), "bc4")
	T(mip.width * mip.height)["=="](64 * 64)
	local low, high = roughness_range(bark, 64 * 64)
	T(high - low)[">"](25)
	low = roughness_range(
		decode(
			textures.BuildData("leaves", "roughness", {seed = 3, width = 256, height = 64, berries = 6}),
			"bc4"
		),
		256 * 64
	)
	T(low)["<"](100)
end)

T.Test("foliage scatter sets only grow registered foliage models", function()
	local sets = import("lua/foliage/scatter_sets.lua")
	local count = 0

	for _, set in pairs(sets) do
		if type(set) == "table" then
			for _, proto in ipairs(set.protos) do
				T(assets.virtual_assets[proto.model] ~= nil)["=="](true)
				count = count + 1
			end
		end
	end

	T(count)[">"](40)
end)

T.Test3D("foliage generators state the skeleton of every bending vertex themselves", function()
	local vegetation_pivots = import("goluwa/render3d/scatter/vegetation_pivots.lua")
	local compute = vegetation_pivots.ComputeArray
	local names = {}

	for name in pairs(foliage.generators) do
		names[#names + 1] = name
	end

	table.sort(names)
	local bending, rooted = 0, 0
	vegetation_pivots.ComputeArray = function()
		return false
	end
	local ok, err = pcall(function()
		for i, name in ipairs(names) do
			local parts = foliage.Build(name, {seed = 91000 + i})
			local root

			for _, part in ipairs(parts) do
				if part.mesh:GetBendHeight() > 0 then
					bending = bending + 1
					local packed = part.mesh.packed

					for v = 0, packed.vertex_count - 1 do
						local vertex = packed.vertices[v]
						T(vertex.pivot[3])["=="](1)
					end

					local part_root = part.mesh:GetRootChain()
					root = root or part_root

					if part_root then
						rooted = rooted + 1
						T(part_root)["=="](root)
						T(part_root.flex)["=="](0.2)
						T(part_root.tip[2] > part_root.pivot[2])["=="](true)
					end
				end
			end
		end
	end)
	vegetation_pivots.ComputeArray = compute

	if not ok then error(err, 0) end

	T(bending)[">"](20)
	T(rooted)[">"](10)
end)

T.Test("foliage leaf cards turn toward the sky", function()
	local trees = import("lua/foliage/trees.lua")
	local rng = Random.New(1)
	local cards = trees.NewCards()

	for i = 1, 200 do
		local angle = i * 2.4
		local out = Vec3(math.cos(angle), 0, math.sin(angle))
		trees.AddCard(
			cards,
			rng,
			out * 2 + Vec3(0, 3 + i % 5, 0),
			(out + Vec3(0, rng:Range(-0.5, 0.5), 0)):GetNormalized(),
			Vec3(-out.z, 0, out.x),
			0.6,
			35,
			0,
			1,
			0.1,
			4,
			1
		)
	end

	local function mean_up()
		local sum = 0

		for _, card in ipairs(cards) do
			sum = sum + math.abs(card.normal.y)
		end

		return sum / #cards
	end

	local before = mean_up()
	trees.OrientCardsToSky(
		cards,
		Random.New(2),
		{
			sky_facing = 1,
			sky_outward = 1,
			sky_spread = 10,
			sky_tilt = 35,
			sun_bias = 0,
			sun_azimuth = 180,
		}
	)
	T(mean_up())[">"](before + 0.25)

	for _, card in ipairs(cards) do
		T(math.abs(card.normal:GetDot(card.up:GetNormalized())))["<"](1e-4)
	end
end)

T.Test3D("grass blades and crossed cards state their own skeleton unless the caller already has one", function()
	import("lua/foliage/foliage.lua")
	local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
	local grass = import("lua/foliage/grass.lua")
	local builder = MeshBuilder.New()
	local root = Vec3(1, 0.5, 2)
	grass.AddBlade(builder, root, Vec3(1, 0, 0), 1, 0.05, 0.3, 0.1, 0, 4, 0, 1, 0)
	T(builder:GetChain())["=="](nil)
	local blade_vertices = builder:GetVertexCount()
	grass.AddCrossedCards(builder, Vec3(-1, 0, 0), Vec3(0, 1, 0), 0.6, 1, 0, 1, 0, 1, Random.New(1))
	T(builder:GetChain())["=="](nil)
	local polygon = builder:Build{}
	local vertices = polygon.packed.vertices
	T(builder.chain_vertices)["=="](builder:GetVertexCount())

	for i = 0, blade_vertices - 1 do
		T(vertices[i].pivot[3])["=="](1)
		T(math.abs(vertices[i].pivot[0] - 1) < 1e-5)["=="](true)
		T(math.abs(vertices[i].pivot[1] - 0.5) < 1e-5)["=="](true)
		T(math.abs(vertices[i].pivot[2] - 2) < 1e-5)["=="](true)
		T(math.abs(vertices[i].chain_tip[0] - 1.3) < 1e-5)["=="](true)
		T(math.abs(vertices[i].chain_tip[1] - 1.4) < 1e-5)["=="](true)
		T(vertices[i].chain_mid[1] > 0.5 and vertices[i].chain_mid[1] < 1.4)["=="](true)
	end

	for i = blade_vertices, builder:GetVertexCount() - 1 do
		T(vertices[i].pivot[1])["=="](0)
		T(math.abs(vertices[i].chain_tip[1] - 0.6) < 1e-5)["=="](true)
		T(math.abs(vertices[i].chain_mid[1] - 0.3) < 1e-5)["=="](true)
	end

	local owned = MeshBuilder.New()
	owned:SetChain(9, 9, 9, 8, 8, 8, 7, 7, 7)
	local outer = owned:GetChain()
	grass.AddBlade(owned, root, Vec3(1, 0, 0), 1, 0.05, 0.3, 0.1, 0, 4, 0, 1, 0)
	grass.AddCrossedCards(owned, Vec3(-1, 0, 0), Vec3(0, 1, 0), 0.6, 1, 0, 1, 0, 1, Random.New(1))
	T(owned:GetChain())["=="](outer)
	local owned_vertices = owned:Build{}.packed.vertices

	for i = 0, owned:GetVertexCount() - 1 do
		T(owned_vertices[i].pivot[0])["=="](9)
		T(owned_vertices[i].chain_tip[0])["=="](7)
	end
end)

T.Test3D("foliage hull leaf cards follow the outline of their leaves instead of the whole tile", function()
	local function card_area(hull)
		local leaves = table.merge(table.copy(foliage.generators.oak.defaults.leaves), {hull = hull})
		local part = build("oak", {seed = 1, leaves = leaves})[2]
		local packed = part.mesh.packed
		local area = 0

		for i = 0, packed.index_count - 1, 3 do
			local a = packed.vertices[packed.indices[i]].position
			local b = packed.vertices[packed.indices[i + 1]].position
			local c = packed.vertices[packed.indices[i + 2]].position
			local ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
			local vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
			area = area + math.sqrt((uy * vz - uz * vy) ^ 2 + (uz * vx - ux * vz) ^ 2 + (ux * vy - uy * vx) ^ 2) / 2
		end

		return area, #cards(part), packed.vertex_count
	end

	local quad_area, quad_cards, quad_vertices = card_area(false)
	local hull_area, hull_cards, hull_vertices = card_area(true)
	T(hull_cards)["=="](quad_cards)
	T(hull_vertices > quad_vertices)["=="](true)
	T(hull_area < quad_area * 0.3)["=="](true)
end)

T.Test3D("foliage trees keep wood behind the clearance of the walls they are given and leaves and flowers out of them", function()
	for _, name in ipairs{"barringtonia", "peltophorum", "delonix"} do
		local free = build(name, {seed = 4})
		local walled = build(name, {seed = 4, obstacles = {{90, 2, 40}}})
		local limit = 2 - foliage.generators[name].defaults.obstacle_clearance

		for i, part in ipairs(walled) do
			local packed = part.mesh.packed
			local reach = -math.huge

			for v = 0, packed.vertex_count - 1 do
				reach = math.max(reach, packed.vertices[v].position[2])
			end

			T(reach <= (i == 1 and limit + 0.05 or 2))["=="](true)
			T(free[i].mesh.packed.vertex_count > 0)["=="](true)
		end
	end
end)

T.Test3D("foliage trees carry stubs of lost branches on the trunk and limbs", function()
	local with = build("peltophorum", {seed = 1})[1].mesh.packed.vertex_count
	local without = build("peltophorum", {seed = 1, stubs = false})[1].mesh.packed.vertex_count
	T(with > without)["=="](true)
end)
