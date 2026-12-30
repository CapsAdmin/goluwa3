-- the sliders for the shape of a face, which are settings of a build next to those of the body (makehuman.Sliders). The shapes
-- are in the file of the face (face.lua), models/body/source/makehuman.py of goluwa-assets has what each is in makehuman. Those
-- of its skin have no shape, head_skin.lua makes that, and hair/colors.lua the color of the hair
local face_shapes = {}
-- what a random face has of each slider in most cases is up to about this much, from 0
local SPREAD = 0.36
-- the part a slider is of is the first word. A number after a name is its own SPREAD. + is for those that are listed first,
-- and > for those that only go up from 0. What is after = is how much there is of it when a build does not say it: the face of makehuman looks
-- angry with the corners of its mouth hanging down and thin brows with a high arch. head_forms.lua and
-- head_reshape.lua make the shape of those with *, they are not in the file. Those with ~ have no shape either,
-- and those with & only change the hairs of the brows and the lashes (hair/eyebrows.lua, hair/eyelashes.lua)
local LIST = [[
+>age 0
+>african 0
+>asian 0
+skin_tone 0 =0.3
+skin_warmth 0.25 =0.15
+skin_redness 0.35
+skin_lips 0.35
+>skin_blush 0
+>skin_smooth 0
+>skin_freckles 0.3
+>skin_moles 0.35
+skin_wrinkles 0.12
+skin_sockets 0.4
+>skin_stubble 0.5
hair_dark 0
>hair_red 0
>hair_grey 0
+head_fat 0.35
*+head_forms 0.35
*+head_size 0
*>head_smooth 0
+head_width
+head_height 0.25
*head_top_width 0
*head_nape 0
*head_neck_top 0
*head_neck_front 0
head_depth 0.35
head_back 0.35
head_angle
>head_oval
>head_round
>head_rectangular
>head_square 0.3
>head_triangular 0.3
>head_heart
>head_diamond
head_double_chin 0.25
+forehead_height
forehead_forward
forehead_bulge 0.3
forehead_temples
+brows_height
+brows_forward
brows_angle 0.25
*+brows_ridge 0.45
~brows_dark 0
&brows_thickness 0.32
&brows_taper 0.28 =-0.4
&brows_inner_end 0.25 =-0.3
&brows_outer_end 0.25
&brows_hair_height 0.12
&brows_arch 0.28 =-0.4
&brows_tail 0.25
&brows_density 0.3
&brows_fine 0.3
&brows_curl 0
&>brows_trim 0
&brows_trim_lower 0
&brows_trim_upper 0
&brows_trim_arch 0
&brows_trim_start 0
&brows_trim_tail 0
+eyes_size 0.3
*+eyes_ball_size 0
*eyes_ball_apart 0
*+eyes_turn 0
*eyes_iris_size 0
*eyes_lid_thickness 0
*eyes_corner_taper 0
*>eyes_corner_sharp 0
*eyes_upper_round 0
*eyes_lower_round 0
*eyes_lower_outer 0
*eyes_rim_width 0
*eyes_upper_rim 0
*eyes_lower_rim 0
*eyes_lid_height 0
+~eyes_color 0
~eyes_vivid 0
~eyes_dark 0
~eyes_ring_color 0
~eyes_pupil_size 0
~eyes_lid_redness 0
+eyes_apart
eyes_height 0.3
eyes_open_inner 0.25
+eyes_open 0.25
eyes_open_outer 0.25
eyes_inner_corner 0.3
+eyes_outer_corner 0.35
eyes_inner_width 0.25
eyes_outer_width 0.25
eyes_epicanthus 0.3
eyes_fold 0.35
eyes_fold_height 0.35
eyes_fold_angle 0.35
eyes_bags 0.3
eyes_bags_depth 0.3
eyes_bags_height 0.3
&eyes_lash_length 0.2
&eyes_lash_density 0.25
&eyes_lash_curl 0.25
&eyes_lash_angle 0
~eyes_lash_thickness 0.2
+nose_length 0.28
+nose_width 0.28
+nose_depth 0.22
nose_height 0.2
nose_forward 0.2
nose_size 0.25
nose_bridge_width
*nose_root_forward 0
*nose_root_width 0
*nose_bridge_sharp 0
nose_middle_width
nose_lower_width
nose_tip_width 0.28
+nose_tip_height 0.3
*+nose_tip_turn 0
nose_base 0.22
+nose_curve 0.28
nose_hump 0.25
nose_greek 0.25
nose_compression 0.25
nose_nostrils_width 0.35
nose_nostrils_angle 0.25
*nose_nostrils_size 0
nose_flaring 0.35
nose_septum 0.2
+mouth_width
mouth_thickness 0.3
mouth_depth 0.3
+mouth_height 0.35
mouth_forward 0.3
mouth_corners 0.3 =0.5
*+mouth_line 0 =-0.4
*>mouth_upper_slant 0
*+mouth_upper_turn 0
+mouth_upper_height
mouth_upper_width 0.3
mouth_upper_volume
mouth_upper_middle 0.25
mouth_upper_ends 0.25
+mouth_lower_height
mouth_lower_width 0.3
mouth_lower_volume
mouth_lower_middle 0.25
mouth_lower_ends 0.25
mouth_bow
mouth_bow_width
mouth_philtrum
mouth_dimples 0.35
mouth_laugh_lines 0.3
+chin_height
+chin_width
*chin_sides 0
*chin_flat 0
+chin_forward
chin_cleft 0.35
+chin_jaw_width
*chin_jaw_taper 0
*chin_jaw_edge 0
*+chin_jaw_muscle 0.45
chin_jaw_drop 0.3
chin_underbite 0.25
>chin_triangle 0.35
+cheeks_volume
+cheeks_bones
*+cheeks_hollow 0.45
cheeks_inner 0.35
cheeks_height 0.35
+ears_size 0.28
ears_height 0.25
ears_depth 0.35
ears_up 0.35
ears_forward 0.35
ears_angle 0.28
ears_wing 0.28
ears_flap
ears_lobe
ears_pointed 0.15
ears_round 0.35
uneven_nose 0.12
uneven_mouth 0.12
uneven_brows_1 0.25
uneven_brows_2 0.25
uneven_cheeks_1 0.25
uneven_cheeks_2 0.25
uneven_ears_1 0.25
uneven_ears_2 0.25
uneven_ears_3 0.25
uneven_ears_4 0.25
uneven_eyes_1 0.2
uneven_eyes_2 0.2
uneven_eyes_3 0.2
uneven_eyes_4 0.2
uneven_eyes_5 0.2
uneven_eyes_6 0.2
uneven_eyes_7 0.2
uneven_eyes_8 0.2
uneven_jaw_1 0.2
uneven_jaw_2 0.2
uneven_jaw_3 0.2
uneven_mouth_1 0.2
uneven_mouth_2 0.2
uneven_nose_1 0.2
uneven_nose_2 0.2
uneven_nose_3 0.2
uneven_nose_4 0.2
uneven_temples_1 0.25
uneven_temples_2 0.25
uneven_skull_1 0.25
uneven_skull_2 0.25
]]
-- what is after = in LIST for one of the bodies. The man of makehuman is as much of one as there can be, with a heavy brow bone low over the
-- eyes, which its brows are placed on. These are halfway to somebody average
local BODY_DEFAULTS = {
	male = {
		brows_height = 0.9,
		brows_ridge = -0.6,
		brows_forward = -0.4,
		brows_angle = 0.45,
		brows_thickness = -0.3,
		brows_hair_height = 0.5,
		brows_density = -0.1,
		eyes_open = 0.2,
		eyes_size = 0.15,
		chin_jaw_width = -0.25,
		cheeks_hollow = -0.2,
		mouth_width = 0.1,
		nose_width = -0.15,
		head_width = -0.1,
	},
}
-- the setting whose number picks a random face that the sliders are added to, 0 for none
face_shapes.Seed, face_shapes.MostSeed = "face_seed", 9999
-- how much further one side goes than the other in an expression of a random face, at most
local BIAS = 0.16
-- {key, part, name, is_main, is_skin, is_drawn, is_hair, lowest, spread, default}, is_skin for those without a shape, in the order they are listed
face_shapes.Sliders = {}
-- by key
local by_key = {}

for line in LIST:gmatch("[^\n]+") do
	local flags, key, spread, default = line:match("^([+>*~&]*)(%S+)%s*([^%s=]*)%s*=?(%S*)$")
	local part, name = key:match("^(%a+)_(.+)$")
	local info = {
		key = key,
		part = part or "face",
		name = (name or key):gsub("_", " "),
		is_skin = part == "skin" or part == "hair" or flags:find("~", 1, true) ~= nil,
		is_drawn = flags:find("*", 1, true) ~= nil,
		is_hair = flags:find("&", 1, true) ~= nil,
		is_main = flags:find("+", 1, true) ~= nil,
		lowest = flags:find(">", 1, true) and 0 or -1,
		spread = tonumber(spread) or SPREAD,
		default = tonumber(default) or 0,
	}
	table.insert(face_shapes.Sliders, info)
	by_key[key] = info
end

-- a number from 0 to 1 that is always the same for a name and a seed, so that a face stays the same when there are more sliders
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
	local seed = math.floor(tonumber(build[face_shapes.Seed]) or 0)
	return seed > 0 and seed or nil
end

-- how much there is of a slider in a build of a body that does not say it, 0 for what is no slider of the face
function face_shapes.GetDefault(key, body)
	local own = BODY_DEFAULTS[body]
	return own and own[key] or by_key[key] and by_key[key].default or 0
end

-- how much there is of a slider in a build, with that of its random face
function face_shapes.Get(build, key)
	local info = assert(by_key[key], key)
	local value, seed = build[key] or face_shapes.GetDefault(key, build.body), get_seed(build)

	if seed then
		-- those that only go up are there in half of the faces
		value = value + get_offset(key, seed) * info.spread * 1.7
	end

	return math.max(math.min(value, 1), info.lowest)
end

-- from -1 to 1, mostly near 0, for something of a random face that has no slider, 0 for others
function face_shapes.GetVariation(build, name)
	local seed = get_seed(build)
	return seed and get_offset(name, seed) or 0
end

-- how much further than the other side an expression goes on this one, 1 for as far. side is "R" or "L"
function face_shapes.GetBias(build, name, side)
	local seed = get_seed(build)

	if not seed then return 1 end

	return 1 + get_offset(name, seed) * BIAS * (side == "R" and 1 or -1)
end

-- a build without what only changes the materials, so that the model of it is the same with others (dressing.GetMaterial)
function face_shapes.RemoveLooks(build)
	local out = {}

	for key, value in pairs(build) do
		if not (by_key[key] and by_key[key].is_skin) then out[key] = value end
	end

	return out
end

-- a build without a face of its own, for the body below the head of another model
function face_shapes.Remove(build)
	local out = {}

	for key, value in pairs(build) do
		if not by_key[key] and key ~= face_shapes.Seed then out[key] = value end
	end

	return out
end

return face_shapes
