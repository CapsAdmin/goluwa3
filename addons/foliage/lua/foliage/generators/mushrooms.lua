local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local cos, sin, rad, sqrt, max, pi = math.cos, math.sin, math.rad, math.sqrt, math.max, math.pi

local function build(config, rng)
	local caps = MeshBuilder.New()
	local under = MeshBuilder.New()
	local mushroom_rng = rng:Fork("mushrooms")
	local count = mushroom_rng:Int(config.count[1], config.count[2])
	local sides = 14

	for i = 1, count do
		local angle = mushroom_rng:Next() * pi * 2
		local root = i == 1 and
			Vec3(0, -0.01, 0) or
			Vec3(cos(angle), -0.01, sin(angle)) * (
				sqrt(mushroom_rng:Next()) * config.spread
			)
		local scale = i == 1 and 1 or mushroom_rng:Range(0.45, 0.9)
		local radius = mushroom_rng:Pick(config.cap_radius) * scale
		local height = mushroom_rng:Pick(config.height) * scale
		local lean = rad(mushroom_rng:Range(0, 12))
		local yaw = mushroom_rng:Next() * pi * 2
		local up = Vec3(sin(lean) * cos(yaw), cos(lean), sin(lean) * sin(yaw))
		local stem_radius = radius * config.stem
		local top = root + up * height
		local stem = {}

		for k = 0, 3 do
			local t = k / 3
			stem[k + 1] = {
				pos = root + up * (height * t),
				dir = up,
				radius = stem_radius * (1.25 - 0.25 * t),
				t = t,
			}
		end

		trees.AddTube(under, stem, 8, 0.1, 0, function()
			return 1
		end, false)

		local side = trees.perpendicular(up)
		local other = up:GetCross(side)
		local rings = 6
		local first = caps:GetVertexCount()
		local under_first = under:GetVertexCount()

		for ring = 0, rings do
			local t = ring / rings
			local out = sin(t * pi * 0.5) * radius
			local rise = cos(t * pi * 0.5) * radius * config.dome - radius * 0.1 * t * t

			for s = 0, sides do
				local a = s / sides * pi * 2
				local dir = side * cos(a) + other * sin(a)
				local p = top + dir * out + up * rise
				local normal = (
					dir * sin(t * pi * 0.5) / max(config.dome, 0.2) + up * cos(t * pi * 0.5)
				):GetNormalized()
				caps:SetColor(0, 0, 1)
				caps:Vertex(p.x, p.y, p.z, normal.x, normal.y, normal.z, s / sides, t)
			end
		end

		for ring = 0, rings - 1 do
			for s = 0, sides - 1 do
				local a = first + ring * (sides + 1) + s
				local b = a + sides + 1
				caps:Quad(a, b, b + 1, a + 1)
			end
		end

		for k = 0, 1 do
			for s = 0, sides do
				local a = s / sides * pi * 2
				local dir = side * cos(a) + other * sin(a)
				local out = k == 0 and stem_radius or radius
				local p = top + dir * out - up * (k == 0 and 0 or radius * 0.1)
				under:SetColor(0, 0, 1)
				under:Vertex(p.x, p.y, p.z, -up.x, -up.y, -up.z, s / sides, k)
			end
		end

		for s = 0, sides - 1 do
			local a = under_first + s
			local b = a + sides + 1
			under:Quad(a, a + 1, b + 1, b)
		end
	end

	return {
		{
			mesh = caps:Build{name = "foliage_mushroom_caps"},
			material = foliage.GetMaterial(config.material),
		},
		{
			mesh = under:Build{name = "foliage_mushroom_stems"},
			material = foliage.GetMaterial("mushroom_stem"),
		},
	}
end

foliage.AddGenerator("mushrooms", {category = "plants", defaults = {
		count = {1, 3},
		spread = 0.15,
		cap_radius = {0.05, 0.08},
		height = {0.08, 0.13},
		dome = 0.7,
		stem = 0.22,
		material = "mushroom_amanita",
	}, build = build})
foliage.AddPreset("plants", "fly_agaric_a", "mushrooms", {seed = 1})
foliage.AddPreset("plants", "fly_agaric_b", "mushrooms", {seed = 2, count = {2, 4}})
foliage.AddPreset(
	"plants",
	"boletes_a",
	"mushrooms",
	{
		seed = 3,
		material = "mushroom_bolete",
		dome = 0.55,
		stem = 0.35,
		cap_radius = {0.06, 0.09},
		height = {0.07, 0.1},
	}
)
foliage.AddPreset(
	"plants",
	"boletes_b",
	"mushrooms",
	{
		seed = 4,
		material = "mushroom_bolete",
		dome = 0.55,
		stem = 0.35,
		count = {3, 5},
		cap_radius = {0.04, 0.07},
		height = {0.05, 0.08},
	}
)
