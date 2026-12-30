local body = import("lua/body/body.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local makehuman = import("lua/body/makehuman.lua")
local face = import("lua/body/face.lua")
local eyes = import("lua/body/eyes.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local head_skin = import("lua/body/head_skin.lua")
local dressing = import("lua/body/dressing.lua")
local files = import("lua/body/garment_files.lua")
local shape = import("lua/body/shape.lua")
-- where the suit ends: up from the wrist, from where the neck starts, and on the shin
local CUFF, COLLAR, SOCK = 0.09, -0.035, 0.14
-- in the suit instead of an outfit
local NONE = "none"
local defaults = {
	body = "male",
	muscle = 0.65,
	weight = 0.5,
	outfit = NONE,
	beard = dressing.None,
}

local function add_slider(key)
	defaults[key] = face_shapes.GetDefault(key, defaults.body)
end

for _, region in ipairs(makehuman.Regions) do
	add_slider(region .. "_muscle")
	add_slider(region .. "_weight")
end

for _, key in ipairs(makehuman.Sliders) do
	add_slider(key)
end

defaults[face_shapes.Seed] = 0

for _, info in ipairs(face_shapes.Sliders) do
	add_slider(info.key)
end

local function get_is_suit(body)
	local figure = shape.Get(body)
	local J, along = figure.Joints, figure.LowerArm.Local
	local cuff, collar = along(unpack(J.wrist)) - CUFF, J.neck[2] + COLLAR
	return function(x, y, z)
		z = math.abs(z)
		return math.min(
			y - SOCK,
			collar + z * 0.6 - (x + 0.05) * 0.3 - y,
			z > J.elbow[3] and cuff - along(x, y, z) or 1
		)
	end
end

local function build(config)
	local outfit = config.outfit ~= NONE and
		dressing.Resolve(files.Outfits:Read(config.outfit)) or
		nil
	local parts, extra = dressing.Build(
		config,
		outfit,
		{is_suit = get_is_suit(config.body), has_head = true}
	)

	for _, part in ipairs(parts) do
		part.material = body.GetMaterial(part.material)
	end

	return parts, extra
end

local assets = {makehuman.Path, face.Path, eyes.Textures.fibers, eyes.Textures.veins}

for _, name in ipairs(shape.Bodies) do
	for _, path in ipairs(head_skin.GetAssets(name)) do
		table.insert(assets, path)
	end
end

-- all that an outfit can be made of
local data = {eyes.ShapeSource}

for _, kind in ipairs{files.Outfits, files.Garments} do
	for _, name in ipairs(files.GetNames(kind)) do
		data[#data + 1] = kind:GetPath(name)
	end
end

body.AddGenerator(
	"makehuman",
	{
		category = "characters",
		defaults = defaults,
		data = data,
		assets = assets,
		fallback = "placeholder",
		build = function(config)
			local parts, extra = build(config)

			-- a model with more than this in its parts could not be cached
			for i, part in ipairs(parts) do
				parts[i] = {mesh = part.mesh, material = part.material}
			end

			parts.skeleton = body_skeleton.New(config.body, extra)
			return parts
		end,
	}
)

for name, config in pairs{
	makehuman = {},
	makehuman_dressed = {outfit = "t_shirt"},
	makehuman_strong = {muscle = 1, weight = 0.55, outfit = "t_shirt"},
	makehuman_heavy = {muscle = 0.45, weight = 0.95, outfit = "t_shirt"},
	makehuman_thin = {muscle = 0.25, weight = 0.1, outfit = "t_shirt"},
	makehuman_female = {body = "female", muscle = 0.5},
	makehuman_female_dressed = {body = "female", muscle = 0.5, outfit = "t_shirt"},
} do
	-- the defaults are those of a man
	for _, info in ipairs(config.body and face_shapes.Sliders or {}) do
		config[info.key] = face_shapes.GetDefault(info.key, config.body)
	end

	body.AddPreset("characters", name, "makehuman", config)
end
