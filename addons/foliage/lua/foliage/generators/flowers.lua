local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local grass = import("lua/foliage/grass.lua")
local cos, sin, rad, sqrt, max, pi = math.cos, math.sin, math.rad, math.sqrt, math.max, math.pi
local UP = Vec3(0, 1, 0)

local function add_head(mesh, center, up, radius, cup, tile, atlas, phase, stiffness)
	local side = trees.perpendicular(up)
	local other = up:GetCross(side)
	local first = mesh:GetVertexCount()
	local u0 = tile / atlas
	local rings, segments = 2, 12
	mesh:SetColor(0, phase, stiffness)
	mesh:Vertex(center.x, center.y, center.z, up.x, up.y, up.z, u0 + 0.5 / atlas, 0.5)

	for ring = 1, rings do
		local r = ring / rings

		for segment = 0, segments - 1 do
			local angle = segment / segments * pi * 2
			local x, y = cos(angle) * r, sin(angle) * r
			local p = center + (side * x + other * y) * radius + up * (cup * r * r * radius)
			local normal = (up - (side * x + other * y) * (cup * 1.2)):GetNormalized()
			mesh:SetColor(r * 0.6, phase, trees.StiffnessAlong(stiffness, p - center, grass.FLEX))
			mesh:Vertex(
				p.x,
				p.y,
				p.z,
				normal.x,
				normal.y,
				normal.z,
				u0 + (x * 0.5 + 0.5) / atlas,
				y * 0.5 + 0.5
			)
		end
	end

	for segment = 0, segments - 1 do
		local next_segment = (segment + 1) % segments
		mesh:Triangle(first, first + 1 + segment, first + 1 + next_segment)

		for ring = 1, rings - 1 do
			local a = first + 1 + (ring - 1) * segments
			local b = a + segments
			mesh:Quad(a + segment, b + segment, b + next_segment, a + next_segment)
		end
	end
end

local function build(config, rng)
	local stems = MeshBuilder.New()
	local heads = MeshBuilder.New()
	local leaves = MeshBuilder.New()
	local flower_rng = rng:Fork("flowers")
	local count = flower_rng:Int(config.count[1], config.count[2])
	local tallest = 0

	for _ = 1, count do
		local angle = flower_rng:Next() * pi * 2
		local root = Vec3(cos(angle), 0, sin(angle)) * (
				sqrt(flower_rng:Next()) * config.radius
			) - UP * 0.02
		local height = flower_rng:Pick(config.height)
		local lean = rad(flower_rng:Range(0, config.lean))
		local yaw = flower_rng:Next() * pi * 2
		local dir = Vec3(sin(lean) * cos(yaw), cos(lean), sin(lean) * sin(yaw))
		local phase = flower_rng:Next()
		tallest = max(tallest, height)
		local points = trees.Grow(
			flower_rng,
			root,
			dir,
			height,
			config.stem_radius,
			{taper = 0.3, curve = 0, noise = 6},
			5
		)

		trees.AddTube(
			stems,
			points,
			4,
			0.3,
			phase,
			function(point)
				return trees.Stiffness(point.reach, grass.FLEX)
			end,
			false
		)

		local top = points[#points]
		local held = trees.Stiffness(top.reach, grass.FLEX)
		local tile = flower_rng:Int(0, config.atlas - 1)
		heads:SetChain(unpack(trees.Chain(points)))

		if config.spike then
			grass.AddCrossedCards(
				heads,
				top.pos - top.dir * (config.head_size[2] * 0.3),
				top.dir,
				flower_rng:Pick(config.head_size),
				0.5,
				tile,
				config.atlas,
				phase,
				held,
				flower_rng
			)
		else
			local tilt = rad(flower_rng:Range(0, config.head_tilt))
			local head_up = top.dir:GetRotated(trees.perpendicular(top.dir), tilt)
			add_head(
				heads,
				top.pos,
				head_up,
				flower_rng:Pick(config.head_size),
				config.cup,
				tile,
				config.atlas,
				phase,
				held
			)
		end

		heads:ClearChain()
	end

	local leaf_rng = rng:Fork("leaves")

	for _ = 1, config.leaves do
		local angle = leaf_rng:Next() * pi * 2
		local root = Vec3(cos(angle), 0, sin(angle)) * (
				leaf_rng:Next() * config.radius * 0.8
			) - UP * 0.01
		local facing = Vec3(cos(angle + (leaf_rng:Next() - 0.5)), 0, sin(angle + (leaf_rng:Next() - 0.5)))
		grass.AddBlade(
			leaves,
			root,
			facing,
			leaf_rng:Pick(config.leaf_length),
			leaf_rng:Pick(config.leaf_width),
			0.9,
			0.5,
			0.3,
			4,
			0,
			0.25,
			leaf_rng:Next()
		)
	end

	local parts = {
		{
			mesh = stems:Build{bend_height = tallest, name = "foliage_flower_stems"},
			material = foliage.GetMaterial("plant_stem"),
		},
		{
			mesh = heads:Build{bend_height = tallest, name = "foliage_flower_heads"},
			material = foliage.GetMaterial(config.material),
		},
	}

	if not leaves:IsEmpty() then
		parts[3] = {
			mesh = leaves:Build{bend_height = tallest, name = "foliage_flower_leaves"},
			material = foliage.GetMaterial("plant_stem"),
		}
	end

	return parts
end

local FLOWER_DEFAULTS = {
	count = {4, 7},
	radius = 0.15,
	height = {0.25, 0.45},
	lean = 15,
	stem_radius = 0.003,
	head_size = {0.032, 0.045},
	head_tilt = 30,
	cup = 0.35,
	spike = false,
	atlas = 2,
	leaves = 8,
	leaf_length = {0.08, 0.16},
	leaf_width = {0.012, 0.02},
	material = "flower_daisy",
}

local function flower(name, overrides)
	local defaults = {}

	for key, value in pairs(FLOWER_DEFAULTS) do
		defaults[key] = value
	end

	for key, value in pairs(overrides) do
		defaults[key] = value
	end

	foliage.AddGenerator(name, {category = "plants", defaults = defaults, build = build})
end

flower("daisies", {material = "flower_daisy"})
flower(
	"poppies",
	{
		count = {3, 5},
		height = {0.35, 0.6},
		head_size = {0.04, 0.055},
		cup = 0.6,
		material = "flower_poppy",
		leaves = 6,
		leaf_width = {0.015, 0.025},
	}
)
flower(
	"cornflowers",
	{
		count = {4, 8},
		height = {0.35, 0.6},
		head_size = {0.03, 0.04},
		cup = 0.2,
		material = "flower_cornflower",
		leaves = 5,
		leaf_width = {0.006, 0.01},
		leaf_length = {0.12, 0.22},
	}
)
flower(
	"buttercups",
	{
		count = {5, 9},
		height = {0.2, 0.4},
		head_size = {0.02, 0.028},
		cup = 0.9,
		stem_radius = 0.002,
		material = "flower_buttercup",
		leaves = 10,
		leaf_length = {0.06, 0.1},
		leaf_width = {0.015, 0.025},
	}
)
flower(
	"lupines",
	{
		count = {3, 6},
		height = {0.35, 0.55},
		head_size = {0.3, 0.42},
		stem_radius = 0.005,
		spike = true,
		material = "flower_lupine",
		leaves = 12,
		leaf_length = {0.15, 0.25},
		leaf_width = {0.015, 0.025},
		radius = 0.2,
	}
)

for _, name in ipairs{"daisies", "poppies", "cornflowers", "buttercups", "lupines"} do
	foliage.AddPreset("plants", name .. "_a", name, {seed = 1})
	foliage.AddPreset("plants", name .. "_b", name, {seed = 2})
end
