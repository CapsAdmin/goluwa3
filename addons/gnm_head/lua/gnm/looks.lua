-- what is on a person that has no shape: the skin, the hair and the eyes, as settings of a build from -1 to 1. A build is a table with those that
-- are not as most have them, `body` ("male" or "female") and `face_seed`, the number of somebody random they are added to
local looks = {}
-- the setting whose number picks somebody random, 0 for nobody
looks.Seed, looks.MostSeed = "face_seed", 9999
-- what somebody random has of each in most cases is up to about this much, from 0
local SPREAD = 0.36
-- > is for those that only go up from 0, and ~ for those that only change materials. A number after a name is its own SPREAD, and what is after = is how much there is
-- of it when a build does not say it. The first six are of the shape too, see figure.lua
local LIST = [[
>age 0
>african 0
>asian 0
>style_amount 0
style_feminine 0 =-1
>bulk 0
~skin_tone 0 =0.3
~skin_warmth 0.25 =0.15
~skin_redness 0.35
~skin_lips 0.35
>~skin_blush 0
>~skin_smooth 0
>~skin_freckles 0.3
>~skin_moles 0.35
~skin_wrinkles 0.12
~skin_sockets 0.4
>~skin_stubble 0.5
~skin_nostrils 0
~skin_nostrils_size 0
~hair_dark 0
>~hair_red 0
>~hair_grey 0
~brows_dark 0
brows_thickness 0.32
brows_taper 0.28 =-0.4
brows_inner_end 0.25 =-0.3
brows_outer_end 0.25
brows_hair_height 0.12
brows_arch 0.28 =-0.4
brows_tail 0.25
brows_density 0.3
brows_fine 0.3
brows_curl 0
>brows_trim 0
brows_trim_lower 0
brows_trim_upper 0
brows_trim_arch 0
brows_trim_start 0
brows_trim_tail 0
eyes_iris_size 0
~eyes_color 0
~eyes_vivid 0
~eyes_dark 0
~eyes_ring_color 0
~eyes_pupil_size 0
~eyes_lid_redness 0
>~eyes_lid_line 0
>~eyes_lid_shade 0
~eyes_lid_width 0
>~eyes_fold 0
~eyes_fold_height 0
~eyes_fold_soft 0
>~eyes_pouch 0
~eyes_pouch_size 0
eyes_lash_length 0.2
eyes_lash_density 0.25
eyes_lash_curl 0.25
eyes_lash_angle 0
~eyes_lash_thickness 0.2
]]
-- what is after = in LIST for one of the bodies
local BODY_DEFAULTS = {
	male = {brows_thickness = -0.3, brows_density = -0.1},
	female = {style_feminine = 1},
}
-- {key, part, name, lowest, spread, default, is_material}, in the order they are listed
looks.Sliders = {}
local by_key = {}

for line in LIST:gmatch("[^\n]+") do
	local flags, key, spread, default = line:match("^([>~]*)(%S+)%s*([^%s=]*)%s*=?(%S*)$")
	local part, name = key:match("^(%a+)_(.+)$")
	local info = {
		key = key,
		part = part or "face",
		name = (name or key):gsub("_", " "),
		lowest = flags:find(">", 1, true) and 0 or -1,
		is_material = flags:find("~", 1, true) ~= nil,
		spread = tonumber(spread) or SPREAD,
		default = tonumber(default) or 0,
	}
	table.insert(looks.Sliders, info)
	by_key[key] = info
end

-- a number from 0 to 1 that is always the same for a name and a seed, so that a face stays the same when there are more settings
local function get_random(name, seed)
	local hash = seed % 2147483647 + 1

	for i = 1, #name do
		hash = (hash * 48271 + name:byte(i) * 7919) % 2147483647
	end

	for _ = 1, 3 do
		hash = hash * 48271 % 2147483647
	end

	return hash / 2147483647
end

-- from -1 to 1, mostly near 0
local function get_offset(name, seed)
	local sum = 0

	for i = 1, 3 do
		sum = sum + get_random(name .. i, seed)
	end

	return sum / 1.5 - 1
end

local function get_seed(build)
	local seed = math.floor(tonumber(build[looks.Seed]) or 0)
	return seed > 0 and seed or nil
end

-- how much there is of a setting in a build of a body that does not say it, 0 for what is none of them
function looks.GetDefault(key, body)
	local own = BODY_DEFAULTS[body]
	return own and own[key] or by_key[key] and by_key[key].default or 0
end

-- how much there is of a setting in a build, with that of its random face
function looks.Get(build, key)
	local info = assert(by_key[key], key)
	local value, seed = build[key] or looks.GetDefault(key, build.body), get_seed(build)

	if seed then
		-- those that only go up are there in half of the faces
		value = value + get_offset(key, seed) * info.spread * 1.7
	end

	return math.max(math.min(value, 1), info.lowest)
end

-- from -1 to 1, mostly near 0, for something of a random face that has no setting, 0 for others
function looks.GetVariation(build, name)
	local seed = get_seed(build)
	return seed and get_offset(name, seed) or 0
end

-- a build without what only changes the materials, so that the model of it is the same with others (GetMaterial of lua/body/dressing.lua)
function looks.RemoveMaterials(build)
	local out = {}

	for key, value in pairs(build) do
		if not (by_key[key] and by_key[key].is_material) then out[key] = value end
	end

	return out
end

return looks
