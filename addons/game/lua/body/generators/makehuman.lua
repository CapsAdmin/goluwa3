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
local ranges = {muscle = {0, 1}, weight = {0, 1}}
-- the settings as they are listed, by the part of the body they start with
local order = {"body", "outfit", "muscle", "weight", "beard"}

local function add_slider(key, from)
	defaults[key], ranges[key] = face_shapes.GetDefault(key, defaults.body), {from or -1, 1}
	order[#order + 1] = key
end

for _, region in ipairs(makehuman.Regions) do
	add_slider(region .. "_muscle")
	add_slider(region .. "_weight")
end

for _, key in ipairs(makehuman.Sliders) do
	add_slider(key, key == "torso_lift" and 0 or nil)
end

defaults[face_shapes.Seed], ranges[face_shapes.Seed] = 0, {0, face_shapes.MostSeed}
order[#order + 1] = face_shapes.Seed

for _, info in ipairs(face_shapes.Sliders) do
	add_slider(info.key, info.lowest)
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

local function build(config, finest)
	local outfit = config.outfit ~= NONE and
		dressing.Resolve(files.Outfits:Read(config.outfit)) or
		nil
	local parts, extra = dressing.Build(
		config,
		outfit,
		{is_suit = get_is_suit(config.body), has_head = true, finest = finest}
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
		ranges = ranges,
		order = order,
		choices = {
			body = function()
				return shape.Bodies
			end,
			beard = function()
				return dressing.BuildChoices.beard
			end,
			outfit = function()
				local names = files.GetNames(files.Outfits)
				table.insert(names, 1, NONE)
				return names
			end,
		},
		data = data,
		assets = assets,
		fallback = "placeholder",
		build = function(config)
			local parts, extra = build(config)

			-- the id is only for the preview, a model with it could not be cached
			for i, part in ipairs(parts) do
				parts[i] = {mesh = part.mesh, material = part.material}
			end

			parts.skeleton = body_skeleton.New(config.body, extra)
			return parts
		end,
		preview = function()
			local config = table.copy(defaults)
			-- nothing about it is random
			config.seed = nil
			return import("lua/body/build_preview.lua").New(config, function(config)
				return build(config, true)
			end)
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
