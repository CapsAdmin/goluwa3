local body = import("lua/body/body.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local makehuman = import("lua/body/makehuman.lua")
local dressing = import("lua/body/dressing.lua")
local files = import("lua/body/garment_files.lua")
local shape = import("lua/body/shape.lua")
-- where the suit ends: along the forearm, on the neck and on the shin
local CUFF, COLLAR, SOCK = 0.2, 1.53, 0.14
-- in the suit instead of an outfit
local NONE = "none"
local defaults = {muscle = 0.65, weight = 0.5, outfit = NONE}
local ranges = {muscle = {0, 1}, weight = {0, 1}}

for _, region in ipairs(makehuman.Regions) do
	for _, what in ipairs{"_muscle", "_weight"} do
		defaults[region .. what] = 0
		ranges[region .. what] = {-1, 1}
	end
end

local function is_suit(x, y, z)
	z = math.abs(z)
	local cuff = z > 0.3 and shape.LowerArm.Local(x, y, z) - CUFF or -1
	return math.min(y - SOCK, COLLAR + z * 0.6 - (x + 0.05) * 0.3 - y, -cuff)
end

local function build(config, finest)
	local outfit = config.outfit ~= NONE and
		dressing.Resolve(files.Outfits:Read(config.outfit)) or
		nil
	local parts, extra = dressing.Build(config, outfit, {is_suit = is_suit, has_head = true, finest = finest})

	for _, part in ipairs(parts) do
		part.material = body.GetMaterial(part.material)
	end

	return parts, extra
end

-- all that an outfit can be made of
local data = {}

for _, kind in ipairs{files.Outfits, files.Garments, files.Bodies} do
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
		choices = {
			outfit = function()
				local names = files.GetNames(files.Outfits)
				table.insert(names, 1, NONE)
				return names
			end,
		},
		data = data,
		assets = {makehuman.Path},
		fallback = "human",
		build = function(config)
			local parts, extra = build(config)
			parts.skeleton = body_skeleton.New(extra)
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
} do
	body.AddPreset("characters", name, "makehuman", config)
end
