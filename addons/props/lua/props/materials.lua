local props = import("lua/props/props.lua")
local SURFACES = {
	plastic = "plastic",
	wood = "wood_furniture",
	metal = "metal",
	terrazzo = "concrete",
}

local function surface(kind, config, material)
	local settings = {SurfaceType = material.surface or SURFACES[kind]}

	for key, value in pairs(material.config) do
		settings[key] = value
	end

	props.AddMaterial(
		material.name,
		{
			textures = {
				albedo = {kind, config},
				normal = {kind, config},
				roughness = {kind, config},
			},
			material = settings,
		}
	)
end

local PLAIN = {MetallicMultiplier = 0, SpecularMultiplier = 0.5}
local METAL = {MetallicMultiplier = 1}
surface(
	"plastic",
	{seed = 1, color = {0.72, 0.07, 0.05}},
	{name = "plastic_red", config = PLAIN}
)
surface(
	"plastic",
	{seed = 2, color = {0.05, 0.22, 0.6}},
	{name = "plastic_blue", config = PLAIN}
)
surface(
	"plastic",
	{seed = 3, color = {0.86, 0.85, 0.8}, scuffs = 0.15, dirt = 0.45},
	{name = "plastic_white", config = PLAIN}
)
surface("wood", {seed = 4}, {name = "wood_varnished", config = PLAIN})
surface(
	"wood",
	{seed = 5, grey = 0.85, knots = 0.35, rings = 18, roughness = 0.75},
	{name = "wood_weathered", config = PLAIN}
)
surface("metal", {seed = 6}, {name = "metal_steel", config = METAL})
surface(
	"metal",
	{
		seed = 8,
		color = {0.75, 0.75, 0.74},
		brushed = 0.35,
		roughness = 0.12,
		scratches = 0.3,
		stains = 0.08,
	},
	{name = "metal_polished", config = METAL}
)
surface(
	"metal",
	{
		seed = 10,
		color = {0.75, 0.75, 0.74},
		brushed = 0.2,
		roughness = 0.16,
		scratches = 0.25,
		stains = 0.08,
		knurl = 66,
		bump = 0.006,
		width = 1024,
		height = 1024,
	},
	{name = "metal_knurled", config = METAL}
)
surface(
	"plastic",
	{
		seed = 9,
		color = {0.03, 0.03, 0.03},
		roughness = 0.85,
		scuffs = 0.1,
		dirt = 0.4,
	},
	{name = "rubber_black", config = PLAIN, surface = "rubber"}
)
surface(
	"metal",
	{
		seed = 7,
		color = {0.2, 0.36, 0.26},
		brushed = 0,
		roughness = 0.5,
		scratches = 0.6,
		stains = 0.35,
	},
	{name = "metal_painted_green", config = PLAIN}
)

for name, terrazzo in pairs{
	terrazzo_red = {seed = 21, color = {0.56, 0.17, 0.12}},
	terrazzo_yellow = {seed = 22, color = {0.86, 0.66, 0.2}},
	terrazzo_green = {seed = 23, color = {0.12, 0.4, 0.33}},
	terrazzo_white = {
		seed = 24,
		color = {0.86, 0.85, 0.8},
		color_chip = {0.65, 0.64, 0.62},
		color_chip2 = {0.95, 0.94, 0.9},
		chips = 0.4,
	},
	terrazzo_grey = {
		seed = 25,
		color = {0.62, 0.62, 0.62},
		chips = 0.5,
		roughness = 0.55,
		grime = 0.4,
	},
} do
	surface("terrazzo", terrazzo, {name = name, config = PLAIN})
end

return props.materials
