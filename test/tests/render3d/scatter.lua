local ffi = require("ffi")
local T = import("test/environment.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local ScatterSet = import("goluwa/render3d/scatter/set.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")

local function raises(fn, text)
	local ok, err = pcall(fn)
	T(ok)["=="](false)
	T(tostring(err))["contains"](text)
end

local function build_prototype(overrides)
	local definition = {model = "unused.cgf"}

	for k, v in pairs(overrides or {}) do
		definition[k] = v
	end

	return ScatterSet.New{Name = "test_registry", Prototypes = {definition}}.protos[1]
end

T.Test("scatter set prototypes get their defaults", function()
	local proto = build_prototype()
	T(proto.density)["=="](1)
	T(proto.scale_min)["=="](1)
	T(proto.scale_max)["=="](1)
	T(proto.align)["=="](0)
	T(proto.layers[1])["=="](1)
	T(proto.state)["=="]("unloaded")
end)

T.Test("scatter set ranges and angles are converted", function()
	local proto = build_prototype{
		scale = {0.5, 2},
		height = 1.5,
		slope = {10, 45, 5},
		yaw = 180,
		tilt = 90,
		sink = {0.1, 0.3},
		color = {surface = 0.5, tint = {{2, 1, 1}, {1, 1, 2}}},
		cluster = {scale = 4, amount = 0.25},
	}
	T(proto.scale_min)["=="](0.5)
	T(proto.scale_max)["=="](2)
	T(proto.height_min)["=="](1.5)
	T(proto.height_max)["=="](1.5)
	T(proto.slope_min)["~"](math.rad(10))
	T(proto.slope_max)["~"](math.rad(45))
	T(proto.slope_fade)["~"](math.rad(5))
	T(proto.yaw)["~"](math.pi)
	T(proto.tilt)["~"](math.pi / 2)
	T(proto.sink_max)["=="](0.3)
	T(proto.color_surface)["=="](0.5)
	T(proto.color_variation)["=="](0.1)
	T(proto.tint_a[1])["=="](2)
	T(proto.tint_b[3])["=="](2)
	T(proto.cluster_scale)["=="](4)
	T(proto.cluster_amount)["=="](0.25)
end)

T.Test("scatter set prototypes reject what they do not know", function()
	raises(function()
		build_prototype{densty = 3}
	end, "unknown prototype key densty")

	raises(
		function()
			build_prototype{color = {surfce = 1}}
		end,
		"unknown color key surfce"
	)

	raises(
		function()
			build_prototype{cluster = {size = 1}}
		end,
		"unknown cluster key size"
	)

	raises(function()
		build_prototype{scale = "big"}
	end, "scale is a number or")

	raises(function()
		build_prototype{density = 0}
	end, "density must be above zero")

	raises(
		function()
			ScatterSet.New{Name = "test_registry", Prototypes = {{density = 1}}}
		end,
		"has no model"
	)

	raises(
		function()
			ScatterSet.New{Name = "test_registry", Prototypes = {}}
		end,
		"has no prototypes"
	)

	raises(
		function()
			ScatterSet.New{Name = "test_registry", Prototyps = {}}
		end,
		"unknown scatter set key Prototyps"
	)
end)

T.Test("scatter sets in use have their prototypes indexed", function()
	local function model()
		return {}
	end

	local set_a = ScatterSet.New{Name = "test_a", Prototypes = {{model = model}, {model = model}}}
	local set_b = ScatterSet.New{Name = "test_b", Prototypes = {{model = model}}}
	local version = ScatterSet.version
	set_b:Use()
	T(ScatterSet.version)[">"](version)
	local protos = ScatterSet.GetPrototypes()
	local first_index = protos[#protos].index
	T(protos[#protos].name)["=="]("test_b.1")
	set_a:Use()
	protos = ScatterSet.GetPrototypes()

	for i, proto in ipairs(protos) do
		T(proto.index)["=="](i - 1)
	end

	T(protos[#protos - 2].name)["=="]("test_a.1")
	T(protos[#protos - 1].name)["=="]("test_a.2")
	T(first_index)["<="](protos[#protos].index)
	set_a:Remove()
	set_b:Remove()

	for _, proto in ipairs(ScatterSet.GetPrototypes()) do
		T(proto.name:find("test_", 1, true))["=="](nil)
	end
end)

T.Test("scatter set multipliers default to one and can be changed", function()
	local set = ScatterSet.New{
		Name = "test_multipliers",
		Prototypes = {{model = "unused.cgf"}},
		DistanceMultiplier = 2,
	}
	T(set:GetDensityMultiplier())["=="](1)
	T(set:GetDistanceMultiplier())["=="](2)
	T(set.protos[1].set)["=="](set)
	set:SetDensityMultiplier(3)
	T(set:GetDensityMultiplier())["=="](3)
	T(set:GetDistanceMultiplier())["=="](2)
	T(set.protos[1].density_multiplier)["=="](3)

	raises(
		function()
			ScatterSet.New{Name = "test_multipliers", Prototypes = {{model = "unused.cgf"}}, density = 2}
		end,
		"unknown scatter set key density"
	)
end)

T.Test("scatter prototypes take part of the set's distance multiplier by their response", function()
	local set = ScatterSet.New{
		Name = "test_response",
		Prototypes = {
			{model = "unused.cgf"},
			{model = "unused.cgf", distance_response = 0.1, density_response = 3},
		},
		DistanceMultiplier = 10,
		DensityMultiplier = 2,
	}
	T(set.protos[1].density_multiplier)["=="](2)
	T(set.protos[2].density_multiplier)["=="](4)
	T(set.protos[1].distance_multiplier)["=="](10)
	T(math.abs(set.protos[2].distance_multiplier - 1.9))["<"](1e-9)
	set:SetDistanceMultiplier(1)
	T(set.protos[1].distance_multiplier)["=="](1)
	T(set.protos[2].distance_multiplier)["=="](1)
end)

T.Test("scatter prototypes conform to the ground only when asked", function()
	T(build_prototype().conform)["=="](false)
	T(build_prototype{conform = true}.conform)["=="](true)
end)

T.Test("scatter set lods are normalized and get a companion prototype", function()
	local proto = build_prototype{lod = {distance = 40, fade = 0.2}}
	T(proto.lod_distance)["=="](40)
	T(proto.billboard_fade)["=="](0.2)
	T(proto.mid.parent)["=="](proto)
	T(proto.mid.state)["=="]("loading")
	T(build_prototype().mid)["=="](nil)

	raises(function()
		build_prototype{lod = {far = 1}}
	end, "unknown lod key far")

	raises(function()
		build_prototype{lod = {}}
	end, "needs a distance")

	raises(
		function()
			build_prototype{lod = {distance = 10}, placed = true}
		end,
		"cannot have a lod"
	)
end)

T.Test("scatter set billboards are normalized and need a path", function()
	local proto = build_prototype{billboard = true}
	T(proto.billboard_distance)["=="](150)
	T(proto.billboard_fade)["=="](0.15)
	proto = build_prototype{billboard = {distance = 80, fade = 0.3}}
	T(proto.billboard_distance)["=="](80)
	T(proto.billboard_fade)["=="](0.3)
	T(build_prototype().billboard_distance)["=="](0)

	raises(
		function()
			build_prototype{
				model = function()
					return {}
				end,
				billboard = true,
			}
		end,
		"model is not a path"
	)

	raises(
		function()
			build_prototype{billboard = {fade = 1}}
		end,
		"needs a distance and a fade"
	)
end)

T.Test("the builtin grass set is one object", function()
	local set = ScatterSet.GetGrass()
	T(set)["=="](ScatterSet.GetGrass())
	T(set:GetName())["=="]("grass")
	T(#set.protos)[">"](1)
end)

local function create_ground(material, tilt)
	local plane = Polygon3D.New()
	shapes.BuildPlane(plane, Vec3(0, 0, 0), Vec3(0, 1, 0), 10, 10, 1, 8, 8, Vec3(0, 0, -1))
	plane:BuildBoundingBox()
	plane:Upload()
	local ground = Entity.New{Name = "scatter_ground"}
	ground:AddComponent("transform")
	ground.transform:SetRotation(Quat():SetAngles(Deg3(0, 0, tilt or 0)))
	ground:AddComponent("visual")
	local primitive = Entity.New{Name = "scatter_ground_primitive", Parent = ground}
	primitive:AddComponent("transform")
	local visual_primitive = primitive:AddComponent("visual_primitive")
	visual_primitive:SetPolygon3D(plane)
	visual_primitive:SetMaterial(material)
	ground.visual:BuildAABB()
	ground.visual:SetUseOcclusionCulling(false)
	return ground
end

local cube_count = 0

local function create_cube(size, color, lod_level)
	local cube = Polygon3D.New()
	shapes.BuildCube(cube, size)
	local indices = {}

	for i = 1, #cube.Vertices do
		indices[i] = i
	end

	cube:Upload(indices)
	cube:SetLODLevel(lod_level or 0)
	return {mesh = cube, material = Material.New{ColorMultiplier = color}}
end

local function create_red_cubes(overrides)
	-- a cube of its own size, meshes with the same vertices are shared and a mesh of an earlier test may be on its way out
	cube_count = cube_count + 1
	local entries = {create_cube(0.25 + cube_count * 0.001, Color(1, 0, 0, 1))}

	if overrides and overrides.green_lod then
		entries[2] = create_cube(0.25 + cube_count * 0.001 + 0.0005, Color(0, 1, 0, 1), 1)
		overrides.green_lod = nil
	end

	local definition = {
		model = function()
			return entries
		end,
		density = 6,
		max_distance = 40,
		full_density_distance = 40,
		bvh = false,
	}

	for k, v in pairs(overrides or {}) do
		definition[k] = v
	end

	return ScatterSet.New{Name = "test_cubes_" .. cube_count, Prototypes = {definition}}
end

local function look_down()
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetNearZ(0.1)
	camera:SetFarZ(100)
	camera:SetPosition(Vec3(0, 6, 0))
	camera:SetRotation(Quat():SetAngles(Deg3(-90, 0, 0)))
end

local function sample_share(is_color)
	local found, total = 0, 0
	local image = gbuffer_layout.GetTexture("albedo"):Download()
	local size = render.GetRenderImageSize()

	for y = -8, 8 do
		for x = -8, 8 do
			local r, g = image:GetPixel(math.floor(size.x / 2) + x * 8, math.floor(size.y / 2) + y * 8)
			total = total + 1

			if is_color(r, g) then found = found + 1 end
		end
	end

	return found / total
end

local function draw_color_share(draw, set, tilt, is_color)
	look_down()
	local ground = create_ground(Material.New{ColorMultiplier = Color(1, 1, 1, 1), ScatterSet = set}, tilt)
	local ok, err = pcall(function()
		-- a test body gets 16 draws in all, and the first ones find the surface and load the set
		for _ = 1, 4 do
			draw()
		end
	end)
	local share = sample_share(is_color)
	ground:Remove()

	if not ok then error(err, 0) end

	return share
end

local function is_red(r, g)
	return r > 150 and g < 100
end

local function is_green(r, g)
	return g > 150 and r < 100
end

local function draw_red_share(draw, set, tilt)
	return draw_color_share(draw, set, tilt, is_red)
end

T.Test3D("Graphics render3d scatter grows a set on a surface", function(draw)
	local set = create_red_cubes()
	T(draw_red_share(draw, set))[">"](0.15)
	set:Remove()
end)

T.Test3D("Graphics render3d scatter follows its surface when it is hidden, shown and moved", function(draw)
	local set = create_red_cubes()
	look_down()
	local ground = create_ground(Material.New{ColorMultiplier = Color(1, 1, 1, 1), ScatterSet = set})
	local shares = {}
	local ok, err = pcall(function()
		for _ = 1, 4 do
			draw()
		end

		shares.grown = sample_share(is_red)
		ground.visual:SetVisible(false)

		for _ = 1, 3 do
			draw()
		end

		shares.hidden = sample_share(is_red)
		ground.visual:SetVisible(true)

		for _ = 1, 3 do
			draw()
		end

		shares.shown = sample_share(is_red)
		ground.transform:SetPosition(Vec3(40, 0, 0))

		for _ = 1, 3 do
			draw()
		end

		shares.moved = sample_share(is_red)
	end)
	ground:Remove()
	set:Remove()

	if not ok then error(err, 0) end

	T(shares.grown)[">"](0.15)
	T(shares.hidden)["=="](0)
	T(shares.shown)[">"](0.15)
	T(shares.moved)["=="](0)
end)

T.Test3D("Graphics render3d scatter swaps a model for its coarse lod past the lod distance", function(draw)
	local near = create_red_cubes{green_lod = true, lod = {distance = 1000}}
	T(draw_color_share(draw, near, 0, is_red))[">"](0.15)
	T(draw_color_share(draw, near, 0, is_green))["=="](0)
	near:Remove()
	local far = create_red_cubes{green_lod = true, lod = {distance = 1}}
	T(draw_color_share(draw, far, 0, is_green))[">"](0.15)
	T(draw_color_share(draw, far, 0, is_red))["<"](0.05)
	far:Remove()
end)

T.Test3D("Graphics render3d scatter keeps off slopes it is not set to grow on", function(draw)
	local set = create_red_cubes{slope = {0, 20, 0}}
	T(draw_red_share(draw, set, 0))[">"](0.15)
	T(draw_red_share(draw, set, 50))["=="](0)
	set:Remove()
end)

T.Test3D("Graphics render3d scatter conformed models stand on the slope under them, others upright", function(draw)
	if not render.GetDevice().ray_query_supported then return end

	local scene_draw = import("goluwa/render3d/scene/draw.lua")
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetPosition(Vec3(0, 6, 0))
	camera:SetRotation(Quat():SetAngles(Deg3(-90, 0, 0)))
	local tilt = 20

	local function lean(conform)
		local material = Material.New{ColorMultiplier = Color(1, 1, 1, 1)}
		local ground = create_ground(material, tilt)

		-- the ground must be in the ray traced scene before the bake measures it
		for _ = 1, 4 do
			draw()
		end

		local set = create_red_cubes{conform = conform}
		material:SetScatterSet(set)
		local ok, err = pcall(function()
			for _ = 1, 6 do
				draw()
			end
		end)
		local result = scene_draw.ReadBackCull(0)
		local smallest, count = 1, 0

		for _, entries in pairs(result.by_group) do
			for _, entry in ipairs(entries) do
				local w = entry.world
				local length = math.sqrt(w[2] * w[2] + w[6] * w[6] + w[10] * w[10])
				smallest = math.min(smallest, w[6] / length)
				count = count + 1
			end
		end

		ground:Remove()
		set:Remove()

		if not ok then error(err, 0) end

		T(count)[">"](0)
		return smallest
	end

	T(lean(false))[">"](0.999)
	T(math.abs(lean(true) - math.cos(math.rad(tilt))))["<"](0.02)
end)

local function place_red_cubes(grid, spacing)
	local set = create_red_cubes{placed = true}
	set:Use()
	local scatter = import("goluwa/render3d/scatter/scatter.lua")
	local count = grid * grid
	local matrices = ffi.new("float[?]", count * 16)
	local words = ffi.cast("uint32_t *", matrices)

	for i = 0, count - 1 do
		local at = i * 16
		matrices[at] = 1
		matrices[at + 5] = 1
		matrices[at + 10] = 1
		words[at + 7] = 0xFF808080
		matrices[at + 12] = (i % grid - (grid - 1) / 2) * spacing
		matrices[at + 14] = (math.floor(i / grid) - (grid - 1) / 2) * spacing
		matrices[at + 15] = 1
	end

	return set, scatter, scatter.AddPlacements(set.protos[1], matrices, count)
end

T.Test3D("Graphics render3d scatter draws the instances placed in a prototype", function(draw)
	local set, scatter, handle = place_red_cubes(5, 1)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetNearZ(0.1)
	camera:SetFarZ(100)
	camera:SetPosition(Vec3(0, 6, 0))
	camera:SetRotation(Quat():SetAngles(Deg3(-90, 0, 0)))

	for _ = 1, 6 do
		draw()
	end

	local total, uploaded, active = scatter.GetPlacedStatus()
	T(total)["=="](4)
	T(uploaded)["=="](4)
	T(active)["=="](4)
	local texture = gbuffer_layout.GetTexture("albedo")
	local size = render.GetRenderImageSize()
	local r, g = texture:GetPixel(math.floor(size.x / 2), math.floor(size.y / 2))
	T(r > 150 and g < 100)["=="](true)
	scatter.RemovePlacements(handle)
	set:Remove()
	T(scatter.GetPlacedStatus())["=="](0)
end)
