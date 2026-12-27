local tasks = import("goluwa/tasks.lua")
local vfs = import("goluwa/vfs.lua")
local vtf = import("lua/codecs/vtf.lua")
local file_path = import("goluwa/filesystem/path.lua")
local Texture = import("goluwa/render/texture.lua")
local height_from_normals = import("goluwa/render/height_from_normals.lua")
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec4 = import("goluwa/structs/vec4.lua")
local projected_decals = import("goluwa/render3d/surfaces/projected_decals.lua")
local Material = import("goluwa/render3d/material/material.lua")
local families = import("goluwa/render3d/material/families.lua")
local eye_material = import("goluwa/render3d/material/eye.lua")
local acoustics = import("goluwa/audio/acoustics.lua")
local material_proxies = import("lua/source_loader/material_proxies.lua")
local surface_types = import("lua/source_loader/surface_types.lua")
local vmt_loader = import("lua/source_loader/vmt.lua")
local surface_properties = import("lua/source_loader/surface_properties.lua")
local vmt_material = {}
Material.vmt_materials = Material.vmt_materials or table.weak("k")
local live_materials = Material.vmt_materials
Material.vmt_material_cache = Material.vmt_material_cache or {}
local vmt_material_cache = Material.vmt_material_cache
local event = import("goluwa/event.lua")
local SRGBTexture, LinearTexture = Material.SRGBTexture, Material.LinearTexture
local vmt_stats

function vmt_material.SetTextureTransform(material, name, str)
	local m = material_proxies.ParseTransform(str)
	material["Set" .. name .. "TransformU"](material, Vec4(m[1], m[2], m[3], 0))
	material["Set" .. name .. "TransformV"](material, Vec4(m[4], m[5], m[6], 0))
	material.has_uv_transform = true
end

local function get_vmt_cache_key(path)
	local normalized = file_path.FixPathSlashes(assert(path, "missing VMT path")):lower()

	if not normalized:starts_with("materials/") then
		normalized = "materials/" .. normalized
	end

	if not normalized:ends_with(".vmt") then normalized = normalized .. ".vmt" end

	return normalized
end

local function unpack_numbers(str)
	str = str:gsub("%s+", " ")
	local t = str:split(" ")

	for k, v in ipairs(t) do
		t[k] = tonumber(v) or 0
	end

	return unpack(t)
end

local surfaceprop_pbr = table.merge_many(
	families.PBR,
	{
		metal_box = {0.4, 1.0},
		metal_barrel = {0.45, 1.0},
		metalpanel = {0.3, 1.0},
		metalvent = {0.4, 1.0},
		metalgrate = {0.5, 1.0},
		metalvehicle = {0.25, 1.0},
		metal_bouncy = {0.3, 1.0},
		solidmetal = {0.2, 1.0},
		metal_seafloorcar = {0.6, 0.8},
		chainlink = {0.5, 1.0},
		chain = {0.45, 1.0},
		weapon = {0.25, 1.0},
		grenade = {0.3, 1.0},
		crowbar = {0.3, 1.0},
		metalladder = {0.5, 1.0},
		combine_metal = {0.2, 1.0},
		combine_glass = {0.05, 0.0},
		gunship = {0.25, 1.0},
		strider = {0.3, 1.0},
		helicopter = {0.25, 1.0},
		apc_tire = {0.7, 0.0},
		jalopy = {0.4, 0.9},
		roller = {0.3, 1.0},
		popcan = {0.25, 1.0},
		metal_sand = {0.7, 0.6},
		rustybarrel = {0.7, 0.5},
		concrete_block = {0.85, 0.0},
		boulder = {0.85, 0.0},
		ceiling_tile = {0.7, 0.0},
		stucco = {0.9, 0.0},
		mud = {0.85, 0.0},
		quicksand = {0.8, 0.0},
		slime = {0.4, 0.0},
		antlionsand = {0.9, 0.0},
		slipperyslime = {0.3, 0.0},
		wood_lowdensity = {0.75, 0.0},
		wood_box = {0.7, 0.0},
		wood_crate = {0.7, 0.0},
		wood_plank = {0.7, 0.0},
		wood_furniture = {0.5, 0.0},
		wood_solid = {0.65, 0.0},
		wood_panel = {0.55, 0.0},
		wood_ladder = {0.7, 0.0},
		glassbottle = {0.05, 0.0},
		glass_breakable = {0.05, 0.0},
		canister = {0.15, 0.0},
		papercup = {0.85, 0.0},
		upholstery = {0.9, 0.0},
		mattress = {0.95, 0.0},
		rubbertire = {0.85, 0.0},
		plastic_barrel = {0.5, 0.0},
		plastic_barrel_buoyant = {0.5, 0.0},
		plastic_box = {0.5, 0.0},
		jeeptire = {0.8, 0.0},
		brakingrubbertire = {0.75, 0.0},
		flesh = {0.7, 0.0},
		bloodyflesh = {0.6, 0.0},
		armorflesh = {0.55, 0.15},
		alienflesh = {0.5, 0.0},
		antlion = {0.6, 0.0},
		zombieflesh = {0.65, 0.0},
		player = {0.6, 0.0},
		player_control_clip = {0.6, 0.0},
		item = {0.5, 0.0},
		tree = {0.8, 0.0},
		wade = {0.1, 0.0},
		slosh = {0.15, 0.0},
		ice = {0.15, 0.0},
		default = {0.7, 0.0},
		default_silent = {0.7, 0.0},
		floating_metal_barrel = {0.45, 1.0},
		no_decal = {0.7, 0.0},
		player_gamemovement = {0.6, 0.0},
		portalgun = {0.15, 1.0},
		turret = {0.2, 1.0},
		playerclip = {0.7, 0.0},
		npcclip = {0.7, 0.0},
		metaldoor = {0.3, 1.0},
		wood_door = {0.6, 0.0},
		metal_duct = {0.35, 1.0},
		computer = {0.3, 0.4},
		pottery = {0.6, 0.0},
		asphalt_portal = {0.9, 0.0},
		concrete_portal = {0.85, 0.0},
		metal_portal = {0.3, 1.0},
		gmod_bouncy = {0.5, 0.0},
		gmod_ice = {0.1, 0.0},
		gmod_silent = {0.7, 0.0},
		C = {0.9, 0.0},
		D = {0.95, 0.0},
		G = {0.05, 0.0},
		I = {0.5, 0.0},
		M = {0.35, 1.0},
		O = {0.7, 0.0},
		P = {0.6, 0.0},
		S = {0.95, 0.0},
		T = {0.4, 0.0},
		V = {0.85, 0.0},
		W = {0.7, 0.0},
		X = {0.5, 0.0},
		Y = {0.05, 0.0},
		Z = {0.5, 0.0},
		N = {0.95, 0.0},
		U = {0.95, 0.0},
		L = {0.85, 0.0},
		A = {0.65, 0.0},
		F = {0.95, 0.0},
		E = {0.1, 0.0},
		H = {0.9, 0.0},
		K = {0.9, 0.0},
		R = {0.5, 0.0},
	}
)
local FEATURES = {
	reflection = true,
	metal_gate = true,
	implicit_normal_mask = true,
	fresnel_damping = true,
	no_reflection_matte = false,
	derived_roughness = true,
	surfaceprop_fallback = true,
	model_surfaceprop = true,
	micro_detail = true,
	detail_keywords = true,
	path_keywords = true,
	albedo_gain = true,
	refract = true,
	glass_override = true,
	grass_detection = true,
	sheen_cloth = true,
	sheen_rimlight = true,
	thin_transmission = true,
	skin_subsurface = true,
	skin_roughness_floor = true,
	hair_specular = true,
}
local FLAMMABILITY = {
	wood = 1,
	paper = 1,
	cardboard = 1,
	foliage = 1,
	cloth = 1,
	upholstery = 1,
	mattress = 1,
	carpet = 0.9,
	tree = 0.9,
	grass = 0.8,
	rubber = 0.6,
	plastic = 0.5,
	flesh = 0.3,
	dirt = 0.1,
	plaster = 0.05,
	asphalt = 0.05,
	concrete = 0.02,
	brick = 0.02,
	tile = 0.02,
	rock = 0.02,
	stone = 0.02,
	gravel = 0.02,
	sand = 0,
	snow = 0,
	metal = 0,
	glass = 0,
	water = 0,
}
-- density is the average of the construction behind a surface of this class (a plaster wall is studs, boards and air), surface mass is one panel of it for geometry with no inside
local ACOUSTIC = {
	concrete = {
		absorption = {0.02, 0.03, 0.04},
		scattering = {0.30, 0.40, 0.50},
		density = 2300,
		surface_mass = 230,
		rain = {0.6, 1.0, 1.2},
		wind = {0, 0, 0},
	},
	brick = {
		absorption = {0.03, 0.04, 0.07},
		scattering = {0.30, 0.40, 0.50},
		density = 1800,
		surface_mass = 180,
		rain = {0.6, 1.0, 1.2},
		wind = {0, 0, 0},
	},
	plaster = {
		absorption = {0.10, 0.05, 0.08},
		scattering = {0.30, 0.40, 0.50},
		density = 150,
		surface_mass = 10,
		rain = {0.5, 0.8, 0.9},
		wind = {0, 0, 0},
	},
	tile = {
		absorption = {0.01, 0.01, 0.02},
		scattering = {0.05, 0.05, 0.10},
		density = 2000,
		surface_mass = 20,
		rain = {0.6, 1.0, 1.3},
		wind = {0, 0, 0},
	},
	ceiling_tile = {
		absorption = {0.35, 0.70, 0.70},
		scattering = {0.10, 0.20, 0.40},
		density = 100,
		surface_mass = 4,
		rain = {0.3, 0.5, 0.5},
		wind = {0, 0, 0},
	},
	wood = {
		absorption = {0.12, 0.08, 0.08},
		scattering = {0.05, 0.10, 0.15},
		density = 600,
		surface_mass = 12,
		rain = {0.8, 1.0, 1.0},
		wind = {0, 0, 0},
	},
	wood_hollow = {
		absorption = {0.22, 0.10, 0.10},
		scattering = {0.05, 0.10, 0.15},
		density = 250,
		surface_mass = 10,
		rain = {1.2, 1.2, 1.0},
		wind = {0, 0, 0},
	},
	dirt = {
		absorption = {0.20, 0.50, 0.60},
		scattering = {0.10, 0.30, 0.60},
		density = 1600,
		surface_mass = 160,
		rain = {0.3, 0.5, 0.5},
		wind = {0, 0, 0},
	},
	grass = {
		absorption = {0.20, 0.60, 0.80},
		scattering = {0.10, 0.30, 0.60},
		density = 1600,
		surface_mass = 160,
		rain = {0.2, 0.4, 0.5},
		wind = {0.3, 0.6, 0.8},
	},
	sand = {
		absorption = {0.25, 0.45, 0.60},
		scattering = {0.10, 0.30, 0.60},
		density = 1600,
		surface_mass = 160,
		rain = {0.2, 0.3, 0.3},
		wind = {0, 0, 0},
	},
	snow = acoustics.SNOW,
	rock = {
		absorption = {0.02, 0.03, 0.05},
		scattering = {0.10, 0.30, 0.50},
		density = 2600,
		surface_mass = 260,
		rain = {0.6, 1.0, 1.2},
		wind = {0, 0, 0},
	},
	stone = {
		absorption = {0.02, 0.03, 0.04},
		scattering = {0.05, 0.15, 0.30},
		density = 2500,
		surface_mass = 250,
		rain = {0.6, 1.0, 1.2},
		wind = {0, 0, 0},
	},
	asphalt = {
		absorption = {0.03, 0.04, 0.06},
		scattering = {0.05, 0.10, 0.20},
		density = 2300,
		surface_mass = 230,
		rain = {0.6, 1.0, 1.2},
		wind = {0, 0, 0},
	},
	carpet = {
		absorption = {0.06, 0.45, 0.65},
		scattering = {0.05, 0.10, 0.20},
		density = 1500,
		surface_mass = 20,
		rain = {0.2, 0.3, 0.2},
		wind = {0, 0, 0},
	},
	gravel = {
		absorption = {0.25, 0.60, 0.70},
		scattering = {0.10, 0.40, 0.70},
		density = 1700,
		surface_mass = 170,
		rain = {0.5, 0.8, 1.0},
		wind = {0, 0, 0},
	},
	paper = {
		absorption = {0.10, 0.20, 0.30},
		scattering = {0.05, 0.10, 0.20},
		density = 800,
		surface_mass = 20,
		rain = {0.6, 0.8, 0.6},
		wind = {0, 0, 0},
	},
	cardboard = {
		absorption = {0.60, 0.25, 0.30},
		scattering = {0.05, 0.10, 0.20},
		density = 300,
		surface_mass = 1,
		rain = {0.6, 0.8, 0.6},
		wind = {0, 0, 0},
	},
	plastic = {
		absorption = {0.25, 0.05, 0.07},
		scattering = {0.05, 0.05, 0.10},
		density = 1000,
		surface_mass = 3,
		rain = {1.0, 1.8, 2.0},
		wind = {0, 0, 0},
	},
	rubber = {
		absorption = {0.10, 0.08, 0.10},
		scattering = {0.05, 0.10, 0.15},
		density = 1200,
		surface_mass = 6,
		rain = {0.5, 0.8, 0.8},
		wind = {0, 0, 0},
	},
	metal = {
		absorption = {0.02, 0.02, 0.03},
		scattering = {0.05, 0.05, 0.10},
		density = 300,
		surface_mass = 15,
		rain = {1.5, 2.5, 3.0},
		wind = {0, 0, 0},
	},
	grate = {
		absorption = {0.40, 0.50, 0.50},
		scattering = {0.10, 0.30, 0.50},
		density = 100,
		surface_mass = 2,
		rain = {1.0, 1.5, 2.0},
		wind = {0.2, 0.4, 0.5},
	},
	chainlink = {
		absorption = {0.90, 0.85, 0.85},
		scattering = {0.10, 0.30, 0.50},
		density = 10,
		surface_mass = 0.3,
		rain = {0.3, 0.5, 0.8},
		wind = {0.3, 0.6, 0.8},
	},
	glass = {
		absorption = {0.08, 0.03, 0.02},
		scattering = {0.02, 0.03, 0.05},
		density = 250,
		surface_mass = 10,
		rain = {0.8, 1.5, 2.0},
		wind = {0, 0, 0},
	},
	water = {
		absorption = {0.01, 0.01, 0.02},
		scattering = {0.02, 0.05, 0.10},
		density = 1000,
		surface_mass = 100,
		rain = {0.8, 1.0, 1.5},
		wind = {0, 0, 0},
	},
	cloth = {
		absorption = {0.90, 0.55, 0.70},
		scattering = {0.10, 0.20, 0.40},
		density = 50,
		surface_mass = 0.3,
		rain = {0.3, 0.5, 0.4},
		wind = {0.6, 0.8, 0.6},
	},
	upholstery = {
		absorption = {0.25, 0.60, 0.70},
		scattering = {0.10, 0.30, 0.50},
		density = 100,
		surface_mass = 3,
		rain = {0.2, 0.3, 0.2},
		wind = {0, 0, 0},
	},
	mattress = {
		absorption = {0.25, 0.65, 0.70},
		scattering = {0.10, 0.30, 0.50},
		density = 100,
		surface_mass = 10,
		rain = {0.2, 0.3, 0.2},
		wind = {0, 0, 0},
	},
	foliage = {
		absorption = {0.90, 0.30, 0.50},
		scattering = {0.30, 0.60, 0.80},
		density = 20,
		surface_mass = 0.3,
		rain = {0.6, 1.2, 1.8},
		wind = {0.5, 1.0, 1.5},
	},
	tree = {
		absorption = {0.10, 0.25, 0.40},
		scattering = {0.20, 0.40, 0.60},
		density = 700,
		surface_mass = 200,
		rain = {0.4, 0.6, 0.6},
		wind = {0.6, 0.6, 0.3},
	},
	flesh = {
		absorption = {0.10, 0.30, 0.50},
		scattering = {0.10, 0.30, 0.50},
		density = 1000,
		surface_mass = 50,
		rain = {0.3, 0.5, 0.5},
		wind = {0, 0, 0},
	},
	open = {
		absorption = {1, 1, 1},
		scattering = {0, 0, 0},
		density = 0,
		surface_mass = 0,
		rain = {0, 0, 0},
		wind = {0, 0, 0},
	},
}

do
	local transmission = {}

	for name, class in pairs(ACOUSTIC) do
		acoustics.ChainTransmission(1, {class.surface_mass}, {1}, {0}, 343, transmission, true)

		for b = 1, 3 do
			if class.absorption[b] < transmission[b] then
				error(
					(
						"acoustic class %s reflects more than it can: absorption %.3f is below its transmission %.3f in band %d"
					):format(name, class.absorption[b], transmission[b], b)
				)
			end
		end
	end
end

local ACOUSTIC_ALIASES = {
	solidmetal = "metal",
	metalgrate = "grate",
	chain = "grate",
	computer = "plastic",
	plastic_box = "plastic",
	plastic_barrel = "plastic",
	porcelain = "tile",
	pottery = "tile",
	ice = "tile",
	gmod_ice = "tile",
	wood_box = "wood_hollow",
	wood_crate = "wood_hollow",
	wood_panel = "wood_hollow",
	wood_furniture = "wood_hollow",
	hay = "mattress",
	quicksand = "sand",
	slime = "water",
	watermelon = "flesh",
}
local ACOUSTIC_WORDS = {
	{"^toolsnodraw", "open"},
	{"^toolsinvisible", "open"},
	{"^toolsskybox", "open"},
	{"^tools.*clip", "open"},
	{"%f[%a]sky%f[%A]", "open"},
	{"mattress", "mattress"},
	{"%f[%a]bed%f[%A]", "mattress"},
	{"couch", "upholstery"},
	{"sofa", "upholstery"},
	{"armchair", "upholstery"},
	{"chairfab", "upholstery"},
	{"cushion", "upholstery"},
	{"pillow", "upholstery"},
	{"upholster", "upholstery"},
	{"curtain", "cloth"},
	{"cloth", "cloth"},
	{"fabric", "cloth"},
	{"textile", "cloth"},
	{"towel", "cloth"},
	{"blanket", "cloth"},
	{"awning", "cloth"},
	{"banner", "cloth"},
	{"%f[%a]tent", "cloth"},
	{"%f[%a]rope", "cloth"},
	{"carpet", "carpet"},
	{"ceiling_?tile", "ceiling_tile"},
	{"acoustic", "ceiling_tile"},
	{"chainlink", "chainlink"},
	{"fence", "chainlink"},
	{"grate", "grate"},
	{"glass", "glass"},
	{"window", "glass"},
	{"mirror", "glass"},
	{"wallpaper", "plaster"},
	{"plaster", "plaster"},
	{"drywall", "plaster"},
	{"stucco", "plaster"},
	{"concrete", "concrete"},
	{"cement", "concrete"},
	{"brick", "brick"},
	{"porcelain", "tile"},
	{"ceramic", "tile"},
	{"marble", "tile"},
	{"tile", "tile"},
	{"asphalt", "asphalt"},
	{"%f[%a]road", "asphalt"},
	{"cobble", "stone"},
	{"stone", "stone"},
	{"granite", "rock"},
	{"rocket", "metal"},
	{"rock", "rock"},
	{"cliff", "rock"},
	{"%f[%a]cave", "rock"},
	{"metal", "metal"},
	{"steel", "metal"},
	{"%f[%a]iron", "metal"},
	{"chrome", "metal"},
	{"brass", "metal"},
	{"copper", "metal"},
	{"pipe", "metal"},
	{"%f[%a]vent", "metal"},
	{"locker", "metal"},
	{"fridge", "metal"},
	{"leaf", "foliage"},
	{"leaves", "foliage"},
	{"foliage", "foliage"},
	{"bush", "foliage"},
	{"shrub", "foliage"},
	{"fern", "foliage"},
	{"%f[%a]ivy", "foliage"},
	{"hedge", "foliage"},
	{"plant", "foliage"},
	{"branch", "foliage"},
	{"cactus", "foliage"},
	{"flower", "foliage"},
	{"cattail", "foliage"},
	{"yucca", "foliage"},
	{"%f[%a]tree", "tree"},
	{"%f[%a]pine", "tree"},
	{"wood", "wood"},
	{"plank", "wood"},
	{"pallet", "wood"},
	{"bamboo", "wood"},
	{"timber", "wood"},
	{"trunk", "wood"},
	{"grass", "grass"},
	{"dirt", "dirt"},
	{"%f[%a]mud", "dirt"},
	{"soil", "dirt"},
	{"ground", "dirt"},
	{"sand", "sand"},
	{"gravel", "gravel"},
	{"snow", "snow"},
	{"cardboard", "cardboard"},
	{"paper", "paper"},
	{"%f[%a]book", "paper"},
	{"cork", "paper"},
	{"plastic", "plastic"},
	{"rubber", "rubber"},
	{"%f[%a]tire", "rubber"},
	{"water", "water"},
}
local OVERBRIGHT_SHADERS = {lightmappedgeneric = true, worldvertextransition = true}
local UNLIT_SHADERS = {
	unlitgeneric = true,
	unlittwotexture = true,
	de_unlitthreetexture = true,
	sprite = true,
	spritecard = true,
}
local CLOTH_WORDS = {
	"cloth",
	"fabric",
	"carpet",
	"upholster",
	"mattress",
	"couch",
	"curtain",
	"blanket",
}
local SHEEN_CLOTH = 0.3
local SHEEN_ROUGHNESS = 0.5
local SHEEN_RIMLIGHT = 0.05
local THIN_WORDS = {
	"leaf",
	"leaves",
	"foliage",
	"plant",
	"bush",
	"tree",
	"vine",
	"grass",
	"shade",
	"paper",
	"curtain",
	"flag",
	"palm",
	"fern",
	"ivy",
	"weed",
}
local THIN_TRANSMISSION = 0.4
local NOT_SKIN_WORDS = {"eye", "teeth"}
local HAIR_WORDS = {"hair"}
local HAIR_SPECULAR = 0.3
local HAIR_ROUGHNESS = 0.9
local SKIN_CLASSES = {flesh = true, player = true, bloodyflesh = true, zombieflesh = true}
local SKIN_ROUGHNESS_FLOOR = 0.7
local SKIN_SPECULAR = 0.6
local EYE_ROUGHNESS = 0.08
local CHROME_ROUGHNESS = 0.05
local SSBUMP_MASK_ROUGHNESS = 0.25
local DERIVED_ROUGHNESS_ALBEDO = 1.5
local DERIVED_ROUGHNESS_NORMAL = 2
local MICRO_DETAIL_ROUGHNESS = 0.2
local MICRO_DETAIL_DEFAULT_SCALE = 4
local MICRO_DETAIL_NORMAL = 1
local DERIVED_ROUGHNESS_METAL = 2
local DERIVED_SPECULAR_CAVITY = 0.8
local DERIVED_SPECULAR_ROUGHNESS = 0.5
local NORMAL_PARALLAX = {
	["nature/cliffface001a_normal"] = 1 / 32,
	["nature/rockwall021b_normal"] = 1 / 32,
	["nature/rockwall021c_normal"] = 1 / 32,
	["nature/rockwall021d_normal"] = 1 / 32,
	["nature/rockwall001a_normal"] = 1 / 32,
	["nature/rockwall_citadel02a_normal"] = 1 / 32,
	["nature/cavewall005a_normal"] = 1 / 32,
	["stone/stonecolumn001a_normal"] = 1 / 32,
	["esther/nature/rock/caverock_001_n"] = 1 / 32,
	["esther/nature/rock/caverock_002_n"] = 1 / 32,
}
local SURFACEPROP_METAL_VOTE = 0.3
local METAL_ROUGHNESS_BIAS = 0.25
local SELFILLUM_ALPHA_FLOOR = 0.1
local MEAN_COLOR_PREFIX = 65536
local texture_means = {}

-- the emitters cannot see the texture; nil if it cannot be decoded
local function get_mean_color(path)
	if not path then return nil end

	local cached = texture_means[path]

	if cached ~= nil then
		if cached then return cached[1], cached[2], cached[3], cached[4] end

		return nil
	end

	local file, offset, size = vfs.GetReadLocation(path)
	local bytes

	if file then
		local handle = assert(io.open(file, "rb"))
		handle:seek("set", offset)
		bytes = handle:read(math.min(size, MEAN_COLOR_PREFIX))
		handle:close()
	else
		bytes = vfs.Read(path)
	end

	local r, g, b, a = vtf.GetMeanColor(bytes)
	texture_means[path] = r and {r, g, b, a} or false
	return r, g, b, a
end

local PARALLAX_DEFAULT_SCALE = 0.025
-- self illuminated window panes, which emit the sky behind them. the value is the emission multiplier that makes the
-- painted pane pass the sky: one over its linear brightness, held at 5 so dirty glass stays dimmer than clean
local SKY_WINDOWS = {
	["building_template/building_template029o"] = 5,
	["building_template/building_template029p"] = 5,
	["building_template/building_template029r"] = 5,
	["building_template/building_trainstation_template001d"] = 1.5,
	["building_template/building_trainstation_template001e"] = 1.5,
	["building_template/building_trainstation_window002d"] = 3,
	-- the dimmed variant of 002d
	["building_template/building_trainstation_window002e"] = 3,
	["glass/glasswindow002e"] = 4.5,
	["glass/glasswindow005b"] = 5,
	["glass/glasswindow015b"] = 2.5,
	["glass/glasswindow032b"] = 5,
	["glass/glasswindow044a"] = 4,
	-- the dimmed variant of 044a
	["glass/glasswindow044b"] = 4,
	["glass/glasswindow045a"] = 1,
}
-- blurs the sky seen through a pane, so the horizon does not show in it
local SKY_WINDOW_ROUGHNESS = 0.85
local PARALLAX_DEFAULT_CENTER = 0.5
local on_load_vmt

do
	local function get_prop(prop, key)
		if type(prop) ~= "table" then return nil end

		if prop[key] ~= nil then return prop[key] end

		if prop.base then return get_prop(prop.base, key) end

		return nil
	end

	local function get_rgb(value)
		local t = typex(value)

		if t == "vec3" then return value.x, value.y, value.z end

		if t == "color" then return value.r, value.g, value.b end

		if type(value) == "number" then return value, value, value end

		if type(value) == "string" then
			local r, g, b = unpack_numbers(value:gsub("[%[%]{}]", ""))
			return r, g or r, b or r
		end

		return 1, 1, 1
	end

	local function has_word(name, words, whole)
		for _, word in ipairs(words) do
			if whole then
				if name:find("%f[%a]" .. word) then return true end
			elseif name:find(word, 1, true) then
				return true
			end
		end

		return false
	end

	local function acoustic_class_of_name(name)
		if not name then return nil end

		name = name:lower()

		if ACOUSTIC[name] then return name end

		if ACOUSTIC_ALIASES[name] then return ACOUSTIC_ALIASES[name] end

		for _, word in ipairs(ACOUSTIC_WORDS) do
			if name:find(word[1]) then return word[2] end
		end
	end

	local function acoustic_class_of_surfaceprop(prop)
		if type(prop) == "string" then return acoustic_class_of_name(prop) end

		while type(prop) == "table" do
			local name = prop.surfaceprop_name:lower()
			local class = ACOUSTIC[name] and name or ACOUSTIC_ALIASES[name]

			if class then return class end

			prop = prop.base
		end
	end

	local function get_acoustic_class(self, vmt)
		return acoustic_class_of_surfaceprop(vmt.surfaceprop) or
			acoustic_class_of_name(self.vmt_path and file_path.GetFileNameFromPath(self.vmt_path)) or
			type(vmt.basetexture) == "string" and
			acoustic_class_of_name(file_path.GetFileNameFromPath(vmt.basetexture))
			or
			type(vmt.detail) == "string" and
			acoustic_class_of_name(file_path.GetFileNameFromPath(vmt.detail))
			or
			self.model_surfaceprop and
			acoustic_class_of_surfaceprop(surface_properties.GetAll()[self.model_surfaceprop] or self.model_surfaceprop)
			or
			acoustic_class_of_name(self.vmt_path)
	end

	local function lobe_roughness(exponent, boost)
		local alpha = math.sqrt(2 / (exponent + 2)) / math.sqrt(math.max(boost, 1))
		return math.max(0.12, math.sqrt(alpha))
	end

	local function on_albedo_ready(self, albedo, callback)
		if self.deferred_adjustments then
			table.insert(self.deferred_adjustments, {albedo, callback})
		else
			albedo:AddOnReady(callback)
		end
	end

	local function generate_height(self, height_cut, bumpmap)
		local normal, generation = self:GetNormalTexture(), self.vmt_generation

		normal:AddOnReady(function(texture)
			local size = texture:GetWidth()

			if
				not self:IsValid() or
				generation ~= self.vmt_generation or
				texture:IsFallback() or
				size ~= texture:GetHeight()
				or
				bit.band(size, size - 1) ~= 0
			then
				return
			end

			local height, relief = height_from_normals.CreateHeightTexture(texture, height_cut, "height|" .. bumpmap)
			self:SetHeightTexture(height)
			self:SetHeightScale(math.clamp(relief, 0.005, 0.05) / 3)
			self:SetHeightMidlevel(0)
			vmt_material.UpdateHeightShell(self)
		end)
	end

	local function load_textures(self, vmt, ctx)
		local srgb, linear = ctx.srgb, ctx.linear

		if vmt.basetexture then self:SetAlbedoTexture(srgb(vmt.basetexture)) end

		if vmt.basetexture2 then self:SetAlbedo2Texture(srgb(vmt.basetexture2)) end

		if vmt.bumpmap then self:SetNormalTexture(linear(vmt.bumpmap)) end

		if vmt.bumpmap2 then self:SetNormal2Texture(linear(vmt.bumpmap2)) end

		if vmt.ssbump == 1 then self:SetNormalTextureIsSSBump(true) end

		if vmt.blendmodulatetexture then
			self:SetBlendTexture(linear(vmt.blendmodulatetexture))
		end

		if vmt.blendtintbybasealpha == 1 then self:SetBlendTintByBaseAlpha(true) end

		if type(vmt.basetexturetransform) == "string" then
			vmt_material.SetTextureTransform(self, "BaseTexture", vmt.basetexturetransform)
		end

		if type(vmt.bumptransform) == "string" then
			vmt_material.SetTextureTransform(self, "Bump", vmt.bumptransform)
		end

		if type(vmt.texture2transform) == "string" then
			vmt_material.SetTextureTransform(self, "Texture2", vmt.texture2transform)
		end

		if vmt.texture2 then
			self:SetAlbedo2Texture(srgb(vmt.texture2))

			if ctx.shader == "de_unlitthreetexture" or ctx.shader == "unlittwotexture" then
				self:SetMultiplyAlbedo2(true)
			end
		end
	end

	local function set_estimated_metal(self, metal)
		self:SetMetallicMultiplier(metal)

		if metal > 0 and not self:HasExplicitRoughnessTexture() then
			self:SetRoughnessMultiplier(math.lerp(METAL_ROUGHNESS_BIAS, self.RoughnessMultiplier, 1))
		end
	end

	local function apply_envmap_metal(self, ctx, phong_metal, envmap_metal, tint_colored)
		local albedo = self:GetAlbedoTexture()

		if FEATURES.metal_gate and ctx.family and ctx.family ~= "metal" then
			set_estimated_metal(self, phong_metal)
			return
		end

		local pbr = ctx.class and surfaceprop_pbr[ctx.class]
		local voted = pbr ~= nil and pbr[2] > 0.5

		if FEATURES.metal_gate and voted and ctx.envmap then
			envmap_metal = math.max(envmap_metal, 1)
		end

		if envmap_metal <= 0 or tint_colored or not FEATURES.metal_gate or not albedo then
			set_estimated_metal(self, math.max(phong_metal, envmap_metal))
			return
		end

		set_estimated_metal(self, phong_metal)
		local generation = self.vmt_generation

		on_albedo_ready(self, albedo, function(texture)
			local refl = texture.reflectivity

			if not self:IsValid() or generation ~= self.vmt_generation then return end

			local gate = 1

			if refl then
				local lum = refl[1] * 0.2126 + refl[2] * 0.7152 + refl[3] * 0.0722
				local high, low = math.max(refl[1], refl[2], refl[3]), math.min(refl[1], refl[2], refl[3])
				local saturation = high > 0 and (high - low) / high or 0
				gate = (
						voted and
						1 or
						1 - math.smoothstep(0.05, 0.15, lum)
					) * (
						1 - math.smoothstep(voted and 0.3 or 0.2, voted and 0.6 or 0.45, saturation)
					)
			end

			local metal = math.max(phong_metal, envmap_metal * gate)

			if phong_metal > 0 then
				self:SetMetallicMultiplier(metal)
			else
				set_estimated_metal(self, metal)
			end
		end)
	end

	local function apply_reflection(self, vmt, ctx)
		local envmap, phong = ctx.envmap, ctx.phong
		local lobe = 0.1
		local envmap_metal, phong_metal = 0, 0
		local tint_colored = false
		local mask_texture = nil
		local mask_in_albedo, mask_in_normal, mask_in_luminance = false, false, false
		local invert_mask = false

		if envmap and not phong and vmt.envmapsphere == 1 and vmt.envmapmode == 1 then
			self:SetRoughnessMultiplier(CHROME_ROUGHNESS)
			self:SetMetallicMultiplier(1)
			return
		end

		if envmap then
			local r, g, b = get_rgb(vmt.envmaptint)
			envmap_metal = math.smoothstep(0.15, 0.4, r * 0.2126 + g * 0.7152 + b * 0.0722)
			local high = math.max(r, g, b)
			tint_colored = high > 0 and (high - math.min(r, g, b)) / high > 0.4

			if FEATURES.fresnel_damping and vmt.fresnelreflection then
				envmap_metal = envmap_metal * (1 - math.clamp(vmt.fresnelreflection, 0, 1))
			end

			if vmt.envmapmask then
				mask_texture = vmt.envmapmask
			elseif
				vmt.bumpmap and
				(
					vmt.normalmapalphaenvmapmask == 1 or
					FEATURES.implicit_normal_mask
				)
			then
				mask_in_normal = true
			elseif vmt.basealphaenvmapmask == 1 then
				mask_in_albedo = true
				invert_mask = true
			end
		end

		local exponent_texture = nil

		if phong then
			local boost = vmt.phongboost or 1
			lobe = lobe_roughness(vmt.phongexponent or 5, boost)
			mask_texture = nil
			mask_in_albedo, mask_in_normal, mask_in_luminance = false, false, false
			invert_mask = vmt.invertphongmask == 1

			-- some materials have a number here ("$phongexponenttexture" "1"), which names no texture
			if type(vmt.phongexponenttexture) == "string" then
				exponent_texture = vmt.phongexponenttexture
			elseif vmt.basemapalphaphongmask == 1 then
				mask_in_albedo = true
			elseif vmt.basemapluminancephongmask == 1 then
				mask_in_luminance = true
			elseif vmt.bumpmap then
				mask_in_normal = true
			end

			local ranges = vmt.phongfresnelranges

			-- written without its brackets ("4 2 5") it is read as text
			if type(ranges) == "string" then
				local x, y, z = ranges:match("^%s*(%S+)%s+(%S+)%s+(%S+)")
				ranges = tonumber(x) and
					tonumber(y) and
					tonumber(z) and
					Vec3(tonumber(x), tonumber(y), tonumber(z))
			end

			if type(ranges) ~= "cdata" then ranges = Vec3(0, 0.5, 1) end

			phong_metal = math.smoothstep(0.25, 0.5, ranges.x * boost) * math.smoothstep(0.3, 0.8, ranges.x / math.max(ranges.z, 0.001))

			if vmt.phongtint then
				local r, g, b = get_rgb(vmt.phongtint)
				local high = math.max(r, g, b)

				if high > 0 and (high - math.min(r, g, b)) / high > 0.25 then
					phong_metal = 1
				end
			end
		end

		if exponent_texture then
			local boost = vmt.phongboost or 1
			self:SetRoughnessTexture(ctx.linear(exponent_texture))
			self:SetRoughnessMin(lobe_roughness(1, boost))
			self:SetRoughnessMax(lobe_roughness(150, boost))
			apply_envmap_metal(self, ctx, phong_metal, envmap_metal, tint_colored)
			return
		end

		if mask_texture then
			self:SetRoughnessTexture(ctx.linear(mask_texture))
		elseif mask_in_albedo then
			self:SetAlbedoTextureAlphaIsRoughness(true)
		elseif mask_in_normal then
			self:SetNormalTextureAlphaIsRoughness(true)
		elseif mask_in_luminance then
			self:SetAlbedoLuminanceIsRoughness(true)
		end

		if self:HasExplicitRoughnessTexture() then
			if invert_mask then
				self:SetRoughnessMin(lobe)
				self:SetRoughnessMax(1)
			else
				self:SetRoughnessMin(1)
				self:SetRoughnessMax(
					mask_in_normal and
						vmt.ssbump == 1 and
						math.max(lobe, SSBUMP_MASK_ROUGHNESS) or
						lobe
				)
			end

			self:SetMetallicFromRoughnessMask(math.max(phong_metal, envmap_metal) > 0)
		else
			self:SetRoughnessMultiplier(lobe)
		end

		apply_envmap_metal(self, ctx, phong_metal, envmap_metal, tint_colored)
	end

	local function apply_pbr(self, vmt, ctx)
		self:SetMetallicMultiplier(0)
		self:SetRoughnessMultiplier(0.5)

		if vmt.mraotexture then
			local metallic, roughness = 1, 1

			if vmt.mraoscale then metallic, roughness = get_rgb(vmt.mraoscale) end

			self:SetMetallicRoughnessTexture(ctx.linear(vmt.mraotexture))
			self:SetMetallicRoughnessIsMR(true)
			self:SetMetallicMultiplier(metallic)
			self:SetRoughnessMultiplier(roughness)
		end

		if vmt.emissiontexture then
			local r, g, b = get_rgb(vmt.emissionscale or 1)
			self:SetEmissiveTexture(ctx.linear(vmt.emissiontexture))
			self:SetEmissiveTextureIsColor(true)
			self:SetEmissiveMultiplier(Color(r, g, b, 1))
		end
	end

	local function apply_parallax(self, vmt, ctx)
		if vmt.parallaxmap then
			self:SetHeightTexture(ctx.linear(vmt.parallaxmap))
			self:SetHeightScale(vmt.parallaxmapscale or PARALLAX_DEFAULT_SCALE)
		elseif vmt.parallax == 1 and vmt.bumpmap then
			self:SetHeightTexture(ctx.linear(vmt.bumpmap))
			self:SetHeightTextureIsAlpha(true)
			self:SetHeightScale(vmt.parallaxdepth or PARALLAX_DEFAULT_SCALE)
		else
			return
		end

		self:SetHeightMidlevel(vmt.parallaxcenter or PARALLAX_DEFAULT_CENTER)
	end

	local function estimate_pbr_from_properties(surfaceprop)
		local density = get_prop(surfaceprop, "density") or 1000
		local elasticity = get_prop(surfaceprop, "elasticity") or 0.25
		local audioreflectivity = get_prop(surfaceprop, "audioreflectivity") or 0.5
		local friction = get_prop(surfaceprop, "friction") or 0.5
		local metallic = 0.0

		if density > 6000 and audioreflectivity > 0.8 then
			metallic = 1.0
		elseif density > 4000 and audioreflectivity > 0.6 then
			metallic = 0.7
		end

		local roughness = 0.5
		roughness = roughness + (friction - 0.5) * 0.4
		roughness = roughness - (audioreflectivity - 0.5) * 0.3
		roughness = roughness - elasticity * 0.2
		return {math.clamp(roughness, 0.04, 1.0), metallic},
		{
			density = density,
			elasticity = elasticity,
			audioreflectivity = audioreflectivity,
			friction = friction,
		}
	end

	function vmt_material.GetSurfacePrior(vmt_path, vmt, model_surfaceprop)
		local class

		if vmt.surfaceprop then
			class = get_prop(vmt.surfaceprop, "surfaceprop_name")

			if class then class = class:lower() end

			class = class or get_prop(vmt.surfaceprop, "gamematerial")
		end

		if not class and FEATURES.detail_keywords and type(vmt.detail) == "string" then
			class = families.Find(file_path.GetFileNameFromPath(vmt.detail):lower())
		end

		if not class and FEATURES.model_surfaceprop then class = model_surfaceprop end

		if not class and FEATURES.path_keywords then class = families.Find(vmt_path) end

		local family = class and families.Find(class)
		local pbr = class and (surfaceprop_pbr[class] or (family and surfaceprop_pbr[family]))

		if not pbr and vmt.surfaceprop then
			pbr = estimate_pbr_from_properties(vmt.surfaceprop)
		end

		if not pbr then return nil end

		return {class = class, family = family, roughness = pbr[1], metallic = pbr[2]}
	end

	local function apply_surfaceprop_fallback(self, vmt, ctx)
		local name = ctx.class
		local pbr = surfaceprop_pbr[name] or (ctx.family and surfaceprop_pbr[ctx.family])

		if not pbr and vmt.surfaceprop then
			local properties
			pbr, properties = estimate_pbr_from_properties(vmt.surfaceprop)
			properties.name_not_found = name
			self.vmt_surfaceprop = properties
		end

		if not pbr then return end

		local roughness = pbr[1]
		local albedo = self:GetAlbedoTexture()
		local refl = albedo and albedo.reflectivity

		if refl then
			local avg = (refl[1] + refl[2] + refl[3]) / 3

			if avg > 0.05 then
				roughness = roughness * 0.6 + math.clamp(1.0 - math.sqrt(avg), 0.2, 0.95) * 0.4
			end
		end

		self:SetRoughnessMultiplier(roughness)
		set_estimated_metal(
			self,
			pbr[2] > 0.5 and
				vmt.translucent ~= 1 and
				vmt.additive ~= 1 and
				SURFACEPROP_METAL_VOTE or
				0.0
		)
	end

	local function apply_derived_roughness(self)
		if
			self:HasExplicitRoughnessTexture() or
			self.Refraction > 0 or
			self.Additive or
			self.Modulate
		then
			return
		end

		local base = self.RoughnessMultiplier
		local albedo = self:GetAlbedoTexture()

		if albedo then self:SetDerivedMetalAlbedo(1) end

		if self:GetNormalTexture() then
			self:SetDerivedRoughnessNormal(base * DERIVED_ROUGHNESS_NORMAL)
			self:SetDerivedRoughnessMetal(DERIVED_ROUGHNESS_METAL)

			if not albedo then self:SetDerivedSpecularCavity(DERIVED_SPECULAR_CAVITY) end
		end

		if not albedo then return end

		local generation = self.vmt_generation

		on_albedo_ready(self, albedo, function(texture)
			local refl = texture.reflectivity

			if not refl or not self:IsValid() or generation ~= self.vmt_generation then
				return
			end

			local lum = refl[1] * 0.2126 + refl[2] * 0.7152 + refl[3] * 0.0722
			self:SetDerivedRoughnessAlbedoMean(math.sqrt(lum))
			self:SetDerivedRoughnessAlbedo(base * DERIVED_ROUGHNESS_ALBEDO)
			self:SetDerivedRoughnessMetal(DERIVED_ROUGHNESS_METAL)
			self:SetDerivedSpecularCavity(DERIVED_SPECULAR_CAVITY)
		end)
	end

	local function apply_albedo_gain(self, ctx)
		local albedo = self:GetAlbedoTexture()

		if not albedo then return end

		local family = ctx.family

		if family == "metal" or family == "glass" or family == "water" then return end

		local generation = self.vmt_generation

		on_albedo_ready(self, albedo, function(texture)
			local refl = texture.reflectivity

			if not refl or not self:IsValid() or generation ~= self.vmt_generation then
				return
			end

			local lum = refl[1] * 0.2126 + refl[2] * 0.7152 + refl[3] * 0.0722
			local high = math.max(refl[1], refl[2], refl[3])

			if lum < 0.001 then return end

			local gain = families.GetAlbedoGain(family, lum, high)
			local color = self.ColorMultiplier:Copy()
			color.r, color.g, color.b = color.r * gain, color.g * gain, color.b * gain
			self:SetColorMultiplier(color)
		end)
	end

	local OVERRIDE_SRGB_SLOTS = {Albedo = true, Emissive = true}

	local function apply_texture_override(self, override, ctx)
		for slot, path in pairs(override.textures) do
			local load = OVERRIDE_SRGB_SLOTS[slot] and ctx.srgb or ctx.linear
			self["Set" .. slot .. "Texture"](self, load(path))
		end

		if override.textures.Metallic or override.textures.MetallicRoughness then
			self:SetMetallicMultiplier(1)
		end

		if override.properties then
			for name, value in pairs(override.properties) do
				self["Set" .. name](self, value)
			end
		end
	end

	function on_load_vmt(self, vmt)
		local private_prefix = self.private_prefix
		local srgb, linear = SRGBTexture, LinearTexture
		local defer = import("goluwa/render3d/material/bake.lua").enabled:Get()
		self.deferred_adjustments = defer and {} or nil

		if private_prefix or defer then
			srgb = function(path)
				return Texture.New{
					path = path,
					srgb = true,
					defer = defer,
					cache_key = private_prefix and private_prefix .. "srgb|" .. path,
				}
			end
			linear = function(path)
				return Texture.New{
					path = path,
					srgb = false,
					defer = defer,
					cache_key = private_prefix and private_prefix .. "linear|" .. path,
				}
			end
		end

		local class = nil

		if vmt.surfaceprop then
			class = get_prop(vmt.surfaceprop, "surfaceprop_name")

			if class then class = class:lower() end

			class = class or get_prop(vmt.surfaceprop, "gamematerial")
			self.vmt_surfaceprop = class
		end

		if not class and FEATURES.detail_keywords and type(vmt.detail) == "string" then
			class = families.Find(file_path.GetFileNameFromPath(vmt.detail):lower())
		end

		self.vmt_has_own_class = class ~= nil

		if not class and FEATURES.model_surfaceprop then
			class = self.model_surfaceprop
		end

		if not class and FEATURES.path_keywords then
			class = families.Find(self.vmt_path or "")
		end

		local ctx = {
			shader = vmt.shader:lower(),
			srgb = srgb,
			linear = linear,
			envmap = vmt.envmap ~= nil,
			phong = vmt.phong == 1,
			class = class,
			family = class and families.Find(class),
		}
		local shader = ctx.shader
		self:SetMetallicMultiplier(0)
		self:SetFlammability(FLAMMABILITY[class] or FLAMMABILITY[ctx.family] or 0.3)
		local acoustic = ACOUSTIC[get_acoustic_class(self, vmt)]

		if acoustic then
			local a, sc, r, w = acoustic.absorption, acoustic.scattering, acoustic.rain, acoustic.wind
			self:SetAcousticAbsorption(Vec3(a[1], a[2], a[3]))
			self:SetAcousticScattering(Vec3(sc[1], sc[2], sc[3]))
			self:SetAcousticDensity(acoustic.density)
			self:SetAcousticSurfaceMass(acoustic.surface_mass)
			self:SetAcousticRainEmission(Vec3(r[1], r[2], r[3]))
			self:SetAcousticWindEmission(Vec3(w[1], w[2], w[3]))
		end

		self:SetSurfaceType(surface_types.Translate(self.model_surfaceprop or class or "default"))
		vmt_material.ApplyWeathering(self)
		local override = Material.GetTextureOverride(self.vmt_path, vmt, self)
		local replaced = override and override.textures

		if replaced then
			apply_texture_override(self, override, ctx)
		else
			load_textures(self, vmt, ctx)
			local bumpmap = type(vmt.bumpmap) == "string" and
				vmt.bumpmap:lower():match("materials/(.-)%.vtf$")
			local height_cut = bumpmap and NORMAL_PARALLAX[bumpmap]

			if height_cut and self:GetNormalTexture() then
				self.height_shell = true
				generate_height(self, height_cut, bumpmap)
			end
		end

		if replaced then

		elseif shader == "eyes" then
			self:SetRoughnessMultiplier(EYE_ROUGHNESS)
			self.is_eye = true
			vmt_material.ApplyWeathering(self)
			local iris_size = self.vmt_variant and self.vmt_variant:match("^eyeball:(.+)")

			if self.vmt_variant == "iris" then
				self:SetAlbedoTexture(srgb(vmt.iris))
				self:SetAlphaTest(true)
				eye_material.ApplyHidden(self)
			elseif iris_size and vmt.iris then
				eye_material.Apply(
					self,
					{
						iris = srgb(vmt.iris),
						sclera = self:GetAlbedoTexture(),
						iris_size = tonumber(iris_size),
					}
				)
			end
		elseif shader == "pbr" then
			apply_pbr(self, vmt, ctx)
		elseif ctx.envmap or ctx.phong then
			if FEATURES.reflection then apply_reflection(self, vmt, ctx) end
		else
			if FEATURES.no_reflection_matte then self:SetSpecularMultiplier(0) end

			if FEATURES.surfaceprop_fallback then
				apply_surfaceprop_fallback(self, vmt, ctx)
			end
		end

		if not replaced then apply_parallax(self, vmt, ctx) end

		if not replaced and FEATURES.micro_detail and type(vmt.detail) == "string" then
			local scale = tonumber(vmt.detailscale) or MICRO_DETAIL_DEFAULT_SCALE
			self:SetMicroDetailTexture(ctx.linear(vmt.detail))
			self:SetMicroDetailTiling(Vec2(scale, scale))
			local blend = tonumber(vmt.detailblendfactor) or 1
			self:SetMicroDetailRoughness(MICRO_DETAIL_ROUGHNESS * blend)
			self:SetMicroDetailNormal(MICRO_DETAIL_NORMAL * blend)
		end

		if vmt.selfillum == 1 and not replaced then
			if vmt.selfillumtint then
				if typex(vmt.selfillumtint) == "vec3" then
					self:SetEmissiveMultiplier(Color(vmt.selfillumtint.x, vmt.selfillumtint.y, vmt.selfillumtint.z, 1))
				elseif typex(vmt.selfillumtint) == "color" then
					self:SetEmissiveMultiplier(Color(vmt.selfillumtint.r, vmt.selfillumtint.g, vmt.selfillumtint.b, 1))
				end
			end

			if vmt.selfillummask then
				self:SetEmissiveTexture(linear(vmt.selfillummask))
				self:SetAlbedoAlphaIsEmissive(false)
				local mask = get_mean_color(vmt.selfillummask)

				if mask then self:SetEmissiveMean(Color(mask, mask, mask, 1)) end
			else
				self:SetAlbedoAlphaIsEmissive(true)
				self:SetEmissiveAlphaFloor(SELFILLUM_ALPHA_FLOOR)
				local _, _, _, alpha = get_mean_color(type(vmt.basetexture) == "string" and vmt.basetexture or nil)

				if alpha then
					local mask = math.clamp((alpha - SELFILLUM_ALPHA_FLOOR) / (1 - SELFILLUM_ALPHA_FLOOR), 0, 1)
					self:SetEmissiveMean(Color(mask, mask, mask, 1))
				end
			end
		end

		local sky_window = vmt.selfillum == 1 and
			not replaced and
			type(vmt.basetexture) == "string" and
			SKY_WINDOWS[vmt.basetexture:lower():match("materials/(.-)%.vtf$")]

		if sky_window then
			self:SetSkyWindow(1)
			self:SetEmissiveMultiplier(Color(sky_window, sky_window, sky_window, 1))
			self:SetRoughnessMultiplier(SKY_WINDOW_ROUGHNESS)
			self:SetRoughnessMin(SKY_WINDOW_ROUGHNESS)
		end

		if vmt.selfillum_envmapmask_alpha == 1 then
			self:SetMetallicTextureAlphaIsEmissive(true)
		end

		if vmt.translucent == 1 then self:SetTranslucent(true) end

		if vmt.additive == 1 then
			self:SetAdditive(true)
			self:SetDisplayReferred(true)
			self:SetTranslucent(true)

			if UNLIT_SHADERS[shader] then self:SetUnlit(true) end
		end

		if shader == "decalmodulate" or shader == "modulate" then
			self:SetModulate(true)
			self:SetTranslucent(true)
		end

		if vmt.color or vmt.alpha then
			local tint = vmt.color
			local alpha = vmt.alpha or 1

			if typex(tint) == "vec3" then
				self:SetColorMultiplier(Color(tint.x, tint.y, tint.z, alpha))
			elseif tint then
				self:SetColorMultiplier(Color(tint.r, tint.g, tint.b, alpha))
			else
				self:SetColorMultiplier(Color(1, 1, 1, alpha))
			end
		end

		-- $color2 is what tints a model: a gamma colour. A TF2 item has its team or paint colour here, laid over the
		-- parts of the texture its alpha marks ($blendtintbybasealpha)
		if vmt.color2 then
			local tint, color = vmt.color2, self.ColorMultiplier:Copy()

			if typex(tint) == "vec3" then
				color.r, color.g, color.b = color.r * tint.x ^ 2.2, color.g * tint.y ^ 2.2, color.b * tint.z ^ 2.2
				self:SetColorMultiplier(color)
			elseif typex(tint) == "color" then
				color.r, color.g, color.b = color.r * tint.r ^ 2.2, color.g * tint.g ^ 2.2, color.b * tint.b ^ 2.2
				self:SetColorMultiplier(color)
			end
		end

		if typex(vmt.srgbtint) == "vec3" then
			local tint, color = vmt.srgbtint, self.ColorMultiplier:Copy()
			color.r, color.g, color.b = color.r * tint.x ^ 2.2, color.g * tint.y ^ 2.2, color.b * tint.z ^ 2.2
			self:SetColorMultiplier(color)
		end

		if FEATURES.refract and shader == "refract" then
			self:SetRefraction(1)
			self:SetIndexOfRefraction(1 + (vmt.refractamount or 0.5))
			self:SetRefractionThickness(0)
			self:SetSpecularMultiplier(1)

			if vmt.normalmap then self:SetNormalTexture(linear(vmt.normalmap)) end

			if vmt.normalmapalphaenvmapmask == 1 then
				self:SetNormalAlphaIsCoverage(true)
			end

			if vmt.refracttinttexture then
				self:SetAlbedoTexture(srgb(vmt.refracttinttexture))
			end

			local tint = vmt.refracttint

			if typex(tint) == "vec3" then
				self:SetColorMultiplier(Color(tint.x, tint.y, tint.z, 1))
			elseif type(tint) == "string" then
				local r, g, b = tint:match("{%s*(%S+)%s+(%S+)%s+(%S+)%s*}")

				if r then
					self:SetColorMultiplier(Color(tonumber(r) / 255, tonumber(g) / 255, tonumber(b) / 255, 1))
				end
			end
		end

		if vmt.alphatest == 1 then self:SetAlphaTest(true) end

		if vmt.alphatestreference then self:SetAlphaCutoff(vmt.alphatestreference) end

		if vmt.nocull then self:SetDoubleSided(true) end

		if vmt.ignorez == 1 or vmt.ignorez == true then self:SetIgnoreZ(true) end

		local file_name = file_path.GetFileNameFromPath(self.Name):lower()

		if
			FEATURES.grass_detection and
			(
				file_name:find("grass", 1, true) or
				(
					self.AlbedoTexture and
					Material.IsGrassTexture(self.AlbedoTexture)
				)
			)
		then
			self:SetScatterSet(import("goluwa/render3d/scatter/set.lua").GetGrass())
		end

		local is_glass = FEATURES.glass_override and
			self.Translucent and
			not self.Additive and
			(
				file_name:find("glass", 1, true) or
				(
					self.AlbedoTexture and
					Material.IsGlassTexture(self.AlbedoTexture)
				)
			)

		if is_glass then
			self:SetAdditive(false)
			self:SetRefraction(1)
			self:SetRefractionThickness(0)
			self:SetAlbedoAlphaIsEmissive(false)
			self:SetRoughnessTexture(nil)
			self:SetAlbedoTextureAlphaIsRoughness(false)
			self:SetNormalTextureAlphaIsRoughness(false)
			self:SetAlbedoLuminanceIsRoughness(false)
			self:SetMetallicFromRoughnessMask(false)
			self:SetRoughnessMin(0)
			self:SetRoughnessMax(1)
			self:SetMetallicMultiplier(0)
			self:SetRoughnessMultiplier(0.04)
			self:SetSpecularMultiplier(1)
		elseif not replaced and FEATURES.albedo_gain and OVERBRIGHT_SHADERS[shader] then
			apply_albedo_gain(self, ctx)
		end

		if
			not replaced and
			FEATURES.derived_roughness and
			not is_glass and
			shader ~= "eyes"
		then
			apply_derived_roughness(self)

			if self:GetAlbedoTexture() then
				self:SetDerivedSpecularRoughness(DERIVED_SPECULAR_ROUGHNESS)
			end
		end

		do
			local name = (class or "") .. " " .. (self.vmt_path or "")

			if FEATURES.sheen_cloth and has_word(name, CLOTH_WORDS) then
				self:SetSheen(SHEEN_CLOTH)
				self:SetSheenRoughness(SHEEN_ROUGHNESS)
			elseif FEATURES.sheen_rimlight and vmt.rimlight == 1 and vmt.rimmask ~= 1 then
				self:SetSheen(math.clamp(SHEEN_RIMLIGHT * (tonumber(vmt.rimlightboost) or 1), 0, 1))
				self:SetSheenRoughness(SHEEN_ROUGHNESS)
			end

			if
				FEATURES.thin_transmission and
				(
					vmt.alphatest == 1 or
					vmt.translucent == 1
				)
				and
				vmt.nocull and
				not is_glass and
				ctx.family ~= "metal" and
				has_word(name, THIN_WORDS, true)
			then
				self:SetDiffuseTransmission(THIN_TRANSMISSION)
			end

			if
				FEATURES.skin_subsurface and
				SKIN_CLASSES[class] and
				not is_glass and
				not self.Translucent and
				not self.AlphaTest and
				not has_word(name, CLOTH_WORDS)
				and
				not has_word(self.vmt_path or "", NOT_SKIN_WORDS)
			then
				for name, value in pairs(families.SKIN) do
					self["Set" .. name](self, value)
				end

				self:SetSubsurfaceSkinTone(1)

				if FEATURES.skin_roughness_floor and ctx.family ~= "metal" then
					self:SetRoughnessMin(math.max(self.RoughnessMin, SKIN_ROUGHNESS_FLOOR))
					self:SetRoughnessMax(math.max(self.RoughnessMax, SKIN_ROUGHNESS_FLOOR))
					self:SetRoughnessMultiplier(math.max(self.RoughnessMultiplier, SKIN_ROUGHNESS_FLOOR))
					self:SetSpecularMultiplier(SKIN_SPECULAR)
				end
			end

			if FEATURES.hair_specular and has_word(name, HAIR_WORDS) then
				self:SetSpecularMultiplier(HAIR_SPECULAR)
				self:SetRoughnessMin(math.max(self.RoughnessMin, HAIR_ROUGHNESS))
				self:SetRoughnessMax(math.max(self.RoughnessMax, HAIR_ROUGHNESS))
				self:SetRoughnessMultiplier(math.max(self.RoughnessMultiplier, HAIR_ROUGHNESS))
			end
		end

		if override and override.tint then
			local tint, color = override.tint, self.ColorMultiplier:Copy()
			color.r, color.g, color.b = color.r * tint.r, color.g * tint.g, color.b * tint.b
			self:SetColorMultiplier(color)
		end

		-- a Team Fortress 2 item's material that takes paint has the proxy that hands it the paint's colour
		if vmt.source_text and vmt.source_text:lower():find("itemtintcolor", 1, true) then
			self:SetPaintable(true)
		end

		material_proxies.Attach(self, vmt.source_text)
		self.source_meta = {
			engine = "source",
			path = vmt.fullpath,
			resolved_path = vmt.resolved_path,
			shader = vmt.shader,
			family = class,
			surfaceprop = self.vmt_surfaceprop,
			vmt = vmt.source_text:gsub("\r\n", "\n"),
		}
		import("goluwa/render3d/material/bake.lua").Request(self)
		local color = self.ColorMultiplier
		local flags = {}

		for _, name in ipairs{"Additive", "Modulate", "Translucent", "AlphaTest", "DoubleSided", "NoDraw"} do
			if self[name] then flags[#flags + 1] = name end
		end

		self:SetOriginalMaterial(
			string.format(
				"path: %s\nfile: %s\nshader: %s\nbasetexture: %s\nflags: %s\ncolor multiplier: %.3f %.3f %.3f %.3f\nfamily: %s\n\n%s",
				tostring(vmt.fullpath),
				tostring(vmt.resolved_path),
				tostring(vmt.shader),
				tostring(vmt.basetexture),
				table.concat(flags, " "),
				color.r,
				color.g,
				color.b,
				color.a,
				tostring(class),
				tostring(vmt.source_text)
			)
		)
	end
end

local blacklist = {
	"^surfaceprop",
	"^detail$",
	"transform$",
	"^fullpath$",
	"^resolved_path$",
	"^source_text$",
	"^treesway",
	"^%%compile",
	"^%%keywords",
}

local function is_blacklisted(key)
	for _, pattern in ipairs(blacklist) do
		if key:match(pattern) then return true end
	end

	return false
end

local function track_vmt(tbl, prefix)
	prefix = prefix or ""

	for k, v in pairs(tbl) do
		local full_key = prefix .. k

		if not is_blacklisted(full_key) then
			vmt_stats.seen[full_key] = (vmt_stats.seen[full_key] or 0) + 1

			if type(v) ~= "table" then
				vmt_stats.values[full_key] = vmt_stats.values[full_key] or {}
				vmt_stats.values[full_key][tostring(v)] = true
			end
		end
	end

	return setmetatable(
		{},
		{
			__index = function(_, k)
				local full_key = prefix .. k

				if not is_blacklisted(full_key) then
					vmt_stats.used[full_key] = (vmt_stats.used[full_key] or 0) + 1
				end

				local val = tbl[k]

				if type(val) == "table" then return track_vmt(val, full_key .. ".") end

				return val
			end,
			__newindex = function(_, k, v)
				tbl[k] = v
			end,
			__pairs = function()
				return pairs(tbl)
			end,
		}
	)
end

vmt_stats = vmt_stats or {
	seen = {},
	used = {},
	values = {},
}

function vmt_material.GetStats()
	return vmt_stats
end

function vmt_material.Apply(material, vmt)
	material:ResetToDefaults()
	material.vmt_generation = (material.vmt_generation or 0) + 1
	material.bake_generation = material.vmt_generation
	material.bake_name = material.vmt_path
	material.vmt_surfaceprop = nil
	material.has_uv_transform = nil
	material.proxy_frame = nil
	material.Error = nil
	material_proxies.Detach(material)
	material.vmt = vmt
	on_load_vmt(material, track_vmt(vmt))
end

do
	-- how each surface class weathers: grime is how readily it takes dirt (glazed, metal and glass surfaces hold little),
	-- moss how readily growth takes hold, chipping how much paint flakes off it; classes not listed (flesh, foliage,
	-- water, snow, ice, weapons) stay clean
	local WEATHERING = {
		concrete = {grime = 1, moss = 1},
		brick = {grime = 1, moss = 1},
		rock = {grime = 1, moss = 1},
		boulder = {grime = 1, moss = 1},
		asphalt = {grime = 0.9, moss = 0.6},
		dirt = {grime = 1, moss = 1},
		mud = {grime = 1, moss = 1},
		sand = {grime = 0.6, moss = 0.3},
		gravel = {grime = 1, moss = 0.8},
		grass = {grime = 0.6, moss = 1},
		drywall = {grime = 0.9, moss = 0.5, chipping = 0.6},
		ceiling_tile = {grime = 0.7, moss = 0.2},
		tile = {grime = 0.5, moss = 0.6},
		pottery = {grime = 0.5, moss = 0.4},
		porcelain = {grime = 0.3, moss = 0.1},
		wood = {grime = 0.8, moss = 0.5, chipping = 0.3},
		metal = {grime = 0.5, moss = 0, chipping = 0.4},
		chainlink = {grime = 0.4, moss = 0},
		ladder = {grime = 0.5, moss = 0, chipping = 0.4},
		carpet = {grime = 0.9, moss = 0},
		cardboard = {grime = 0.9, moss = 0.2},
		plastic = {grime = 0.3, moss = 0},
		rubber = {grime = 0.5, moss = 0},
		glass = {grime = 0.2, moss = 0},
	}
	local CLEAN = {grime = 0, moss = 0}

	-- the cavity the grime settles in comes from the material bake (it sets TextureCavity when it applies), since
	-- source roughness textures hold no depth
	function vmt_material.ApplyWeathering(material)
		local surface = material:GetSurfaceType()
		-- eyes are kept clean by blinking
		local weathering = material.is_eye and
			CLEAN or
			WEATHERING[surface] or
			WEATHERING[surface:match("^(%a+)_")] or
			CLEAN
		material:SetGrime(weathering.grime)
		material:SetMoss(weathering.moss)
		material:SetChipping(weathering.chipping or 0)
	end
end

function vmt_material.SetModelSurfaceProperty(material, name)
	if not name or material.model_surfaceprop then return end

	material.model_surfaceprop = name:lower()
	material:SetSurfaceType(surface_types.Translate(material.model_surfaceprop))
	vmt_material.ApplyWeathering(material)

	if material.vmt and not material.vmt_has_own_class then
		vmt_material.Apply(material, material.vmt)
	end
end

function vmt_material.UpdateHeightShell(material)
	if
		material.height_shell and
		material.shell_tile_meters and
		material:GetHeightTexture()
	then
		material:SetHeightShell(material:GetHeightScale() * material.shell_tile_meters)
	end
end

function vmt_material.FromVMT(path, private_prefix, variant)
	local cache_key = get_vmt_cache_key(path)
	local material_key = variant and cache_key .. "|" .. variant or cache_key

	if not private_prefix then
		local alias = Material.path_aliases[material_key]

		if alias then return select(2, Material.GetOverrideFromPath(alias)) end

		local cached_material = vmt_material_cache[material_key]

		if cached_material then
			Material.RecordCacheRequest("vmt", material_key, cached_material)
			return cached_material
		end
	end

	local self = Material.New()
	self:SetName(path)
	self.vmt_path = cache_key
	self.vmt_variant = variant
	self.private_prefix = private_prefix

	if not private_prefix then
		self.upload_cache_key = material_key
		vmt_material_cache[material_key] = self
	end

	live_materials[self] = true
	local cb = vmt_loader.Load(cache_key, function(vmt)
		vmt_material.Apply(self, vmt)
	end, function(err)
		print("Material error for " .. cache_key .. ": " .. err)
		self:SetError(err)
	end)

	if tasks.GetActiveTask() then cb:TryGet() end

	if not private_prefix then
		Material.RecordCacheRequest("vmt", material_key, self)
	end

	return self
end

function vmt_material.Reload(material)
	vmt_loader.Load(material.vmt_path, function(vmt)
		vmt_material.Apply(material, vmt)
	end, function(err)
		logn("vmt reload failed for ", material.vmt_path, ": ", err)
	end)
end

function vmt_material.GetLiveMaterials()
	return live_materials
end

function vmt_material.ReloadPath(vmt_path)
	for material in pairs(live_materials) do
		if material.vmt_path == vmt_path then vmt_material.Reload(material) end
	end
end

function vmt_material.ReloadAll()
	for material in pairs(live_materials) do
		vmt_material.Reload(material)
	end
end

function vmt_material.Release(material)
	local prefix = material.private_prefix
	local fallback_image = Texture.GetFallback().image

	for _, info in ipairs(material:GetTextures()) do
		local texture = info.texture

		if
			texture:IsValid() and
			texture.cache_key and
			texture.cache_key:starts_with(prefix) and
			texture.image ~= fallback_image
		then
			texture:Remove()
		end
	end

	material:Remove()
end

do
	local reload_paths = {
		["lua/source_loader/vmt_material.lua"] = true,
		["lua/source_loader/material_proxies.lua"] = true,
		["lua/source_loader/vmt.lua"] = true,
	}

	event.AddListener("ModulesReloaded", "vmt_material", function(paths)
		for _, path in ipairs(paths) do
			if reload_paths[path] then
				vmt_material.ReloadAll()
				return
			end
		end
	end)
end

Material.RegisterOverrideLoader(".vmt", function(path)
	return nil, vmt_material.FromVMT(path)
end)

local static_geometry = import("goluwa/static_world/static_geometry.lua")
static_geometry.material_source = {
	FromTexture = function(texname)
		return vmt_material.FromVMT("materials/" .. texname .. ".vmt")
	end,
	UpdateHeightShell = vmt_material.UpdateHeightShell,
}
return vmt_material
