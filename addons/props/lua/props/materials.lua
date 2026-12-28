local Color = import("goluwa/structs/color.lua")
local props = import("lua/props/props.lua")
local projected_decals = import("goluwa/render3d/surfaces/projected_decals.lua")
local SURFACES = {
	plastic = "plastic",
	wood = "wood_furniture",
	metal = "metal",
	terrazzo = "concrete",
	weave = "wood_box",
}
local POROSITY = {plastic = 0.5, metal = 0.4, ceramic = 0.2, canvas = 0.8}
-- what shows where the surface chips: cement under render, rust under paint, raw wood, pale stressed plastic
local CHIP_COLOR = {
	default = Color(0.4, 0.4, 0.39, 1),
	plaster = Color(0.33, 0.33, 0.32, 1),
	metal = Color(0.33, 0.2, 0.12, 1),
	wood = Color(0.62, 0.5, 0.36, 1),
	plastic = Color(0.9, 0.9, 0.88, 1),
}
local CHIPPING = {plaster = 1, wood = 0.5, plastic = 0.05, terrazzo = 0.3}
-- rough mineral surfaces hold water and grow moss; glaze, paint and plastic barely do
local MOSS = {
	terrazzo = 0.9,
	paving = 0.8,
	concrete = 0.6,
	plaster = 0.6,
	wood = 0.5,
	asphalt = 0.35,
	ceramic = 0.35,
	weave = 0.2,
	canvas = 0.2,
}
local PAINTED_METAL = {MetallicMultiplier = 0, SpecularMultiplier = 0.5, Chipping = 0.8}

local function surface(kind, config, material)
	local settings = {
		SurfaceType = material.surface or SURFACES[kind],
		Porosity = POROSITY[kind] or 1,
		Grime = 1,
		ChipColor = CHIP_COLOR[kind] or CHIP_COLOR.default,
		Chipping = CHIPPING[kind] or 0,
		Moss = MOSS[kind] or 0,
		TextureCavity = 1,
	}

	for key, value in pairs(material.config) do
		settings[key] = value
	end

	props.AddMaterial(
		material.name,
		{
			textures = {
				albedo = {kind, config},
				normal = {kind, material.normal or config},
				roughness = {kind, config},
			},
			material = settings,
		}
	)
end

props.corrugations = {}

local function corrugated(kind, config, material, corrugation)
	surface(kind, config, material)
	local normal = table.copy(config)
	normal.waves = corrugation.tile / corrugation.wavelength
	normal.wave_slope = corrugation.depth * 2 * math.pi / corrugation.wavelength
	normal.wave_axis = corrugation.axis
	surface(
		kind,
		config,
		{
			name = material.name .. "_corrugated",
			config = material.config,
			surface = material.surface,
			normal = normal,
		}
	)
	props.corrugations[material.name] = corrugation
end

local PLAIN = {MetallicMultiplier = 0, SpecularMultiplier = 0.5}
local GROUND = {
	MetallicMultiplier = 0,
	SpecularMultiplier = 0.5,
}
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
	"plastic",
	{
		seed = 60,
		color = {0.42, 0.5, 0.86},
		roughness = 0.38,
		scuffs = 0.25,
		dirt = 0.2,
	},
	{name = "plastic_periwinkle", config = PLAIN}
)
surface(
	"plastic",
	{
		seed = 60,
		color = {0.42, 0.5, 0.86},
		roughness = 0.38,
		scuffs = 0.25,
		dirt = 0.2,
		emboss = 4,
	},
	{name = "plastic_periwinkle_embossed", config = PLAIN}
)
surface("weave", {seed = 61}, {name = "rattan_yellow", config = PLAIN})
surface(
	"weave",
	{seed = 62, twill = 1, color_stake = {0.78, 0.55, 0.2}},
	{name = "rattan_yellow_twill", config = PLAIN}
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
	{name = "metal_painted_green", config = PAINTED_METAL}
)
surface(
	"metal",
	{
		seed = 70,
		color = {0.04, 0.04, 0.04},
		brushed = 0,
		roughness = 0.45,
		scratches = 0.3,
		stains = 0.15,
	},
	{name = "metal_painted_black", config = PAINTED_METAL}
)
surface(
	"metal",
	{
		seed = 71,
		color = {0.86, 0.85, 0.82},
		brushed = 0,
		roughness = 0.6,
		scratches = 0.2,
		stains = 0.5,
	},
	{name = "paint_lighthouse_white", config = PAINTED_METAL}
)
surface(
	"metal",
	{
		seed = 72,
		color = {0.55, 0.07, 0.05},
		brushed = 0,
		roughness = 0.55,
		scratches = 0.25,
		stains = 0.4,
	},
	{name = "paint_lighthouse_red", config = PAINTED_METAL}
)
surface(
	"metal",
	{
		seed = 71,
		color = {0.035, 0.035, 0.037},
		brushed = 0,
		roughness = 0.78,
		scratches = 0.15,
		stains = 0.2,
	},
	{name = "metal_matte_black", config = PAINTED_METAL}
)

for name, color in pairs{
	metal_painted_red = {0.72, 0.08, 0.06},
	metal_painted_white = {0.88, 0.88, 0.86},
	metal_painted_teal = {0.1, 0.52, 0.5},
	metal_painted_blue = {0.14, 0.32, 0.6},
} do
	surface(
		"metal",
		{
			seed = 94,
			color = color,
			brushed = 0,
			roughness = 0.4,
			scratches = 0.4,
			stains = 0.25,
		},
		{name = name, config = PAINTED_METAL}
	)
end

surface(
	"plastic",
	{seed = 71, color = {0.03, 0.03, 0.03}, roughness = 0.35},
	{name = "plastic_black", config = PLAIN}
)
surface(
	"plastic",
	{seed = 72, color = {0.95, 0.4, 0.04}, roughness = 0.35, dirt = 0.15},
	{name = "plastic_orange", config = PLAIN}
)
surface(
	"plastic",
	{seed = 73, color = {0.58, 0.6, 0.62}, roughness = 0.28, dirt = 0.15},
	{name = "plastic_silver", config = PLAIN}
)
surface(
	"plastic",
	{seed = 74, color = {0.35, 0.18, 0.08}, roughness = 0.3, scuffs = 0.1},
	{name = "plastic_brown", config = PLAIN}
)
surface(
	"plastic",
	{
		seed = 87,
		color = {0.86, 0.85, 0.79},
		roughness = 0.5,
		scuffs = 0.3,
		dirt = 0.55,
	},
	{name = "plastic_meter", config = PLAIN}
)

for name, flyer in pairs{
	flyer_white = {seed = 88},
	flyer_orange = {seed = 89, color = {0.98, 0.55, 0.12}, color_accent = {0.75, 0.08, 0.05}},
	flyer_red = {
		seed = 90,
		color = {0.85, 0.12, 0.08},
		color_ink = {0.98, 0.9, 0.3},
		color_accent = {0.98, 0.85, 0.2},
	},
	flyer_yellow = {seed = 91, color = {0.98, 0.85, 0.15}, color_accent = {0.1, 0.25, 0.6}},
} do
	surface("flyer", flyer, {name = name, config = PLAIN, surface = "carpet"})
end

surface("foam", {seed = 85}, {name = "foam_white", config = PLAIN, surface = "plastic"})

for name, color in pairs{
	tape_yellow = {0.95, 0.72, 0.04},
	tape_orange = {0.95, 0.42, 0.04},
	tape_red = {0.78, 0.06, 0.05},
	tape_blue = {0.08, 0.28, 0.82},
	tape_green = {0.1, 0.58, 0.2},
} do
	surface(
		"tape",
		{seed = 86, color = color},
		{
			name = name,
			config = {
				MetallicMultiplier = 0,
				SpecularMultiplier = 0.6,
				Decal = true,
				Translucent = true,
				Dithered = true,
			},
			surface = "plastic",
		}
	)
end

do
	local FLAG = {
		MetallicMultiplier = 0,
		SpecularMultiplier = 0.3,
		DoubleSided = true,
		DiffuseTransmission = 0.35,
	}
	surface("flag", {seed = 80}, {name = "flag_vietnam", config = FLAG, surface = "carpet"})
	surface(
		"flag",
		{seed = 81, style = 1},
		{name = "flag_party", config = FLAG, surface = "carpet"}
	)
	local TALL = {aspect = 2 / 3, width = 512, height = 768}
	surface(
		"flag",
		table.merge({seed = 83}, TALL),
		{name = "flag_vietnam_tall", config = FLAG, surface = "carpet"}
	)
	surface(
		"flag",
		table.merge({seed = 84, style = 1}, TALL),
		{name = "flag_party_tall", config = FLAG, surface = "carpet"}
	)
	surface(
		"plastic",
		{seed = 82, color = {0.85, 0.84, 0.8}, roughness = 0.6, dirt = 0.3},
		{name = "rope_flags", config = FLAG, surface = "carpet"}
	)
end

do
	local GUARD = {
		MetallicMultiplier = 0,
		SpecularMultiplier = 0.5,
		Chipping = 0.8,
		AlphaTest = true,
		DoubleSided = true,
	}

	for _, guard in ipairs{
		{
			"fan_guard_weave_black",
			{
				seed = 75,
				style = 1,
				rings = 28,
				twist = 7,
				spokes = 12,
				spoke_curve = 1.2,
				hole = 0.17,
			},
		},
		{
			"fan_guard_back_black",
			{seed = 76, rings = 16, spokes = 12, spoke_curve = 0, hole = 0.3},
		},
		{
			"fan_guard_rings_black",
			{
				seed = 77,
				rings = 15,
				spokes = 12,
				spoke_curve = 1.4,
				wire = 0.01,
				spoke_wire = 0.012,
				hole = 0.22,
			},
		},
		{
			"fan_guard_back_rings_black",
			{
				seed = 78,
				rings = 13,
				spokes = 12,
				spoke_curve = 0,
				wire = 0.01,
				spoke_wire = 0.012,
				hole = 0.36,
			},
		},
		{
			"fan_guard_net_black",
			{
				seed = 79,
				style = 1,
				rings = 30,
				twist = 9,
				spokes = 6,
				spoke_curve = 1.8,
				wire = 0.006,
				hole = 0.17,
			},
		},
	} do
		surface("wire_guard", guard[2], {name = guard[1], config = GUARD, surface = "metal"})
	end
end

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

for name, canvas in pairs{
	canvas_white = {seed = 31, color = {0.82, 0.82, 0.8}, stains = 0.5},
	canvas_magenta = {seed = 36, color = {0.62, 0.16, 0.42}},
	canvas_rose = {seed = 37, color = {0.78, 0.36, 0.36}},
	canvas_olive = {seed = 38, color = {0.36, 0.38, 0.2}},
	canvas_dark_green = {seed = 39, color = {0.16, 0.26, 0.16}},
	canvas_red = {seed = 32, color = {0.68, 0.1, 0.08}},
	canvas_blue = {seed = 33, color = {0.1, 0.3, 0.62}},
	canvas_green = {seed = 34, color = {0.15, 0.45, 0.22}},
	canvas_yellow = {seed = 35, color = {0.9, 0.7, 0.15}},
} do
	surface(
		"canvas",
		canvas,
		{
			name = name,
			config = {
				MetallicMultiplier = 0,
				SpecularMultiplier = 0.3,
				DoubleSided = true,
				DiffuseTransmission = 0.35,
				TransmissionColor = Color(canvas.color[1], canvas.color[2], canvas.color[3], 1),
			},
			surface = "carpet",
		}
	)
end

surface(
	"terrazzo",
	{
		seed = 26,
		color = {0.58, 0.57, 0.54},
		color_chip = {0.5, 0.49, 0.46},
		color_chip2 = {0.68, 0.67, 0.64},
		color_chip3 = {0.35, 0.34, 0.32},
		chips = 0.35,
		small = 220,
		large = 90,
		roughness = 0.88,
		grime = 0.45,
	},
	{name = "concrete", config = GROUND}
)
surface(
	"terrazzo",
	{
		seed = 82,
		color = {0.66, 0.67, 0.68},
		color_chip = {0.32, 0.32, 0.33},
		color_chip2 = {0.55, 0.55, 0.55},
		color_chip3 = {0.88, 0.88, 0.87},
		color_grime = {0.42, 0.42, 0.4},
		chips = 0.55,
		chip_size = 0.8,
		small = 300,
		large = 110,
		roughness = 0.7,
		grime = 0.35,
	},
	{name = "granite_light", config = PLAIN, surface = "rock"}
)

for name, granite in pairs{
	granite_black = {
		seed = 110,
		color = {0.07, 0.07, 0.075},
		color_chip = {0.42, 0.42, 0.43},
		color_chip2 = {0.2, 0.2, 0.21},
		color_chip3 = {0.65, 0.64, 0.62},
		color_grime = {0.3, 0.29, 0.27},
		chips = 0.6,
		chip_size = 0.7,
		small = 340,
		large = 120,
		roughness = 0.25,
		grime = 0.3,
	},
	granite_pink = {
		seed = 111,
		color = {0.62, 0.46, 0.42},
		color_chip = {0.25, 0.2, 0.2},
		color_chip2 = {0.82, 0.74, 0.7},
		color_chip3 = {0.1, 0.1, 0.1},
		color_grime = {0.36, 0.32, 0.3},
		chips = 0.75,
		chip_size = 0.8,
		small = 320,
		large = 120,
		roughness = 0.3,
		grime = 0.3,
	},
} do
	surface("terrazzo", granite, {name = name, config = PLAIN, surface = "rock"})
end

surface(
	"paving",
	{
		seed = 112,
		style = 1,
		tiles = 4,
		mirror = false,
		color = {0.5, 0.14, 0.1},
		color_grout = {0.4, 0.3, 0.26},
		color_grime = {0.3, 0.24, 0.2},
		chips = 0,
		grout = 1,
		joint = 0.01,
		variation = 0.6,
		roughness = 0.22,
		grime = 0.2,
	},
	{name = "tile_red", config = PLAIN, surface = "tile"}
)
corrugated(
	"metal",
	{
		seed = 83,
		color = {0.78, 0.78, 0.76},
		brushed = 0.1,
		roughness = 0.45,
		scratches = 0.2,
		stains = 0.3,
	},
	{name = "shutter_metal", config = METAL},
	{tile = 0.5, wavelength = 0.5 / 7, depth = 0.008, axis = 1}
)
surface(
	"metal",
	{
		seed = 84,
		color = {0.5, 0.48, 0.45},
		brushed = 0,
		roughness = 0.75,
		scratches = 0.3,
		stains = 0.9,
		color_stain = {0.6, 0.32, 0.15},
	},
	{name = "metal_rusty", config = PLAIN}
)
surface(
	"metal",
	{
		seed = 85,
		color = {0.86, 0.87, 0.87},
		brushed = 0.2,
		roughness = 0.35,
		scratches = 0.15,
		stains = 0.15,
	},
	{name = "aluminium_white", config = PLAIN}
)

for name, strength in pairs{lamp_lens = 0, lamp_lens_lit = 40} do
	props.AddMaterial(
		name,
		{
			textures = {},
			material = {
				Color = Color(0.95, 0.88, 0.75, 1),
				Roughness = 0.15,
				MetallicMultiplier = 0,
				SpecularMultiplier = 1,
				AlbedoAlphaIsEmissive = strength > 0,
				EmissiveMultiplier = Color(1, 0.85, 0.62, strength),
				SurfaceType = "glass",
			},
		}
	)
end

props.AddMaterial(
	"glass_clear",
	{
		textures = {},
		material = {
			Color = Color(0.96, 0.98, 0.97, 1),
			Roughness = 0.02,
			MetallicMultiplier = 0,
			SpecularMultiplier = 1,
			Refraction = 1,
			IndexOfRefraction = 1.52,
			RefractionThickness = 0.004,
			SurfaceType = "glass",
		},
	}
)
props.AddMaterial(
	"glass_blue",
	{
		textures = {},
		material = {
			Color = Color(0.07, 0.15, 0.24, 1),
			Roughness = 0.04,
			MetallicMultiplier = 0,
			SpecularMultiplier = 1,
			SurfaceType = "glass",
		},
	}
)
props.AddMaterial(
	"glass_roof_blue",
	{
		textures = {},
		material = {
			Color = Color(0.1, 0.48, 0.95, 1),
			Roughness = 0.05,
			MetallicMultiplier = 0,
			SpecularMultiplier = 1,
			DoubleSided = true,
			Refraction = 1,
			IndexOfRefraction = 1.52,
			RefractionThickness = 0.006,
			SurfaceType = "glass",
		},
	}
)
props.AddMaterial(
	"glass_curtain",
	{
		textures = {},
		material = {
			Color = Color(0.1, 0.24, 0.21, 1),
			Roughness = 0.04,
			MetallicMultiplier = 0.25,
			SpecularMultiplier = 1,
			SurfaceType = "glass",
		},
	}
)
surface(
	"roof_tiles",
	{seed = 92},
	{name = "roof_tiles_red", config = PLAIN, surface = "pottery"}
)
surface(
	"metal",
	{
		seed = 93,
		color = {0.03, 0.03, 0.03},
		brushed = 0,
		roughness = 0.5,
		scratches = 0.4,
		stains = 0.3,
	},
	{name = "metal_iron_black", config = PAINTED_METAL}
)
props.AddMaterial(
	"glass_dark",
	{
		textures = {},
		material = {
			Color = Color(0.06, 0.08, 0.09, 1),
			Roughness = 0.05,
			MetallicMultiplier = 0,
			SpecularMultiplier = 1,
			SurfaceType = "glass",
		},
	}
)
surface(
	"plastic",
	{
		seed = 86,
		color = {0.035, 0.035, 0.035},
		roughness = 0.5,
		scuffs = 0.05,
		dirt = 0.15,
	},
	{
		name = "cable_black",
		config = {
			MetallicMultiplier = 0,
			SpecularMultiplier = 0.4,
			DetailBending = "leaves",
			BendDetailFrequency = 0.5,
			BendDetailBranchAmplitude = 0.25,
			BendDetailLeafAmplitude = 0,
			BendDetailPhase = 0.3,
		},
	}
)
surface(
	"metal",
	{
		seed = 80,
		color = {0.3, 0.31, 0.32},
		brushed = 0,
		roughness = 0.72,
		scratches = 0.25,
		stains = 0.4,
		color_stain = {0.3, 0.26, 0.22},
	},
	{name = "cast_iron", config = PLAIN}
)
surface(
	"terrazzo",
	{
		seed = 81,
		color = {0.24, 0.18, 0.13},
		color_chip = {0.42, 0.37, 0.32},
		color_chip2 = {0.32, 0.26, 0.2},
		color_chip3 = {0.15, 0.12, 0.09},
		color_grime = {0.3, 0.24, 0.17},
		chips = 0.6,
		small = 160,
		large = 50,
		roughness = 0.97,
		grime = 0.6,
	},
	{name = "soil", config = PLAIN, surface = "dirt"}
)
surface(
	"terrazzo",
	{
		seed = 27,
		color = {0.56, 0.57, 0.58},
		color_chip = {0.5, 0.51, 0.52},
		color_chip2 = {0.66, 0.66, 0.67},
		color_chip3 = {0.36, 0.36, 0.37},
		color_grime = {0.36, 0.37, 0.38},
		chips = 0.3,
		small = 240,
		large = 90,
		roughness = 0.82,
		grime = 0.5,
	},
	{name = "concrete_grey", config = GROUND}
)

for name, plaster in pairs{
	plaster_cream = {seed = 90, color = {0.86, 0.8, 0.62}},
	plaster_yellow = {seed = 91, color = {0.92, 0.75, 0.38}},
	plaster_white = {seed = 92, color = {0.88, 0.87, 0.84}, grime = 0.25},
	plaster_grey = {seed = 93, color = {0.68, 0.69, 0.68}, grime = 0.45},
	plaster_blue = {seed = 94, color = {0.6, 0.72, 0.8}},
	plaster_pink = {seed = 95, color = {0.86, 0.64, 0.58}},
	plaster_green = {seed = 96, color = {0.66, 0.79, 0.66}},
	plaster_ochre = {seed = 97, color = {0.8, 0.58, 0.3}},
	plaster_brown = {seed = 98, color = {0.42, 0.3, 0.24}, grime = 0.2},
	plaster_raw = {
		seed = 99,
		color = {0.56, 0.56, 0.54},
		color_grime = {0.3, 0.3, 0.29},
		patches = 1,
		grime = 0.7,
		mould = 0.3,
		cracks = 0.4,
		roughness = 0.92,
	},
	plaster_teal = {seed = 106, color = {0.32, 0.66, 0.6}},
	plaster_terracotta = {seed = 107, color = {0.74, 0.44, 0.28}},
	plaster_slate = {seed = 108, color = {0.38, 0.47, 0.58}},
	plaster_sky = {seed = 113, color = {0.68, 0.84, 0.92}},
	plaster_turquoise = {seed = 114, color = {0.16, 0.7, 0.66}},
	plaster_rose = {seed = 115, color = {0.88, 0.58, 0.72}},
	plaster_lilac = {seed = 116, color = {0.8, 0.64, 0.84}},
} do
	surface("plaster", plaster, {name = name, config = PLAIN, surface = "concrete"})
end

surface(
	"paving",
	{
		seed = 109,
		style = 1,
		tiles = 8,
		rows = 32,
		bond = 0.5,
		mirror = false,
		color = {0.6, 0.3, 0.19},
		color_grout = {0.74, 0.7, 0.62},
		color_grime = {0.36, 0.3, 0.26},
		chips = 0,
		grout = 1,
		joint = 0.07,
		variation = 2.5,
		roughness = 0.85,
		grime = 0.25,
	},
	{name = "cladding_brick", config = PLAIN, surface = "brick"}
)

for name, ceramic in pairs{
	ceramic_blue_white = {seed = 100},
	ceramic_celadon = {
		seed = 101,
		color = {0.55, 0.68, 0.58},
		color_paint = {0.3, 0.42, 0.34},
		paint = 0.6,
		bands = 2,
	},
	ceramic_brown = {
		seed = 102,
		color = {0.3, 0.16, 0.08},
		color_paint = {0.62, 0.42, 0.2},
		paint = 0.5,
		roughness = 0.18,
	},
	ceramic_cobalt = {
		seed = 103,
		color = {0.1, 0.2, 0.5},
		color_paint = {0.85, 0.85, 0.82},
		paint = 0.7,
		bands = 2,
	},
} do
	surface("ceramic", ceramic, {name = name, config = PLAIN, surface = "porcelain"})
end

for name, clay in pairs{
	terracotta = {
		seed = 104,
		color = {0.6, 0.31, 0.19},
		color_chip = {0.7, 0.42, 0.28},
		color_chip2 = {0.5, 0.24, 0.15},
		color_chip3 = {0.35, 0.18, 0.12},
		color_grime = {0.62, 0.6, 0.55},
		chips = 0.25,
		small = 260,
		large = 120,
		roughness = 0.9,
		grime = 0.35,
	},
	brick_clay = {
		seed = 106,
		color = {0.72, 0.37, 0.23},
		color_chip = {0.8, 0.5, 0.34},
		color_chip2 = {0.58, 0.28, 0.17},
		color_chip3 = {0.32, 0.16, 0.1},
		color_grime = {0.45, 0.4, 0.35},
		chips = 0.25,
		small = 260,
		large = 110,
		roughness = 0.9,
		grime = 0.3,
	},
	brick = {
		seed = 105,
		color = {0.52, 0.22, 0.15},
		color_chip = {0.62, 0.34, 0.24},
		color_chip2 = {0.4, 0.17, 0.12},
		color_chip3 = {0.25, 0.12, 0.09},
		color_grime = {0.4, 0.36, 0.32},
		chips = 0.4,
		small = 220,
		large = 90,
		roughness = 0.92,
		grime = 0.45,
	},
} do
	surface(
		"terrazzo",
		clay,
		{
			name = name,
			config = PLAIN,
			surface = name == "terracotta" and "pottery" or "brick",
		}
	)
end

local SHEET_CORRUGATION = {tile = 2, wavelength = 2 / 26, depth = 0.009, axis = 0}

for name, sheet in pairs{
	metal_sheet_red = {seed = 110, color = {0.55, 0.13, 0.1}},
	metal_sheet_blue = {seed = 111, color = {0.12, 0.28, 0.55}},
	metal_sheet_zinc = {seed = 112, color = {0.62, 0.64, 0.64}, brushed = 0.2, roughness = 0.45},
} do
	sheet.brushed = sheet.brushed or 0
	sheet.roughness = sheet.roughness or 0.55
	sheet.scratches = 0.3
	sheet.stains = 0.45
	sheet.color_stain = {0.42, 0.28, 0.18}
	corrugated(
		"metal",
		sheet,
		{
			name = name,
			config = {
				MetallicMultiplier = name == "metal_sheet_zinc" and 1 or 0,
				SpecularMultiplier = 0.5,
				DoubleSided = true,
				Chipping = name == "metal_sheet_zinc" and 0 or 0.8,
			},
		},
		SHEET_CORRUGATION
	)
end

props.paving = {}
props.paving_grid = {}
local TILE_SIZE = {paving_square_grey = 0.15, paving_bluestone = 0.6, paving_hex_grey = 0.25}

for name, paving in pairs{
	paving_fan_grey = {seed = 41},
	paving_fan_red = {seed = 42, color = {0.56, 0.27, 0.18}},
	paving_fan_orange = {seed = 43, color = {0.72, 0.38, 0.18}},
	paving_fan_yellow = {seed = 44, color = {0.74, 0.6, 0.3}},
	paving_circle_grey = {
		seed = 46,
		style = 2,
		color = {0.4, 0.4, 0.4},
		color_chip = {0.86, 0.85, 0.82},
		color_chip2 = {0.62, 0.6, 0.58},
		color_chip3 = {0.18, 0.18, 0.18},
		color_grime = {0.34, 0.34, 0.33},
		chips = 0.8,
		chip_size = 1.1,
		grid = 1 / 7,
	},
	paving_petal_green = {
		seed = 47,
		style = 3,
		tiles = 2,
		color = {0.17, 0.25, 0.19},
		color_chip = {0.84, 0.78, 0.76},
		color_grime = {0.33, 0.34, 0.32},
		color_chip2 = {0.58, 0.52, 0.52},
		color_chip3 = {0.12, 0.12, 0.12},
		chips = 0.7,
		chip_size = 1.35,
		small = 220,
		large = 70,
	},
	paving_arc_grey = {
		seed = 48,
		style = 4,
		tiles = 2,
		grid = 1 / 7,
		color = {0.6, 0.61, 0.62},
		color_chip = {0.9, 0.9, 0.9},
		color_grime = {0.36, 0.36, 0.36},
		color_chip2 = {0.42, 0.41, 0.4},
		color_chip3 = {0.15, 0.15, 0.15},
		chips = 0.85,
	},
	paving_octagon_dark = {
		seed = 49,
		style = 5,
		tiles = 2,
		color = {0.22, 0.22, 0.22},
		color_chip = {0.86, 0.85, 0.82},
		color_grime = {0.3, 0.3, 0.3},
		color_chip2 = {0.55, 0.54, 0.52},
		color_chip3 = {0.1, 0.1, 0.1},
		chips = 0.9,
		chip_size = 1.25,
	},
	paving_terracotta = {
		seed = 50,
		style = 1,
		tiles = 4,
		color = {0.74, 0.32, 0.15},
		color_grime = {0.4, 0.34, 0.3},
		chips = 0,
		grout = 1,
		joint = 0.008,
		variation = 2.5,
		roughness = 0.38,
		grime = 0.12,
	},
	paving_terracotta_red = {
		seed = 51,
		style = 1,
		tiles = 4,
		color = {0.56, 0.2, 0.13},
		color_grime = {0.36, 0.3, 0.28},
		chips = 0,
		grout = 1,
		joint = 0.006,
		variation = 0.8,
		roughness = 0.5,
		grime = 0.1,
	},
	paving_paver = {
		seed = 52,
		style = 6,
		color = {0.58, 0.56, 0.54},
		color_chip = {0.66, 0.64, 0.61},
		color_chip2 = {0.5, 0.48, 0.46},
		color_chip3 = {0.42, 0.4, 0.38},
		color_grout = {0.46, 0.43, 0.38},
		color_grime = {0.38, 0.37, 0.35},
		chips = 0.7,
		chip_size = 0.8,
		small = 400,
		large = 140,
		grout = 1,
		groove = 0.008,
		variation = 2,
		roughness = 0.95,
		grime = 0.45,
	},
	paving_bluestone = {
		seed = 53,
		style = 1,
		tiles = 4,
		rows = 6,
		bond = 0.5,
		color = {0.43, 0.46, 0.49},
		color_grout = {0.36, 0.37, 0.38},
		color_grime = {0.34, 0.35, 0.36},
		chips = 0,
		grout = 1,
		joint = 0.006,
		variation = 2.2,
		veins = 0.7,
		roughness = 0.7,
		grime = 0.3,
	},
	paving_hex_grey = {
		seed = 54,
		style = 7,
		tiles = 7,
		rows = 4,
		color = {0.42, 0.42, 0.41},
		color_chip = {0.55, 0.54, 0.52},
		color_chip2 = {0.32, 0.32, 0.31},
		color_chip3 = {0.66, 0.65, 0.62},
		color_grime = {0.3, 0.3, 0.28},
		chips = 0.6,
		chip_size = 0.9,
		small = 420,
		large = 150,
		groove = 0.0035,
		variation = 2.5,
		roughness = 0.92,
		grime = 0.5,
	},
	paving_square_grey = {
		seed = 45,
		style = 1,
		tiles = 8,
		color = {0.6, 0.6, 0.59},
		color_chip = {0.34, 0.33, 0.32},
		color_chip2 = {0.47, 0.46, 0.45},
		color_chip3 = {0.78, 0.77, 0.74},
		color_grime = {0.38, 0.37, 0.36},
		chips = 0.3,
		chip_size = 1.1,
		small = 300,
		large = 110,
		joint = 0.012,
		grime = 0.5,
		roughness = 0.75,
	},
} do
	surface("paving", paving, {name = name, config = GROUND, surface = "tile"})
	props.paving[name] = (paving.tiles or 2) * (TILE_SIZE[name] or 0.4)

	if paving.style == 1 then
		local rows = paving.rows or paving.tiles
		props.paving_grid[name] = {
			length = props.paving[name] / paving.tiles,
			width = props.paving[name] / rows,
			tiles = paving.tiles,
			rows = rows,
			bond = paving.bond or 0,
		}
	end
end

do
	-- cement grout in the joints between slabs and stones; the second layer is what it soils toward with age, dark dirt with moss in it
	local grout = {
		seed = 84,
		color = {0.46, 0.45, 0.42},
		color_chip = {0.58, 0.57, 0.54},
		color_chip2 = {0.38, 0.37, 0.35},
		color_chip3 = {0.25, 0.24, 0.22},
		color_grime = {0.3, 0.29, 0.26},
		chips = 0.5,
		small = 400,
		large = 120,
		roughness = 0.95,
		grime = 0.4,
	}
	local soiled = {
		seed = 85,
		color = {0.08, 0.085, 0.065},
		color_chip = {0.14, 0.18, 0.07},
		color_chip2 = {0.1, 0.11, 0.08},
		color_chip3 = {0.04, 0.045, 0.035},
		color_grime = {0.12, 0.14, 0.08},
		chips = 0.8,
		small = 500,
		large = 160,
		roughness = 0.95,
		grime = 0.4,
	}
	props.AddMaterial(
		"joint_fill",
		{
			textures = {
				albedo = {"terrazzo", grout},
				normal = {"terrazzo", grout},
				roughness = {"terrazzo", grout},
				albedo2 = {"terrazzo", soiled},
				normal2 = {"terrazzo", soiled},
				blend = {"terrazzo", grout},
			},
			material = {
				MetallicMultiplier = 0,
				SpecularMultiplier = 0.5,
				SurfaceType = "dirt",
				Grime = 1,
				Porosity = 1,
				Moss = 1,
				TextureCavity = 1,
			},
		}
	)
end

for name, asphalt in pairs{
	asphalt_fresh = {seed = 70, wear = 0.05, dust = 0.05, mottle = 0.3},
	asphalt_worn = {seed = 71, wear = 0.55, dust = 0.3},
	asphalt_ravelled = {seed = 72, wear = 0.95, dust = 0.55, mottle = 0.7},
	asphalt_patch = {seed = 73, color = {0.12, 0.12, 0.12}, wear = 0.15, dust = 0.1, mottle = 0.3},
} do
	surface("asphalt", asphalt, {name = name, config = GROUND, surface = "asphalt"})
	props.paving[name] = 2
	local dust = {}

	for key, value in pairs(asphalt) do
		dust[key] = value
	end

	dust.seed = asphalt.seed + 100
	dust.wear = 0.85
	dust.dust = 0.9
	dust.mottle = 0.8
	dust.color_dust = {0.5, 0.5, 0.48}
	dust.roughness = 0.95
	props.AddMaterial(
		name .. "_dusted",
		{
			textures = {
				albedo = {"asphalt", asphalt},
				normal = {"asphalt", asphalt},
				roughness = {"asphalt", asphalt},
				albedo2 = {"asphalt", dust},
				normal2 = {"asphalt", dust},
				blend = {"asphalt", asphalt},
			},
			material = {
				MetallicMultiplier = 0,
				SpecularMultiplier = 0.5,
				SurfaceType = "asphalt",
			},
		}
	)
end

do
	local road = {seed = 74}
	local dust = {
		seed = 174,
		wear = 0.7,
		dust = 0.9,
		color_dust = {0.6, 0.58, 0.54},
		roughness = 0.95,
	}
	surface("concrete", road, {name = "concrete_road", config = GROUND, surface = "concrete"})
	props.paving.concrete_road = 9
	props.AddMaterial(
		"concrete_road_dusted",
		{
			textures = {
				albedo = {"concrete", road},
				normal = {"concrete", road},
				roughness = {"concrete", road},
				albedo2 = {"concrete", dust},
				normal2 = {"concrete", dust},
				blend = {"concrete", road},
			},
			material = {
				MetallicMultiplier = 0,
				SpecularMultiplier = 0.5,
				SurfaceType = "concrete",
				Grime = 1,
				Moss = 0.6,
				TextureCavity = 1,
			},
		}
	)
end

do
	local TARPS = {
		blue = {seed = 120, color = {0.06, 0.3, 0.62}, back = "orange"},
		orange = {seed = 121, color = {0.9, 0.38, 0.06}, back = "blue"},
		silver = {seed = 122, color = {0.62, 0.64, 0.66}, back = "black"},
		black = {seed = 123, color = {0.05, 0.05, 0.05}, back = "silver"},
	}

	for name, tarp in pairs(TARPS) do
		local config = {
			seed = tarp.seed,
			color = tarp.color,
			fade = 0.15,
			stains = 0.3,
			roughness = 0.55,
		}
		local textures = {
			albedo = {"canvas", config},
			normal = {"canvas", config},
			roughness = {"canvas", config},
		}
		local settings = {
			MetallicMultiplier = 0,
			SpecularMultiplier = 0.6,
			SurfaceType = "plastic",
			Grime = 1,
			Porosity = 0.4,
			TextureCavity = 1,
			DoubleSided = true,
			DiffuseTransmission = 0.25,
			TransmissionColor = Color(tarp.color[1], tarp.color[2], tarp.color[3], 1),
		}
		props.AddMaterial("tarp_" .. name .. "_back", {textures = textures, material = settings})
		props.AddMaterial(
			"tarp_" .. name,
			{
				textures = textures,
				material = settings,
				back = "tarp_" .. tarp.back .. "_back",
			}
		)
	end
end

do
	local silt = {seed = 126}
	local worked = {
		seed = 127,
		color = {0.44, 0.38, 0.31},
		color_dark = {0.33, 0.28, 0.23},
		color_dry = {0.56, 0.5, 0.43},
		moisture = 0.6,
		clod_amount = 0.55,
		straw = 0.05,
	}
	surface("soil", silt, {name = "soil_garden", config = GROUND, surface = "dirt"})
	surface("soil", worked, {name = "soil_worked", config = GROUND, surface = "dirt"})
	props.AddMaterial(
		"soil_bed",
		{
			textures = {
				albedo = {"soil", silt},
				normal = {"soil", silt},
				roughness = {"soil", silt},
				albedo2 = {"soil", worked},
				normal2 = {"soil", worked},
				blend = {"soil", silt},
			},
			material = {
				MetallicMultiplier = 0,
				SpecularMultiplier = 0.5,
				SurfaceType = "dirt",
				Grime = 1,
				Moss = 0.3,
				TextureCavity = 1,
			},
		}
	)

	local function thatch(name, config)
		local straw = table.merge(
			table.copy(config),
			{
				color = {0.7, 0.6, 0.38},
				color_pale = {0.82, 0.74, 0.52},
				color_old = {0.56, 0.48, 0.34},
				color_straw = {0.8, 0.66, 0.36},
				straw = 0.5,
				green = 0.01,
			}
		)
		props.AddMaterial(
			name,
			{
				textures = {
					albedo = {"thatch", config},
					normal = {"thatch", config},
					roughness = {"thatch", config},
					albedo2 = {"thatch", straw},
					normal2 = {"thatch", straw},
					blend = {"thatch", config},
				},
				material = {
					MetallicMultiplier = 0,
					SpecularMultiplier = 0.5,
					SurfaceType = "dirt",
					Grime = 1,
					TextureCavity = 1,
				},
			}
		)
	end

	thatch("thatch_dead", {seed = 129})
	thatch(
		"thatch_under",
		{
			seed = 130,
			color = {0.5, 0.44, 0.3},
			color_pale = {0.66, 0.6, 0.42},
			color_old = {0.36, 0.31, 0.23},
			color_straw = {0.72, 0.6, 0.32},
			green = 0.22,
			gaps = 0.35,
		}
	)
	props.paving.thatch_dead = 1
	props.paving.thatch_under = 1

	for _, name in ipairs{"soil_garden", "soil_worked", "soil_bed"} do
		props.paving[name] = 1
	end
end

surface(
	"plastic",
	{
		seed = 124,
		color = {0.05, 0.3, 0.12},
		roughness = 0.45,
		scuffs = 0.25,
		dirt = 0.35,
	},
	{name = "plastic_green", config = PLAIN}
)
surface(
	"wood",
	{
		seed = 125,
		rings = 6,
		color_early = {0.74, 0.62, 0.38},
		color_late = {0.6, 0.48, 0.28},
		knots = 0,
		roughness = 0.5,
	},
	{name = "wood_bamboo", config = PLAIN}
)

do
	local function bleach(color, amount, lift)
		local lum = color[1] * 0.3 + color[2] * 0.59 + color[3] * 0.11
		local out = {}

		for i = 1, 3 do
			out[i] = math.min(color[i] + (lum * lift - color[i]) * amount, 1)
		end

		return out
	end

	local function get(config, defaults, key)
		if config[key] == nil then return defaults[key] end

		return config[key]
	end

	props.AddAging("canvas", function(config, age, defaults)
		config.color = bleach(get(config, defaults, "color"), age * 0.6, 1.3)
		config.fade = math.max(get(config, defaults, "fade"), age)
		return config
	end)

	props.AddAging("foam", function(config, age, defaults)
		config.dirt = get(config, defaults, "dirt") + age * 0.7
		config.yellow = math.max(get(config, defaults, "yellow"), age * 0.6)
		return config
	end)

	props.AddAging("tape", function(config, age, defaults)
		config.color = bleach(get(config, defaults, "color"), age * 0.3, 1.1)
		config.roughness = get(config, defaults, "roughness") + age * 0.3
		config.wrinkles = get(config, defaults, "wrinkles") + age * 0.6
		return config
	end)

	props.AddAging("plastic", function(config, age, defaults)
		config.color = bleach(get(config, defaults, "color"), age * 0.35, 1.2)
		config.scuffs = get(config, defaults, "scuffs") + age * 0.5
		config.roughness = get(config, defaults, "roughness") + age * 0.2
		return config
	end)

	props.AddAging("metal", function(config, age, defaults)
		config.scratches = get(config, defaults, "scratches") + age * 0.5
		config.stains = get(config, defaults, "stains") + age * 0.3
		config.roughness = get(config, defaults, "roughness") + age * 0.25
		return config
	end)

	props.AddAging("wood", function(config, age, defaults)
		config.grey = math.max(get(config, defaults, "grey"), age * 0.8)
		config.roughness = get(config, defaults, "roughness") + age * 0.15
		return config
	end)

	props.AddAging("asphalt", function(config, age, defaults)
		config.wear = math.min(get(config, defaults, "wear") + age * 0.4, 1)
		config.dust = get(config, defaults, "dust") + age * 0.35
		return config
	end)

	props.AddAging("paving", function(config, age, defaults)
		config.color = bleach(get(config, defaults, "color"), age * 0.4, 1.1)
		config.grime = get(config, defaults, "grime") + age * 0.6
		config.roughness = get(config, defaults, "roughness") + age * 0.2
		return config
	end)

	props.AddAging("plaster", function(config, age, defaults)
		config.color = bleach(get(config, defaults, "color"), age * 0.3, 1.05)
		config.cracks = get(config, defaults, "cracks") + age * 0.4
		return config
	end)

	props.AddAging("ceramic", function(config, age, defaults)
		config.roughness = get(config, defaults, "roughness") + age * 0.2
		return config
	end)

	props.AddAging("concrete", function(config, age, defaults)
		config.cracks = get(config, defaults, "cracks") + age * 0.4
		config.stains = get(config, defaults, "stains") + age * 0.3
		config.wear = math.min(get(config, defaults, "wear") + age * 0.4, 1)
		config.spall = get(config, defaults, "spall") + age * 0.4
		return config
	end)

	props.AddAging("terrazzo", function(config, age, defaults)
		config.roughness = get(config, defaults, "roughness") + age * 0.15
		return config
	end)
end

local function plain(name, material)
	props.AddMaterial(name, {textures = {}, material = material})
end

plain(
	"studio_black_fabric",
	{
		Color = Color(0.02, 0.02, 0.022, 1),
		Roughness = 0.85,
		Metallic = 0,
		DoubleSided = true,
	}
)
plain(
	"studio_reflector",
	{
		Color = Color(0.85, 0.85, 0.86, 1),
		Roughness = 0.35,
		Metallic = 1,
		DoubleSided = true,
	}
)
-- glows by the alpha of its EmissiveMultiplier times EMISSIVE_REFERENCE_LUMINANCE, dark until that is set
plain(
	"studio_diffuser",
	{
		Color = Color(0.8, 0.8, 0.8, 1),
		Roughness = 0.9,
		Metallic = 0,
		AlbedoAlphaIsEmissive = true,
		EmissiveMultiplier = Color(1, 1, 1, 0),
	}
)
-- 18% gray, a prefab gives it its color
plain(
	"studio_paper",
	{
		Color = Color(0.18, 0.18, 0.18, 1),
		Roughness = 0.95,
		Metallic = 0,
		DoubleSided = true,
	}
)
plain(
	"studio_white_fabric",
	{
		Color = Color(0.8, 0.8, 0.8, 1),
		Roughness = 0.9,
		Metallic = 0,
		DoubleSided = true,
	}
)
plain("studio_object", {Color = Color(0.7, 0.7, 0.7, 1), Roughness = 0.4, Metallic = 0})
plain(
	"studio_glass",
	{
		Color = Color(0.95, 0.97, 0.96, 1),
		Roughness = 0.02,
		Metallic = 0,
		Refraction = 1,
		IndexOfRefraction = 1.52,
		RefractionThickness = 0.004,
	}
)
surface(
	"plaster",
	{
		seed = 131,
		color = {0.9, 0.9, 0.9},
		color_grime = {0.4, 0.4, 0.4},
		patches = 1,
		grime = 0.6,
		mould = 0,
		cracks = 0,
		roughness = 0.95,
	},
	{
		name = "studio_mottled",
		config = {DoubleSided = true, Grime = 0, Moss = 0, Chipping = 0},
	}
)
return props.materials
