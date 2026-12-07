local Color = import("goluwa/structs/color.lua")
local foliage = import("lua/foliage/foliage.lua")
local add = foliage.AddMaterial
local BARK = {
	MetallicMultiplier = 0,
	SpecularMultiplier = 0.6,
	Bending = 1,
	DetailBending = "leaves",
	BendDetailFrequency = 1,
}
local SMALL = {
	Bending = 3,
	DetailBending = "grass",
	BendDetailBranchAmplitude = 0.03,
	BendDetailLeafAmplitude = 0.05,
	BendDetailPhase = 1,
	BendDetailFrequency = 3,
}
local STONE = {MetallicMultiplier = 0, SpecularMultiplier = 0.7}

local function leaves(extra)
	local out = {
		MetallicMultiplier = 0,
		SpecularMultiplier = 0.6,
		AlphaTest = true,
		DoubleSided = true,
		BentNormals = true,
		DiffuseTransmission = 0.45,
		TransmissionColor = Color(0.85, 1.1, 0.45, 1),
		TransmissionScattering = 0.6,
		Bending = 1,
		DetailBending = "leaves",
		BendDetailPhase = 1,
		BendDetailFrequency = 1,
	}

	for key, value in pairs(extra or {}) do
		out[key] = value
	end

	return out
end

local function merge(a, b)
	local out = {}

	for key, value in pairs(a) do
		out[key] = value
	end

	for key, value in pairs(b) do
		out[key] = value
	end

	return out
end

local function whitewashed(definition, paint)
	local config = definition.textures.albedo[2]
	local layer = merge(merge(config, {whitewash = true}), paint)
	local out = {textures = {}, material = definition.material}

	for channel, texture in pairs(definition.textures) do
		out.textures[channel] = texture
	end

	out.textures.albedo2 = {"bark", layer}
	out.textures.normal2 = {"bark", layer}
	out.textures.blend = {"bark", layer}
	return out
end

local function bark(config)
	return {
		textures = {
			albedo = {"bark", config},
			normal = {"bark", config},
			roughness = {"bark", config},
		},
		material = BARK,
	}
end

do
	local oak = bark{
		seed = 11,
		style = 6,
		plates_u = 34,
		plates_v = 7,
		warp = 0.8,
		crack_width = 0.25,
		color_crack = {0.08, 0.08, 0.075},
		color_bark = {0.24, 0.24, 0.23},
		color_ridge = {0.52, 0.52, 0.5},
		color_spot = {0.62, 0.62, 0.58},
		lichen = 0.3,
		color_lichen = {0.42, 0.47, 0.3},
		roughness = 0.85,
		bump = 0.02,
	}
	add("oak_bark", oak)
	add("oak_bark_whitewash", whitewashed(oak, {whitewash_relief = 0.6}))
end

add(
	"pine_bark",
	bark{
		seed = 12,
		style = 1,
		plates_u = 6,
		plates_v = 3,
		color_crack = {0.08, 0.05, 0.04},
		color_bark = {0.45, 0.24, 0.13},
		color_ridge = {0.44, 0.38, 0.33},
		lichen = 0.1,
	}
)

do
	local birch = bark{
		seed = 13,
		style = 2,
		color_bark = {0.86, 0.85, 0.8},
		color_ridge = {0.82, 0.72, 0.64},
		color_crack = {0.08, 0.07, 0.07},
		lichen = 0,
		roughness = 0.7,
	}
	local young = {
		seed = 24,
		style = 5,
		rings = 6,
		dots = 70,
		spots = 0,
		color_bark = {0.3, 0.17, 0.12},
		color_ridge = {0.4, 0.24, 0.17},
		color_crack = {0.62, 0.55, 0.48},
		lichen = 0,
		roughness = 0.55,
	}
	birch.textures.albedo2 = {"bark", young}
	birch.textures.normal2 = {"bark", young}
	add("birch_bark", birch)
end

add(
	"palm_bark",
	bark{
		seed = 14,
		style = 3,
		rings = 16,
		color_crack = {0.16, 0.13, 0.1},
		color_bark = {0.42, 0.37, 0.3},
		color_ridge = {0.55, 0.51, 0.45},
		lichen = 0,
	}
)
add(
	"ravenala_bark",
	bark{
		seed = 66,
		style = 3,
		rings = 24,
		color_crack = {0.25, 0.24, 0.22},
		color_bark = {0.5, 0.49, 0.46},
		color_ridge = {0.62, 0.61, 0.58},
		lichen = 0.1,
	}
)
add(
	"willow_bark",
	bark{
		seed = 15,
		style = 0,
		plates_u = 12,
		plates_v = 3,
		crack_width = 0.28,
		color_crack = {0.1, 0.09, 0.08},
		color_bark = {0.33, 0.31, 0.27},
		color_ridge = {0.45, 0.43, 0.39},
	}
)
add(
	"dead_bark",
	bark{
		seed = 16,
		style = 0,
		plates_u = 10,
		plates_v = 2,
		crack_width = 0.12,
		color_crack = {0.18, 0.16, 0.14},
		color_bark = {0.52, 0.5, 0.47},
		color_ridge = {0.66, 0.64, 0.6},
		lichen = 0.45,
		color_lichen = {0.55, 0.62, 0.45},
	}
)

do
	local bend = merge(
		BARK,
		{
			BendDetailFrequency = 0.6,
			BendDetailBranchAmplitude = 0.3,
			BendDetailLeafAmplitude = 0,
			BendDetailPhase = 0.3,
		}
	)
	local trunk = bark{
		seed = 18,
		style = 5,
		rings = 10,
		color_bark = {0.4, 0.37, 0.33},
		color_ridge = {0.5, 0.47, 0.42},
		color_crack = {0.22, 0.19, 0.16},
		lichen = 0.15,
		color_lichen = {0.4, 0.46, 0.34},
		dots = 120,
		spots = 0.3,
		color_spot = {0.5, 0.53, 0.48},
		roughness = 0.75,
	}
	trunk.material = bend
	add("banyan_bark", trunk)
	add(
		"banyan_bark_whitewash",
		whitewashed(trunk, {whitewash_relief = 2, whitewash_keep = 0.7})
	)
	local root = bark{
		seed = 19,
		style = 5,
		rings = 20,
		dots = 120,
		spots = 0.15,
		color_bark = {0.32, 0.28, 0.24},
		color_ridge = {0.4, 0.36, 0.31},
		color_crack = {0.19, 0.16, 0.13},
		lichen = 0,
		roughness = 0.85,
	}
	root.material = merge(bend, {DetailBending = "threads"})
	add("banyan_root", root)
	local fuzz = {seed = 32}
	add(
		"banyan_fuzz",
		{
			textures = {
				albedo = {"root_fuzz", fuzz},
				normal = {"root_fuzz", fuzz},
				roughness = {"root_fuzz", fuzz},
			},
			material = merge(root.material, {AlphaTest = true, DoubleSided = true, SpecularMultiplier = 0.4}),
		}
	)
end

do
	local trunk = bark{
		seed = 33,
		style = 1,
		plates_u = 18,
		plates_v = 3,
		warp = 0.7,
		crack_width = 0.24,
		color_crack = {0.06, 0.05, 0.04},
		color_bark = {0.2, 0.17, 0.14},
		color_ridge = {0.33, 0.3, 0.27},
		lichen = 0.25,
		color_lichen = {0.5, 0.53, 0.46},
		spots = 0.35,
		color_spot = {0.58, 0.58, 0.54},
		roughness = 0.82,
	}
	add("barringtonia_bark", trunk)
	add("barringtonia_bark_whitewash", whitewashed(trunk, {whitewash_relief = 1}))
end

do
	local shape = {
		seed = 34,
		leaf_count = 7,
		leaf_length = 0.4,
		leaf_width = 0.42,
		widest = 0.68,
		shape_base = 1.1,
		shape_tip = 0.45,
		teeth = 26,
		serration = 0.035,
		leaf_angle = 0.85,
		leaf_angle_variation = 0.2,
		cluster = 0.35,
		petiole = 0.012,
		twig_length = 0.45,
		twig_width = 0.01,
		twig_bend = 0.12,
		curl = 0.04,
		dome = 0.45,
		veins = 10,
		vein_slope = 1.0,
		vein_width = 0.03,
		roughness = 0.38,
	}
	add(
		"barringtonia_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						shape,
						{
							color_dark = {0.05, 0.15, 0.03},
							color_light = {0.15, 0.3, 0.06},
							color_vein = {0.35, 0.45, 0.16},
							color_twig = {0.34, 0.27, 0.2},
							variation = 0,
						}
					),
				},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
				transmission = {"leaves", shape},
			},
			material = leaves{DiffuseTransmission = 0.35},
			back = "barringtonia_leaves_back",
		}
	)
	local underside = merge(
		shape,
		{
			underside = 1,
			color_underside = {0.3, 0.42, 0.18},
			color_underside_vein = {0.52, 0.58, 0.32},
			underside_roughness = 0.7,
		}
	)
	add(
		"barringtonia_leaves_back",
		{
			textures = {
				albedo = {"leaves", merge(underside, {color_twig = {0.34, 0.27, 0.2}})},
				normal = {"leaves", underside},
				roughness = {"leaves", underside},
				transmission = {"leaves", underside},
			},
			material = leaves{DiffuseTransmission = 0.35},
		}
	)
	local thread = leaves{DetailBending = "threads", BentNormals = false, DiffuseTransmission = 0.4}

	for name, config in pairs{
		barringtonia_raceme = {seed = 35},
		barringtonia_raceme_bloom = {seed = 36, flowers = 0.55, fruits = 0.2},
	} do
		add(
			name,
			{
				textures = {
					albedo = {"raceme", config},
					normal = {"raceme", config},
					roughness = {"raceme", config},
					transmission = {"raceme", config},
				},
				material = thread,
			}
		)
	end

	local litter = {seed = 37, density = 0.8}
	add(
		"barringtonia_litter",
		{
			textures = {
				albedo = {"flower_litter", litter},
				normal = {"flower_litter", litter},
				roughness = {"flower_litter", litter},
			},
			material = {MetallicMultiplier = 0, SpecularMultiplier = 0.5, AlphaTest = true},
		}
	)
end

do
	local trunk = bark{
		seed = 43,
		style = 5,
		rings = 12,
		dots = 90,
		spots = 0.25,
		color_bark = {0.36, 0.33, 0.29},
		color_ridge = {0.45, 0.42, 0.37},
		color_crack = {0.18, 0.16, 0.13},
		lichen = 0.2,
		color_lichen = {0.48, 0.5, 0.42},
		color_spot = {0.52, 0.52, 0.48},
		roughness = 0.8,
	}
	add("peltophorum_bark", trunk)
	add("peltophorum_bark_whitewash", whitewashed(trunk, {whitewash_relief = 0.8}))
	local shape = {seed = 40}
	add(
		"peltophorum_leaves",
		{
			textures = {
				albedo = {"bipinnate", shape},
				normal = {"bipinnate", shape},
				roughness = {"bipinnate", shape},
				transmission = {"bipinnate", shape},
			},
			material = leaves{DiffuseTransmission = 0.4},
		}
	)
	local panicle = {seed = 41}
	add(
		"peltophorum_flowers",
		{
			textures = {
				albedo = {"panicle", panicle},
				normal = {"panicle", panicle},
				roughness = {"panicle", panicle},
				transmission = {"panicle", panicle},
			},
			material = leaves{DiffuseTransmission = 0.5, TransmissionColor = Color(1.1, 0.9, 0.3, 1)},
		}
	)
	local litter = {
		seed = 42,
		petals = 5,
		stamens = 0,
		density = 0.6,
		color_fresh = {0.95, 0.72, 0.04},
		color_faded = {0.88, 0.7, 0.25},
		color_old = {0.5, 0.33, 0.1},
	}
	add(
		"peltophorum_litter",
		{
			textures = {
				albedo = {"flower_litter", litter},
				normal = {"flower_litter", litter},
				roughness = {"flower_litter", litter},
			},
			material = {MetallicMultiplier = 0, SpecularMultiplier = 0.5, AlphaTest = true},
		}
	)
end

do
	local trunk = bark{
		seed = 46,
		style = 0,
		plates_u = 16,
		plates_v = 3,
		warp = 0.5,
		crack_width = 0.18,
		color_crack = {0.12, 0.1, 0.08},
		color_bark = {0.36, 0.33, 0.3},
		color_ridge = {0.5, 0.48, 0.44},
		lichen = 0.3,
		color_lichen = {0.5, 0.53, 0.42},
		roughness = 0.85,
		bump = 0.015,
	}
	add("dalbergia_bark", trunk)
	add("dalbergia_bark_whitewash", whitewashed(trunk, {whitewash_relief = 0.7}))
	local shape = {seed = 47}
	add(
		"dalbergia_leaves",
		{
			textures = {
				albedo = {"pinnate", shape},
				normal = {"pinnate", shape},
				roughness = {"pinnate", shape},
				transmission = {"pinnate", shape},
			},
			material = leaves{DiffuseTransmission = 0.45},
		}
	)
end

do
	add(
		"creeper_stem",
		bark{
			seed = 48,
			style = 0,
			plates_u = 8,
			plates_v = 4,
			color_crack = {0.16, 0.12, 0.08},
			color_bark = {0.34, 0.27, 0.18},
			color_ridge = {0.44, 0.37, 0.26},
			lichen = 0,
			roughness = 0.8,
			bump = 0.01,
		}
	)
	local shape = {
		seed = 49,
		leaf_count = 5,
		leaf_length = 0.34,
		leaf_width = 0.36,
		leaf_angle = 0.95,
		leaf_angle_variation = 0.25,
		shape_base = 0.75,
		shape_tip = 1.1,
		veins = 5,
		vein_depth = 0.5,
		dome = 0.5,
		petiole = 0.03,
		twig_length = 0.7,
		twig_bend = 0.3,
		curl = 0.15,
		color_dark = {0.08, 0.2, 0.04},
		color_light = {0.22, 0.4, 0.08},
		color_vein = {0.28, 0.42, 0.12},
		color_twig = {0.3, 0.25, 0.14},
		roughness = 0.42,
	}
	add(
		"creeper_leaves",
		{
			textures = {
				albedo = {"leaves", shape},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
				transmission = {"leaves", shape},
			},
			material = leaves{Bending = 0, DiffuseTransmission = 0.4},
		}
	)
	local flower = {
		seed = 50,
		branches = 7,
		branch_length = 0.36,
		node_spacing = 0.05,
		flower_radius = 0.05,
		bud_radius = 0.02,
		bloom = 0.8,
		color_stem = {0.3, 0.24, 0.1},
		color_bud = {0.85, 0.35, 0.05},
		color_petal = {0.98, 0.42, 0.04},
		color_petal_edge = {1, 0.6, 0.15},
		color_center = {0.85, 0.25, 0.02},
	}
	add(
		"creeper_flowers",
		{
			textures = {
				albedo = {"panicle", flower},
				normal = {"panicle", flower},
				roughness = {"panicle", flower},
				transmission = {"panicle", flower},
			},
			material = leaves{
				Bending = 0,
				DiffuseTransmission = 0.5,
				TransmissionColor = Color(1.1, 0.6, 0.2, 1),
			},
		}
	)
end

do
	local trunk = bark{
		seed = 53,
		style = 5,
		rings = 14,
		dots = 140,
		spots = 0.2,
		color_bark = {0.5, 0.46, 0.4},
		color_ridge = {0.58, 0.54, 0.47},
		color_crack = {0.3, 0.26, 0.21},
		lichen = 0.15,
		color_lichen = {0.52, 0.55, 0.46},
		color_spot = {0.62, 0.6, 0.55},
		roughness = 0.78,
	}
	add("delonix_bark", trunk)
	add("delonix_bark_whitewash", whitewashed(trunk, {whitewash_relief = 0.8}))
	local shape = {
		seed = 50,
		leaves = 3,
		leaf_length = 0.85,
		pinnae = 12,
		pinna_length = 0.2,
		pinnule_spacing = 0.008,
		pinnule_length = 0.018,
		pinnule_width = 0.0065,
		pinna_angle = 1.25,
		color_dark = {0.13, 0.3, 0.05},
		color_light = {0.28, 0.48, 0.09},
	}
	add(
		"delonix_leaves",
		{
			textures = {
				albedo = {"bipinnate", shape},
				normal = {"bipinnate", shape},
				roughness = {"bipinnate", shape},
				transmission = {"bipinnate", shape},
			},
			material = leaves{DiffuseTransmission = 0.5},
		}
	)
	local flowers = {
		seed = 51,
		branches = 6,
		branch_length = 0.3,
		node_spacing = 0.05,
		flower_radius = 0.07,
		bloom = 0.85,
		bud_radius = 0.016,
		color_petal = {0.72, 0.035, 0.015},
		color_petal_edge = {0.85, 0.09, 0.03},
		color_center = {0.45, 0.03, 0.02},
		standard = 0.6,
		color_standard = {0.95, 0.72, 0.35},
		stamens = 8,
		color_bud = {0.32, 0.3, 0.12},
		color_stem = {0.3, 0.22, 0.1},
	}
	add(
		"delonix_flowers",
		{
			textures = {
				albedo = {"panicle", flowers},
				normal = {"panicle", flowers},
				roughness = {"panicle", flowers},
				transmission = {"panicle", flowers},
			},
			material = leaves{DiffuseTransmission = 0.5, TransmissionColor = Color(1.2, 0.35, 0.15, 1)},
		}
	)
	local pods = {seed = 52}
	add(
		"delonix_pods",
		{
			textures = {
				albedo = {"pod", pods},
				normal = {"pod", pods},
				roughness = {"pod", pods},
			},
			material = leaves{DetailBending = "threads", BentNormals = false, DiffuseTransmission = 0},
		}
	)
	local litter = {
		seed = 54,
		petals = 5,
		stamens = 0,
		density = 0.7,
		flower_radius = 0.022,
		color_fresh = {0.82, 0.08, 0.03},
		color_faded = {0.9, 0.35, 0.15},
		color_old = {0.4, 0.1, 0.05},
	}
	add(
		"delonix_litter",
		{
			textures = {
				albedo = {"flower_litter", litter},
				normal = {"flower_litter", litter},
				roughness = {"flower_litter", litter},
			},
			material = {MetallicMultiplier = 0, SpecularMultiplier = 0.5, AlphaTest = true},
		}
	)
end

add(
	"twig_bark",
	bark{
		seed = 17,
		style = 4,
		color_bark = {0.3, 0.24, 0.18},
		color_ridge = {0.4, 0.33, 0.25},
		color_crack = {0.15, 0.11, 0.08},
		lichen = 0,
	}
)

do
	local shape = {
		seed = 21,
		lobes = 4,
		lobe_depth = 0.7,
		lobe_sharpness = 2.2,
		lobe_stagger = 0.5,
		auricle = 0.12,
		shape_base = 1.3,
		shape_tip = 0.55,
		leaf_width = 0.46,
		leaf_count = 5,
		leaf_length = 0.5,
		leaf_angle = 1.05,
		leaf_angle_variation = 0.15,
		petiole = 0.015,
		twig_length = 0.3,
		cluster = 0.12,
		veins = 5,
		vein_depth = 0.4,
		dome = 0.7,
		variation = 0.03,
		brightness_variation = 0.14,
		roughness = 0.72,
	}
	add(
		"oak_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						shape,
						{
							color_dark = {0.13, 0.22, 0.05},
							color_light = {0.3, 0.42, 0.1},
							color_vein = {0.3, 0.4, 0.14},
						}
					),
				},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
				transmission = {"leaves", shape},
			},
			material = leaves(),
		}
	)
end

do
	local shape = {
		seed = 22,
		leaf_count = 9,
		leaf_length = 0.26,
		leaf_width = 0.88,
		widest = 0.33,
		shape_base = 0.75,
		shape_tip = 0.85,
		teeth = 11,
		serration = 0.1,
		petiole = 0.085,
		twig_width = 0.007,
		leaf_angle = 0.7,
		leaf_angle_variation = 0.15,
		twig_bend = 0.15,
		curl = 0.04,
		veins = 6,
		vein_slope = 1.0,
		catkins = 2,
		catkin_length = 0.34,
		catkin_width = 0.02,
		twig_length = 0.6,
	}
	add(
		"birch_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						shape,
						{
							color_dark = {0.26, 0.42, 0.1},
							color_light = {0.5, 0.64, 0.18},
							color_twig = {0.45, 0.2, 0.14},
							color_catkin = {0.55, 0.58, 0.28},
							variation = 0.1,
						}
					),
				},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
				transmission = {"leaves", shape},
			},
			material = leaves{TransmissionColor = Color(0.9, 1.1, 0.4, 1), DiffuseTransmission = 0.5},
		}
	)
end

do
	local shape = {
		seed = 23,
		leaf_count = 14,
		leaf_length = 0.3,
		leaf_width = 0.17,
		shape_base = 0.5,
		shape_tip = 1.2,
		leaf_angle = 0.35,
		leaf_angle_variation = 0.15,
		twig_length = 1,
		twig_width = 0.006,
		twig_bend = 0.08,
		petiole = 0.01,
		veins = 0,
		curl = 0.25,
	}
	add(
		"willow_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						shape,
						{
							color_dark = {0.2, 0.32, 0.1},
							color_light = {0.4, 0.5, 0.2},
							color_twig = {0.45, 0.38, 0.18},
							color_vein = {0.55, 0.6, 0.35},
							variation = 0.1,
						}
					),
				},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
				transmission = {"leaves", shape},
			},
			material = leaves{TransmissionColor = Color(0.9, 1.1, 0.5, 1)},
		}
	)
end

add(
	"pine_needles",
	{
		textures = {
			albedo = {"needles", {seed = 24}},
			normal = {"needles", {seed = 24}},
			roughness = {"needles", {seed = 24}},
		},
		material = leaves{
			DiffuseTransmission = 0.25,
			TransmissionColor = Color(0.8, 1.1, 0.6, 1),
			TransmissionScattering = 0.4,
		},
	}
)

do
	local function maps(kind, config, transmission)
		return {
			albedo = {kind, config},
			normal = {kind, config},
			roughness = {kind, config},
			transmission = transmission and {kind, config} or nil,
		}
	end

	local SHEATH = leaves{DiffuseTransmission = 0.12, BentNormals = false}
	add(
		"banana_stem",
		{
			textures = maps(
				"banana_sheath",
				{
					seed = 41,
					blotch = -0.4,
					rust = 0.1,
					pale = 0.5,
					color_base = {0.5, 0.53, 0.22},
				}
			),
			material = BARK,
		}
	)
	add(
		"banana_sheath",
		{textures = maps("banana_sheath", {seed = 42}, true), material = SHEATH}
	)
	add(
		"banana_sheath_dry",
		{
			textures = maps("banana_sheath", {seed = 43, dry = 1}, true),
			material = leaves{
				DiffuseTransmission = 0.3,
				BentNormals = false,
				TransmissionColor = Color(1.1, 0.95, 0.7, 1),
			},
		}
	)
	local GREEN = leaves{
		DiffuseTransmission = 0.4,
		TransmissionColor = Color(0.7, 1.2, 0.3, 1),
		BentNormals = false,
	}
	local YELLOW = leaves{
		DiffuseTransmission = 0.38,
		TransmissionColor = Color(1, 1.05, 0.5, 1),
		BentNormals = false,
	}
	local DRY = leaves{
		DiffuseTransmission = 0.25,
		TransmissionColor = Color(1.1, 0.95, 0.6, 1),
		BentNormals = false,
	}

	for _, variant in ipairs{
		{
			"banana_leaf_fresh",
			{seed = 47, color_leaf = {0.47, 0.54, 0.2}, color_light = {0.58, 0.63, 0.3}},
			GREEN,
		},
		{"banana_leaf", {seed = 44}, GREEN},
		{
			"banana_leaf_deep",
			{seed = 48, color_leaf = {0.33, 0.4, 0.13}, color_light = {0.42, 0.48, 0.18}},
			GREEN,
		},
		{"banana_leaf_old_light", {seed = 49, yellowing = 0.25, margin = 0.04}, YELLOW},
		{"banana_leaf_old", {seed = 45, yellowing = 0.45, margin = 0.08}, YELLOW},
		{"banana_leaf_old_heavy", {seed = 50, yellowing = 0.85, margin = 0.18}, YELLOW},
		{"banana_leaf_dry", {seed = 46, dry = 1}, DRY},
		{
			"banana_leaf_dry_dark",
			{
				seed = 51,
				dry = 1,
				color_dry = {0.42, 0.34, 0.22},
				color_dry_dark = {0.24, 0.18, 0.11},
			},
			DRY,
		},
	} do
		add(variant[1], {textures = maps("banana_leaf", variant[2], true), material = variant[3]})
	end

	local DONG = {
		seed = 61,
		color_leaf = {0.3, 0.48, 0.16},
		color_light = {0.42, 0.6, 0.26},
		color_streak = {0.4, 0.58, 0.25},
		color_midrib = {0.66, 0.74, 0.46},
		pleats = 90,
		vein_slant = 0.35,
		roughness = 0.35,
		bump = 0.0008,
	}
	add(
		"dong_stalk",
		{
			textures = maps(
				"banana_sheath",
				{
					seed = 62,
					blotch = -0.6,
					rust = 0,
					pale = 0.35,
					color_base = {0.5, 0.64, 0.3},
					roughness = 0.4,
				}
			),
			material = BARK,
		}
	)
	add(
		"ravenala_stalk",
		{
			textures = maps(
				"banana_sheath",
				{
					seed = 65,
					blotch = -0.5,
					rust = 0.05,
					pale = 0.6,
					color_base = {0.7, 0.7, 0.32},
					color_pale = {0.8, 0.76, 0.42},
					roughness = 0.4,
				}
			),
			material = BARK,
		}
	)
	local GREENS = merge(
		DONG,
		{
			seed = 66,
			color_leaf = {0.22, 0.42, 0.1},
			color_light = {0.38, 0.58, 0.18},
			color_streak = {0.34, 0.52, 0.16},
			color_midrib = {0.82, 0.88, 0.62},
			pleats = 24,
			vein_slant = 0.8,
			roughness = 0.45,
		}
	)
	add("greens_leaf", {textures = maps("banana_leaf", GREENS, true), material = GREEN})
	add(
		"greens_leaf_old",
		{
			textures = maps("banana_leaf", merge(GREENS, {seed = 67, yellowing = 0.7, margin = 0.08}), true),
			material = YELLOW,
		}
	)
	add(
		"greens_stalk",
		{
			textures = maps(
				"banana_sheath",
				{
					seed = 68,
					blotch = -0.6,
					rust = 0,
					pale = 0.6,
					color_base = {0.66, 0.78, 0.46},
					roughness = 0.4,
				}
			),
			material = BARK,
		}
	)
	add("dong_leaf", {textures = maps("banana_leaf", DONG, true), material = GREEN})
	add(
		"dong_leaf_old",
		{
			textures = maps("banana_leaf", merge(DONG, {seed = 63, yellowing = 0.6, margin = 0.06}), true),
			material = YELLOW,
		}
	)
	add(
		"dong_leaf_dry",
		{
			textures = maps("banana_leaf", merge(DONG, {seed = 64, dry = 1}), true),
			material = DRY,
		}
	)
end

do
	local shape = {
		frond_width = 0.32,
		leaflets = 120,
		leaflet_length = 0.15,
		leaflet_width = 0.005,
		leaflet_slope = 0.35,
		droop = 0.15,
		base_gap = 0.14,
		rachis_width = 0.006,
		roughness = 0.3,
	}
	local green = merge(
		shape,
		{
			seed = 71,
			color_dark = {0.08, 0.2, 0.05},
			color_light = {0.22, 0.38, 0.1},
			color_rachis = {0.4, 0.42, 0.2},
			tip_dry = 0.05,
		}
	)
	local old = merge(
		shape,
		{
			seed = 72,
			color_dark = {0.16, 0.24, 0.06},
			color_light = {0.36, 0.42, 0.14},
			color_tip = {0.62, 0.38, 0.14},
			color_rachis = {0.42, 0.4, 0.22},
			tip_dry = 0.45,
		}
	)
	local dry = merge(
		shape,
		{
			seed = 73,
			color_dark = {0.32, 0.22, 0.12},
			color_light = {0.52, 0.4, 0.22},
			color_tip = {0.45, 0.32, 0.18},
			color_rachis = {0.45, 0.36, 0.22},
			tip_dry = 0.8,
			leaflet_width = 0.004,
		}
	)

	for _, entry in ipairs{
		{
			"cycad_frond",
			green,
			leaves{DiffuseTransmission = 0.3, SpecularMultiplier = 0.9},
		},
		{
			"cycad_frond_old",
			old,
			leaves{DiffuseTransmission = 0.3, TransmissionColor = Color(1, 1.05, 0.5, 1)},
		},
		{
			"cycad_frond_dry",
			dry,
			leaves{DiffuseTransmission = 0.15, TransmissionColor = Color(1.1, 0.95, 0.6, 1)},
		},
	} do
		add(
			entry[1],
			{
				textures = {
					albedo = {"frond", entry[2]},
					normal = {"frond", entry[2]},
					roughness = {"frond", entry[2]},
				},
				material = entry[3],
			}
		)
	end
end

add(
	"cycad_bark",
	bark{
		seed = 74,
		style = 1,
		plates_u = 20,
		plates_v = 28,
		warp = 0.5,
		crack_width = 0.38,
		color_crack = {0.07, 0.06, 0.05},
		color_bark = {0.26, 0.23, 0.19},
		color_ridge = {0.44, 0.4, 0.34},
		lichen = 0.15,
		roughness = 0.9,
		bump = 0.03,
	}
)
add(
	"cycad_wool",
	{
		textures = {
			albedo = {
				"banana_sheath",
				{
					seed = 75,
					dry = 1,
					color_dry = {0.45, 0.3, 0.17},
					color_dry_dark = {0.22, 0.13, 0.07},
					color_pale = {0.55, 0.42, 0.28},
				},
			},
			normal = {"banana_sheath", {seed = 75, dry = 1, bump = 0.006}},
			roughness = {"banana_sheath", {seed = 75, dry = 1}},
		},
		material = BARK,
	}
)
add(
	"palm_frond",
	{
		textures = {
			albedo = {"frond", {seed = 25}},
			normal = {"frond", {seed = 25}},
			roughness = {"frond", {seed = 25}},
		},
		material = leaves{DiffuseTransmission = 0.4},
	}
)
add(
	"palm_frond_dry",
	{
		textures = {
			albedo = {
				"frond",
				{
					seed = 26,
					color_dark = {0.35, 0.26, 0.14},
					color_light = {0.55, 0.43, 0.25},
					color_rachis = {0.5, 0.42, 0.28},
					color_tip = {0.4, 0.3, 0.18},
					leaflet_width = 0.008,
				},
			},
			normal = {"frond", {seed = 26, leaflet_width = 0.008}},
			roughness = {"frond", {seed = 26, leaflet_width = 0.008}},
		},
		material = leaves{DiffuseTransmission = 0.2, TransmissionColor = Color(1.1, 0.95, 0.6, 1)},
	}
)

do
	local shape = {
		seed = 27,
		leaflets = 26,
		leaflet_length = 0.2,
		leaflet_width = 0.022,
		leaflet_slope = 0.35,
		droop = 0.2,
		lobes = 7,
		lobe_depth = 0.5,
		frond_width = 0.4,
		base_gap = 0.12,
		rachis_width = 0.006,
		tip_dry = 0.1,
	}
	add(
		"fern_frond",
		{
			textures = {
				albedo = {
					"frond",
					merge(
						shape,
						{
							color_dark = {0.1, 0.25, 0.05},
							color_light = {0.25, 0.45, 0.1},
							color_rachis = {0.3, 0.38, 0.12},
						}
					),
				},
				normal = {"frond", shape},
				roughness = {"frond", shape},
			},
			material = leaves{
				DiffuseTransmission = 0.5,
				BendDetailLeafAmplitude = 0.03,
				BendDetailBranchAmplitude = 0.1,
			},
		}
	)
end

do
	local shape = {
		seed = 31,
		leaf_count = 7,
		leaf_length = 0.3,
		leaf_width = 0.38,
		shape_base = 0.7,
		shape_tip = 0.85,
		leaf_angle = 0.75,
		leaf_angle_variation = 0.25,
		petiole = 0.035,
		twig_length = 0.75,
		twig_width = 0.01,
		twig_bend = 0.2,
		curl = 0.05,
		veins = 9,
		vein_slope = 1.3,
		vein_width = 0.035,
		roughness = 0.3,
	}
	add(
		"banyan_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						shape,
						{
							color_dark = {0.04, 0.12, 0.04},
							color_light = {0.11, 0.24, 0.07},
							color_vein = {0.45, 0.52, 0.25},
							color_twig = {0.36, 0.32, 0.27},
							color_variation = {0.3, 0.38, 0.1},
							variation = 0.06,
						}
					),
				},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
				transmission = {"leaves", shape},
			},
			material = leaves{DiffuseTransmission = 0.35},
			back = "banyan_leaves_back",
		}
	)
	local underside = merge(
		shape,
		{
			underside = 1,
			color_underside = {0.36, 0.45, 0.24},
			color_underside_vein = {0.62, 0.64, 0.4},
			underside_roughness = 0.75,
		}
	)
	add(
		"banyan_leaves_back",
		{
			textures = {
				albedo = {"leaves", merge(underside, {color_twig = {0.36, 0.32, 0.27}})},
				normal = {"leaves", underside},
				roughness = {"leaves", underside},
				transmission = {"leaves", underside},
			},
			material = leaves{DiffuseTransmission = 0.35},
		}
	)
end

do
	local shape = {
		seed = 28,
		leaf_count = 8,
		leaf_length = 0.3,
		leaf_width = 0.75,
		shape_base = 0.55,
		shape_tip = 0.6,
		leaf_angle = 1.0,
		petiole = 0.03,
		twig_bend = 0.3,
	}
	add(
		"bush_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						shape,
						{
							color_dark = {0.07, 0.18, 0.05},
							color_light = {0.2, 0.35, 0.08},
							color_variation = {0.3, 0.36, 0.1},
							variation = 0.1,
						}
					),
				},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
				transmission = {"leaves", shape},
			},
			material = leaves{DiffuseTransmission = 0.35, RoughnessMultiplier = 0.8},
		}
	)
	local berries = merge(shape, {seed = 29, berries = 7})
	add(
		"berry_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						berries,
						{
							color_dark = {0.08, 0.2, 0.06},
							color_light = {0.22, 0.36, 0.1},
							color_variation = {0.3, 0.36, 0.1},
							variation = 0.05,
						}
					),
				},
				normal = {"leaves", berries},
				roughness = {"leaves", berries},
			},
			material = leaves{DiffuseTransmission = 0.35},
		}
	)
end

do
	local shape = {
		seed = 29,
		leaf_count = 9,
		leaf_length = 0.22,
		leaf_width = 0.55,
		shape_base = 0.7,
		shape_tip = 0.9,
		leaf_angle = 1.1,
		leaf_angle_variation = 0.25,
		teeth = 0.4,
		serration = 0.3,
		petiole = 0.02,
		twig_length = 0.85,
		twig_bend = 0.25,
		veins = 6,
	}
	add(
		"weed_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						shape,
						{
							color_dark = {0.12, 0.27, 0.06},
							color_light = {0.3, 0.5, 0.12},
							color_vein = {0.34, 0.5, 0.18},
							color_variation = {0.36, 0.46, 0.12},
							variation = 0.12,
						}
					),
				},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
				transmission = {"leaves", shape},
			},
			material = leaves{DiffuseTransmission = 0.45},
		}
	)
end

do
	add(
		"herb_stem",
		bark{
			seed = 51,
			style = 4,
			color_bark = {0.26, 0.36, 0.14},
			color_ridge = {0.34, 0.44, 0.2},
			color_crack = {0.16, 0.22, 0.08},
			lichen = 0,
			bump = 0.004,
		}
	)
	add(
		"herb_stem_red",
		bark{
			seed = 52,
			style = 4,
			color_bark = {0.42, 0.16, 0.14},
			color_ridge = {0.5, 0.26, 0.2},
			color_crack = {0.24, 0.08, 0.07},
			lichen = 0,
			bump = 0.004,
		}
	)

	local function leafy(name, shape, colors, extra)
		add(
			name,
			{
				textures = {
					albedo = {"leaves", merge(shape, colors)},
					normal = {"leaves", shape},
					roughness = {"leaves", shape},
					transmission = {"leaves", shape},
				},
				material = leaves(extra),
			}
		)
	end

	leafy(
		"bidens_leaves",
		{
			seed = 53,
			leaf_count = 5,
			leaf_length = 0.3,
			leaf_width = 0.36,
			shape_base = 0.8,
			shape_tip = 1.1,
			leaf_angle = 0.9,
			teeth = 0.5,
			serration = 0.5,
			petiole = 0.03,
			twig_length = 0.75,
			veins = 6,
		},
		{
			color_dark = {0.1, 0.24, 0.06},
			color_light = {0.26, 0.44, 0.12},
			color_vein = {0.3, 0.44, 0.14},
		},
		{DiffuseTransmission = 0.45}
	)
	leafy(
		"ageratum_leaves",
		{
			seed = 54,
			leaf_count = 6,
			leaf_length = 0.3,
			leaf_width = 0.6,
			shape_base = 0.6,
			shape_tip = 0.8,
			leaf_angle = 1.1,
			teeth = 0.3,
			serration = 0.3,
			petiole = 0.05,
			twig_length = 0.7,
			veins = 5,
			roughness = 0.72,
		},
		{
			color_dark = {0.16, 0.3, 0.08},
			color_light = {0.34, 0.5, 0.16},
			color_vein = {0.38, 0.52, 0.2},
		},
		{DiffuseTransmission = 0.4}
	)
	leafy(
		"amaranth_leaves",
		{
			seed = 55,
			leaf_count = 5,
			leaf_length = 0.36,
			leaf_width = 0.55,
			shape_base = 0.7,
			shape_tip = 0.7,
			leaf_angle = 1,
			petiole = 0.08,
			twig_length = 0.7,
			veins = 6,
			roughness = 0.45,
		},
		{
			color_dark = {0.08, 0.2, 0.05},
			color_light = {0.2, 0.36, 0.08},
			color_vein = {0.45, 0.2, 0.16},
		},
		{DiffuseTransmission = 0.4}
	)
	leafy(
		"mimosa_leaves",
		{
			seed = 56,
			leaf_count = 9,
			leaf_length = 0.28,
			leaf_width = 0.34,
			shape_base = 1,
			shape_tip = 1,
			leaf_angle = 1.3,
			petiole = 0.01,
			twig_length = 0.9,
			veins = 1,
			vein_depth = 0.2,
		},
		{
			color_dark = {0.1, 0.24, 0.06},
			color_light = {0.24, 0.42, 0.12},
			color_vein = {0.3, 0.42, 0.16},
		},
		{DiffuseTransmission = 0.45}
	)

	local function blooms(name, config, tint)
		add(
			name,
			{
				textures = {
					albedo = {"panicle", config},
					normal = {"panicle", config},
					roughness = {"panicle", config},
					transmission = {"panicle", config},
				},
				material = leaves{DiffuseTransmission = 0.5, TransmissionColor = tint},
			}
		)
	end

	blooms(
		"bidens_flowers",
		{
			seed = 57,
			branches = 4,
			branch_length = 0.3,
			node_spacing = 0.12,
			flower_radius = 0.07,
			bud_radius = 0.02,
			bloom = 0.8,
			color_stem = {0.26, 0.36, 0.14},
			color_bud = {0.4, 0.5, 0.2},
			color_petal = {0.96, 0.96, 0.92},
			color_petal_edge = {1, 1, 0.97},
			color_center = {0.9, 0.7, 0.1},
		},
		Color(1.1, 1.1, 1, 1)
	)
	blooms(
		"ageratum_flowers",
		{
			seed = 58,
			branches = 8,
			branch_length = 0.3,
			node_spacing = 0.04,
			flower_radius = 0.035,
			bud_radius = 0.02,
			bloom = 0.95,
			color_stem = {0.3, 0.38, 0.16},
			color_bud = {0.6, 0.58, 0.72},
			color_petal = {0.72, 0.7, 0.88},
			color_petal_edge = {0.86, 0.85, 0.96},
			color_center = {0.66, 0.64, 0.82},
		},
		Color(0.9, 0.9, 1.15, 1)
	)
	blooms(
		"amaranth_spikes",
		{
			seed = 59,
			branches = 6,
			branch_length = 0.4,
			node_spacing = 0.018,
			flower_radius = 0.02,
			bud_radius = 0.016,
			bloom = 0,
			color_stem = {0.3, 0.38, 0.14},
			color_bud = {0.42, 0.5, 0.2},
		},
		Color(0.9, 1.1, 0.5, 1)
	)
	blooms(
		"mimosa_flowers",
		{
			seed = 60,
			branches = 3,
			branch_length = 0.2,
			node_spacing = 0.15,
			flower_radius = 0.06,
			bud_radius = 0.03,
			bloom = 0.8,
			stamens = 1,
			color_stem = {0.3, 0.3, 0.14},
			color_bud = {0.85, 0.55, 0.75},
			color_petal = {0.95, 0.6, 0.85},
			color_petal_edge = {1, 0.75, 0.92},
			color_center = {0.9, 0.5, 0.78},
			color_stamen = {0.98, 0.65, 0.88},
		},
		Color(1.15, 0.85, 1, 1)
	)
end

do
	local shape = {
		seed = 30,
		single = 1,
		shape_base = 0.6,
		shape_tip = 0.7,
		leaf_width = 0.6,
		lobes = 3.5,
		lobe_depth = 0.35,
	}
	add(
		"litter_leaves",
		{
			textures = {
				albedo = {
					"leaves",
					merge(
						shape,
						{
							color_dark = {0.27, 0.17, 0.09},
							color_light = {0.46, 0.31, 0.15},
							color_variation = {0.52, 0.42, 0.18},
							color_vein = {0.42, 0.32, 0.18},
							variation = 0.4,
							brightness_variation = 0.3,
						}
					),
				},
				normal = {"leaves", shape},
				roughness = {"leaves", shape},
			},
			material = leaves{
				DiffuseTransmission = 0.15,
				TransmissionColor = Color(1.1, 0.9, 0.5, 1),
				Bending = 0,
				DetailBending = "none",
			},
		}
	)
end

local function grass(seed, colors, extra)
	local config = merge({seed = seed}, colors)
	return {
		textures = {
			albedo = {"blade", config},
			normal = {"blade", {seed = seed}},
			roughness = {"blade", config},
		},
		material = merge(
			merge(
				{
					MetallicMultiplier = 0,
					SpecularMultiplier = 0.5,
					DoubleSided = true,
					DiffuseTransmission = 0.45,
					TransmissionColor = Color(0.9, 1.07, 0.55, 1),
					TransmissionScattering = 0.5,
				},
				SMALL
			),
			extra or {}
		),
	}
end

add(
	"grass_lawn",
	grass(
		31,
		{
			color_root = {0.2, 0.3, 0.1},
			color_mid = {0.18, 0.38, 0.07},
			color_tip = {0.3, 0.48, 0.1},
			dry = 0,
			dry_tips = 0.1,
		}
	)
)
add("grass_meadow", grass(32, {dry = 0.15, dry_tips = 0.25}))
add(
	"grass_wild",
	grass(
		33,
		{
			color_mid = {0.3, 0.42, 0.12},
			color_tip = {0.48, 0.52, 0.2},
			dry = 0.3,
			dry_tips = 0.4,
		}
	)
)
add(
	"grass_dry",
	grass(
		34,
		{
			color_root = {0.4, 0.36, 0.22},
			color_mid = {0.62, 0.54, 0.3},
			color_tip = {0.75, 0.66, 0.42},
			color_dry = {0.7, 0.6, 0.38},
			dry = 0.4,
			dry_tips = 0.5,
		},
		{DiffuseTransmission = 0.3, TransmissionColor = Color(1.1, 0.95, 0.6, 1)}
	)
)
add(
	"grass_lush",
	grass(
		38,
		{
			color_root = {0.3, 0.27, 0.14},
			color_mid = {0.24, 0.44, 0.1},
			color_tip = {0.36, 0.53, 0.15},
			color_dry = {0.58, 0.5, 0.34},
			dry = 0.18,
			dry_tips = 0.15,
		}
	)
)
add(
	"grass_cane",
	grass(
		39,
		{
			color_root = {0.2, 0.3, 0.12},
			color_mid = {0.3, 0.48, 0.16},
			color_tip = {0.42, 0.55, 0.22},
			dry = 0.05,
			dry_tips = 0.15,
		}
	)
)
add(
	"grass_dead",
	grass(
		40,
		{
			color_root = {0.3, 0.26, 0.2},
			color_mid = {0.5, 0.43, 0.3},
			color_tip = {0.62, 0.56, 0.42},
			color_dry = {0.56, 0.5, 0.38},
			dry = 0.6,
			dry_tips = 0.6,
		},
		{DiffuseTransmission = 0.25, TransmissionColor = Color(1.1, 0.95, 0.6, 1)}
	)
)
add(
	"grass_sedge",
	grass(
		35,
		{
			color_root = {0.25, 0.3, 0.15},
			color_mid = {0.14, 0.3, 0.1},
			color_tip = {0.25, 0.38, 0.14},
			dry = 0.05,
			dry_tips = 0.2,
		}
	)
)
add(
	"grass_reed",
	grass(
		37,
		{
			color_root = {0.3, 0.32, 0.18},
			color_mid = {0.2, 0.33, 0.12},
			color_tip = {0.32, 0.4, 0.16},
			dry = 0.1,
			dry_tips = 0.25,
		},
		{BendDetailFrequency = 0.8, BendDetailLeafAmplitude = 0.08}
	)
)
add(
	"plant_stem",
	grass(
		36,
		{
			color_root = {0.2, 0.3, 0.1},
			color_mid = {0.25, 0.4, 0.12},
			color_tip = {0.3, 0.45, 0.15},
			dry = 0,
			dry_tips = 0,
			variation = 0.1,
		}
	)
)

local function cutout(kind, config, extra)
	return {
		textures = {albedo = {kind, config}, normal = {kind, config}, roughness = {kind, config}},
		material = leaves(extra),
	}
end

add(
	"seed_oat",
	cutout(
		"seed_head",
		{seed = 41, style = 0},
		merge(SMALL, {DiffuseTransmission = 0.3, TransmissionColor = Color(1.1, 1, 0.6, 1)})
	)
)
add(
	"seed_timothy",
	cutout(
		"seed_head",
		{
			seed = 42,
			style = 1,
			spikelets = 28,
			spikelet_length = 0.05,
			spikelet_width = 0.03,
			head_start = 0.6,
			color_seed = {0.55, 0.58, 0.35},
			color_seed_tip = {0.7, 0.68, 0.45},
		},
		merge(SMALL, {DiffuseTransmission = 0.3})
	)
)
add(
	"seed_plume",
	cutout(
		"seed_head",
		{
			seed = 43,
			style = 2,
			spikelets = 40,
			spikelet_length = 0.12,
			spikelet_width = 0.03,
			head_start = 0.55,
			color_seed = {0.75, 0.68, 0.55},
			color_seed_tip = {0.92, 0.88, 0.8},
		},
		merge(SMALL, {DiffuseTransmission = 0.5, TransmissionColor = Color(1.1, 1, 0.8, 1)})
	)
)
add(
	"cattail",
	{
		textures = {
			albedo = {
				"bark",
				{
					seed = 44,
					style = 4,
					color_bark = {0.3, 0.18, 0.1},
					color_ridge = {0.38, 0.24, 0.14},
					color_crack = {0.2, 0.12, 0.07},
					lichen = 0,
				},
			},
			normal = {"bark", {seed = 44, style = 4, lichen = 0}},
			roughness = {"bark", {seed = 44, style = 4, lichen = 0}},
		},
		material = merge(BARK, {DetailBending = "grass", RoughnessMultiplier = 1}),
	}
)
local FLOWER = merge(
	SMALL,
	{
		DiffuseTransmission = 0.5,
		TransmissionColor = Color(1, 1, 1, 1),
		TransmissionScattering = 0.3,
	}
)
add("flower_daisy", cutout("flower", {seed = 51}, FLOWER))
add(
	"flower_poppy",
	cutout(
		"flower",
		{
			seed = 52,
			petals = 5,
			petal_width = 0.75,
			petal_length = 0.46,
			petal_tip = 0.45,
			petal_cup = 0.5,
			center = 0.1,
			color_petal = {0.85, 0.08, 0.05},
			color_petal_base = {0.75, 0.05, 0.03},
			blotch = 1,
			color_center = {0.12, 0.14, 0.08},
		},
		merge(FLOWER, {TransmissionColor = Color(1.4, 0.6, 0.5, 1)})
	)
)
add(
	"flower_cornflower",
	cutout(
		"flower",
		{
			seed = 53,
			petals = 9,
			petal_width = 0.4,
			petal_length = 0.45,
			petal_tip = 0.2,
			petal_notch = 0.6,
			center = 0.16,
			color_petal = {0.25, 0.4, 0.9},
			color_petal_base = {0.35, 0.3, 0.7},
			color_center = {0.25, 0.15, 0.45},
		},
		merge(FLOWER, {TransmissionColor = Color(0.7, 0.85, 1.3, 1)})
	)
)
add(
	"flower_buttercup",
	cutout(
		"flower",
		{
			seed = 54,
			petals = 5,
			petal_width = 0.55,
			petal_length = 0.42,
			petal_tip = 0.5,
			petal_cup = 0.6,
			center = 0.12,
			color_petal = {1, 0.85, 0.08},
			color_petal_base = {0.95, 0.75, 0.05},
			color_center = {0.75, 0.65, 0.1},
			veins = 0.03,
		},
		merge(
			FLOWER,
			{
				RoughnessMultiplier = 0.4,
				SpecularMultiplier = 1,
				TransmissionColor = Color(1.2, 1.1, 0.4, 1),
			}
		)
	)
)
add(
	"flower_lupine",
	cutout(
		"flower",
		{
			seed = 55,
			style = 1,
			petals = 42,
			petal_length = 0.12,
			color_petal = {0.45, 0.32, 0.85},
			color_petal_base = {0.8, 0.78, 0.95},
			color_center = {0.3, 0.42, 0.18},
		},
		merge(FLOWER, {TransmissionColor = Color(0.95, 0.8, 1.3, 1)})
	)
)

local function rock(config)
	return {
		textures = {
			albedo = {"rock", config},
			normal = {"rock", config},
			roughness = {"rock", config},
		},
		material = STONE,
	}
end

add("rock_granite", rock{seed = 61, style = 0})
add(
	"rock_sandstone",
	rock{
		seed = 62,
		style = 1,
		color_base = {0.58, 0.5, 0.42},
		color_light = {0.74, 0.67, 0.58},
		color_dark = {0.33, 0.27, 0.21},
		color_warm = {0.6, 0.46, 0.34},
		speckle = 0.15,
		cracks = 0.3,
		lichen = 0.15,
	}
)
add(
	"rock_basalt",
	rock{
		seed = 63,
		style = 2,
		color_base = {0.22, 0.22, 0.23},
		color_dark = {0.08, 0.08, 0.09},
		color_light = {0.4, 0.4, 0.4},
		color_warm = {0.28, 0.22, 0.18},
		speckle = 0.15,
		grain = 25,
		cracks = 0.8,
		lichen = 0.2,
		roughness = 0.75,
	}
)
add(
	"rock_mossy",
	rock{seed = 64, style = 0, moss = 1, moss_level = 0.25, lichen = 0.15}
)
add(
	"rock_river",
	rock{
		seed = 65,
		style = 3,
		color_base = {0.5, 0.48, 0.45},
		color_dark = {0.3, 0.29, 0.28},
		color_light = {0.7, 0.68, 0.64},
		color_warm = {0.55, 0.47, 0.4},
		speckle = 0.2,
		cracks = 0,
		lichen = 0,
		roughness = 0.6,
	}
)
add(
	"mushroom_amanita",
	{
		textures = {
			albedo = {"mushroom", {seed = 71, style = 0}},
			normal = {"mushroom", {seed = 71, style = 0}},
			roughness = {"mushroom", {seed = 71, style = 0}},
		},
		material = STONE,
	}
)
add(
	"mushroom_bolete",
	{
		textures = {
			albedo = {
				"mushroom",
				{
					seed = 72,
					style = 1,
					color_cap = {0.42, 0.25, 0.12},
					color_rim = {0.55, 0.38, 0.2},
				},
			},
			normal = {"mushroom", {seed = 72, style = 1}},
			roughness = {"mushroom", {seed = 72, style = 1}},
		},
		material = merge(STONE, {RoughnessMultiplier = 0.8}),
	}
)
add(
	"mushroom_stem",
	{
		textures = {
			albedo = {
				"mushroom",
				{
					seed = 73,
					style = 2,
					color_cap = {0.85, 0.82, 0.74},
					color_rim = {0.7, 0.66, 0.58},
				},
			},
			normal = {"mushroom", {seed = 73, style = 2}},
			roughness = {"mushroom", {seed = 73, style = 2}},
		},
		material = STONE,
	}
)
add(
	"end_grain",
	{
		textures = {
			albedo = {"end_grain", {seed = 81}},
			normal = {"end_grain", {seed = 81}},
			roughness = {"end_grain", {seed = 81}},
		},
		material = STONE,
	}
)
add(
	"coconut",
	{
		textures = {
			albedo = {
				"bark",
				{
					seed = 82,
					style = 4,
					color_bark = {0.35, 0.3, 0.12},
					color_ridge = {0.45, 0.38, 0.15},
					color_crack = {0.2, 0.15, 0.08},
					lichen = 0,
				},
			},
			normal = {"bark", {seed = 82, style = 4, lichen = 0}},
			roughness = {"bark", {seed = 82, style = 4, lichen = 0}},
		},
		material = merge(STONE, {Bending = 1}),
	}
)
add(
	"fairy_plastic",
	{
		textures = {},
		material = merge(BARK, {Color = Color(0.72, 0.71, 0.66, 1), Roughness = 0.4}),
	}
)

for name, color in pairs{
	bulb_cool = Color(0.82, 0.9, 1, 1),
	bulb_warm = Color(1, 0.8, 0.5, 1),
	bulb_lime = Color(0.8, 1, 0.35, 1),
	rope_warm = Color(1, 0.78, 0.45, 1),
	rope_purple = Color(0.85, 0.25, 1, 1),
	rope_green = Color(0.3, 1, 0.35, 1),
} do
	add(
		"fairy_" .. name,
		{
			textures = {},
			material = merge(
				BARK,
				{
					Color = color,
					Roughness = 0.3,
					AlbedoAlphaIsEmissive = true,
					EmissiveMultiplier = Color(1, 1, 1, name:starts_with("rope") and 0.6 or 1.5),
				}
			),
		}
	)
end

return foliage.materials
