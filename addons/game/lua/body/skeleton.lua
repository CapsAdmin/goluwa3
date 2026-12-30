local ffi = require("ffi")
local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
-- the bones of the Source player models as they are bound, so that their clips, weapons and outfits fit our bodies. Both bodies
-- have the same bones: name and parent, the first is 0
local NAMES = [[
	ValveBiped.Bip01_Pelvis -1
	ValveBiped.Bip01_Spine 0
	ValveBiped.Bip01_Spine1 1
	ValveBiped.Bip01_Spine2 2
	ValveBiped.Bip01_Spine4 3
	ValveBiped.Bip01_Neck1 4
	ValveBiped.Bip01_Head1 5
	ValveBiped.forward 6
	ValveBiped.Bip01_R_Clavicle 4
	ValveBiped.Bip01_R_UpperArm 8
	ValveBiped.Bip01_R_Forearm 9
	ValveBiped.Bip01_R_Hand 10
	ValveBiped.Anim_Attachment_RH 11
	ValveBiped.Bip01_L_Clavicle 4
	ValveBiped.Bip01_L_UpperArm 13
	ValveBiped.Bip01_L_Forearm 14
	ValveBiped.Bip01_L_Hand 15
	ValveBiped.Anim_Attachment_LH 16
	ValveBiped.Bip01_R_Thigh 0
	ValveBiped.Bip01_R_Calf 18
	ValveBiped.Bip01_R_Foot 19
	ValveBiped.Bip01_R_Toe0 20
	ValveBiped.Bip01_L_Thigh 0
	ValveBiped.Bip01_L_Calf 22
	ValveBiped.Bip01_L_Foot 23
	ValveBiped.Bip01_L_Toe0 24
	ValveBiped.Bip01_L_Finger4 16
	ValveBiped.Bip01_L_Finger41 26
	ValveBiped.Bip01_L_Finger42 27
	ValveBiped.Bip01_L_Finger3 16
	ValveBiped.Bip01_L_Finger31 29
	ValveBiped.Bip01_L_Finger32 30
	ValveBiped.Bip01_L_Finger2 16
	ValveBiped.Bip01_L_Finger21 32
	ValveBiped.Bip01_L_Finger22 33
	ValveBiped.Bip01_L_Finger1 16
	ValveBiped.Bip01_L_Finger11 35
	ValveBiped.Bip01_L_Finger12 36
	ValveBiped.Bip01_L_Finger0 16
	ValveBiped.Bip01_L_Finger01 38
	ValveBiped.Bip01_L_Finger02 39
	ValveBiped.Bip01_R_Finger4 11
	ValveBiped.Bip01_R_Finger41 41
	ValveBiped.Bip01_R_Finger42 42
	ValveBiped.Bip01_R_Finger3 11
	ValveBiped.Bip01_R_Finger31 44
	ValveBiped.Bip01_R_Finger32 45
	ValveBiped.Bip01_R_Finger2 11
	ValveBiped.Bip01_R_Finger21 47
	ValveBiped.Bip01_R_Finger22 48
	ValveBiped.Bip01_R_Finger1 11
	ValveBiped.Bip01_R_Finger11 50
	ValveBiped.Bip01_R_Finger12 51
	ValveBiped.Bip01_R_Finger0 11
	ValveBiped.Bip01_R_Finger01 53
	ValveBiped.Bip01_R_Finger02 54
]]
-- position and rotation on the parent
local BOUND = {
	male = [[
	0.010165 0.7347 0 0 0 -0.707107 0.707107
	-0.063725 -0.056805 0 -0.521101 0.477968 -0.477968 0.521101
	0 0 -0.076549 0 -0.01462 0 0.999893
	0 0 -0.067029 0 0.050147 0 0.998742
	0 0 -0.170357 0 0.096896 0 0.995295
	0 0 -0.063003 0.198904 0 0.980019 -0.000001
	0 0 -0.06846 0 0.201896 0 0.979407
	0.05715 0 -0.0381 -0.435338 -0.435338 0.557208 0.557208
	-0.019065 -0.036911 -0.038735 0.549862 0.578901 0.459704 -0.388841
	0 0 -0.114836 0.214051 -0.194551 -0.698925 0.654092
	0 0 -0.222743 0 -0.030181 0 0.999544
	0 0 -0.218726 -0.022219 0.0532 0.704694 0.707165
	0.032622 0 -0.050979 -0.5 -0.5 0.5 0.5
	-0.019065 0.036912 -0.038735 -0.528721 0.598273 -0.473368 -0.372084
	0 0 -0.114836 -0.220898 -0.18674 0.674987 0.678767
	0 0 -0.222743 0 -0.030181 0 0.999544
	0 -0.000001 -0.218726 0.022002 0.053294 -0.707603 0.704254
	0.032622 0 -0.05098 0.5 -0.5 0.5 -0.5
	0 0 0.074113 -0.514062 -0.48821 0.485531 0.511518
	0 0 -0.340008 0 0.017093 0 0.999854
	0 0 -0.314806 -0.007674 -0.51068 -0.027002 0.859312
	0 0 -0.131054 -0.010299 -0.287866 0.039357 0.956806
	0 0 -0.074113 -0.511517 -0.485533 0.488211 0.51406
	0 0 -0.340008 0 0.017099 0 0.999854
	0 0 -0.314806 0.010406 -0.510634 0.022407 0.859443
	0 0 -0.131054 0.000361 -0.28805 0.00392 0.957607
	0.002713 -0.022707 -0.073527 -0.167582 -0.396201 0.182619 0.884077
	0 0 -0.025004 -0.004716 -0.21809 -0.001054 0.975917
	0 0 -0.013894 -0.002467 -0.121846 -0.000303 0.992546
	-0.000891 -0.008219 -0.075101 -0.064096 -0.39026 0.056697 0.916719
	0 0 -0.02932 -0.002213 -0.123581 -0.000276 0.992332
	0 0 -0.02279 -0.003595 -0.213738 -0.000787 0.976884
	0.000891 0.008219 -0.073984 0.002002 -0.289883 -0.044253 0.956036
	0 0 -0.032758 -0.002712 -0.182214 -0.000503 0.983255
	0 0 -0.023035 -0.001533 -0.107989 -0.000167 0.994151
	0.002628 0.025384 -0.07353 0.066609 -0.254928 -0.164538 0.950527
	0 0 -0.032755 -0.002004 -0.180509 -0.000368 0.983571
	0 0 -0.020949 -0.001288 -0.121862 -0.000158 0.992546
	0.006647 0.02517 -0.015355 0.047587 -0.47306 0.599404 0.643944
	0 0 -0.034095 -0.003669 0.114012 0.000421 0.993472
	0 0 -0.022993 -0.005541 0.180433 0.001016 0.983571
	0.002525 0.022729 -0.073527 0.170265 -0.395051 -0.181325 0.884345
	0 0 -0.025004 0.005822 -0.218066 0.001301 0.975916
	0 0 -0.013894 0.003044 -0.121831 0.000374 0.992546
	-0.000959 0.008211 -0.075101 0.066813 -0.3898 -0.055523 0.916793
	0 0 -0.02932 0.002905 -0.123568 0.000362 0.992332
	0 0 -0.02279 0.00472 -0.213717 0.001033 0.976884
	0.000959 -0.008211 -0.073984 0.000188 -0.289887 0.044915 0.956006
	0 0 -0.032758 0.00392 -0.182193 0.000726 0.983255
	0 0 -0.023035 0.002217 -0.107977 0.000241 0.994151
	0.002837 -0.025361 -0.07353 -0.064645 -0.25543 0.165063 0.950437
	0 0 -0.032755 0.003252 -0.180489 0.000597 0.983571
	0 0 -0.020949 0.00209 -0.121852 0.000257 0.992546
	0.006855 -0.025114 -0.015355 -0.044506 -0.473358 -0.598286 0.644985
	0 0 -0.034095 0.00313 0.114028 -0.000359 0.993473
	0 0 -0.022993 0.00473 0.180456 -0.000868 0.983571
]],
	female = [[
	0.01502 0.722258 0 0 0 -0.707107 0.707107
	-0.080254 -0.032192 0 -0.492957 0.506945 -0.506945 0.492957
	0 0 -0.073103 0 -0.056277 0 0.998415
	0 0 -0.06892 0 -0.006317 0 0.99998
	0 0 -0.143633 0 0.077828 0 0.996967
	0 0 -0.060547 0.111829 0 0.993728 -0.000001
	0 0 -0.056584 0 0.054912 0 0.998491
	0 0 0 -0.435339 -0.435339 0.557208 0.557208
	-0.017287 -0.016241 -0.038552 0.539635 0.567997 0.47442 -0.401373
	0 0 -0.094939 0.32565 -0.199706 -0.628328 0.677697
	0 0 -0.211894 0 -0.101579 0 0.994828
	0 0 -0.213518 -0.001787 0.026427 0.680547 0.732225
	0.032622 0 -0.050979 -0.5 -0.5 0.5 0.5
	-0.017287 0.016242 -0.038551 -0.518915 0.586988 -0.488509 -0.384099
	0 0 -0.094939 -0.332607 -0.187892 0.603614 0.699799
	0 0 -0.211894 0 -0.101596 0 0.994826
	0 0 -0.213518 0.001679 0.026437 -0.683634 0.729345
	0.032622 0 -0.05098 0.5 -0.5 0.5 -0.5
	0 0 0.075895 -0.502863 -0.476466 0.497121 0.522475
	0 0 -0.303657 0 0.025824 0 0.999666
	0 0 -0.337367 -0.070771 -0.553198 -0.092755 0.82484
	0 0 -0.118186 -0.006712 -0.246818 0.038861 0.968259
	0 0 -0.075895 -0.522475 -0.497122 0.476465 0.502862
	0 0 -0.303657 0 0.025824 0 0.999666
	0 0 -0.337367 0.076909 -0.551227 0.094604 0.825399
	0 0 -0.118186 -0.001833 -0.247647 0.005284 0.968834
	-0.003788 -0.028374 -0.067613 -0.182931 0.024606 0.104896 0.977204
	0 0 -0.023222 -0.048325 -0.181957 -0.006617 0.982096
	0 0 -0.012954 -0.042822 -0.086496 -0.009409 0.995287
	-0.005097 -0.013887 -0.070447 -0.131911 -0.056726 0.032205 0.989113
	0 0 -0.033319 -0.013475 -0.094931 -0.001392 0.995392
	0 0 -0.018288 -0.019423 -0.118653 -0.003491 0.99274
	-0.002906 0.00136 -0.07179 -0.014083 -0.00234 -0.044008 0.998929
	0 0 -0.038824 0.002308 -0.283784 -0.000106 0.958886
	0 0 -0.020326 0.002802 -0.049478 0.000762 0.998771
	0.000329 0.015136 -0.072084 0.102327 0.046059 -0.143669 0.983243
	0 0 -0.031032 0.034601 -0.231802 -0.001413 0.972147
	0 0 -0.018212 0.034727 -0.08486 0.002959 0.995783
	0.005676 0.023862 -0.023983 0.011965 -0.396996 0.616365 0.67996
	0 0 -0.026537 -0.001012 -0.021793 -0.000022 0.999762
	0 0 -0.020955 -0.006497 -0.142913 -0.000938 0.989714
	-0.004027 0.02834 -0.067613 0.182931 0.024606 -0.104896 0.977204
	0 0 -0.023222 0.048325 -0.181957 0.006617 0.982096
	0 0 -0.012954 0.042822 -0.086496 0.009409 0.995287
	-0.005214 0.013842 -0.070447 0.13191 -0.056726 -0.032205 0.989113
	0 0 -0.033319 0.013475 -0.094931 0.001392 0.995392
	0 0 -0.018288 0.019423 -0.118653 0.003491 0.99274
	-0.002895 -0.001386 -0.07179 0.014083 -0.00234 0.044008 0.998929
	0 0 -0.038824 -0.002308 -0.283783 0.000106 0.958886
	0 0 -0.020326 -0.002802 -0.049478 -0.000762 0.998771
	0.000456 -0.015134 -0.072083 -0.102327 0.046059 0.143669 0.983243
	0 0 -0.031032 -0.034601 -0.231802 0.001413 0.972146
	0 0 -0.018212 -0.034727 -0.08486 -0.002959 0.995783
	0.005878 -0.023813 -0.023983 -0.011965 -0.396996 -0.616364 0.67996
	0 0 -0.026537 0.001012 -0.021793 0.000022 0.999762
	0 0 -0.020955 0.006497 -0.142913 0.000938 0.989714
]],
}
-- how far to the outside the middle of an eye points from where it looks, in radians. Eyes without it look a little crossed
local EYE_OUTWARD = math.rad(5)
local HEAD = "ValveBiped.Bip01_Head1"
local PREFIX = "^ValveBiped%.Bip01_"
local body_skeleton = {}
local bones = {}

for body, text in pairs(BOUND) do
	local list = {}

	for name, parent in NAMES:gmatch("(%S+) (%S+)") do
		list[#list + 1] = {name, tonumber(parent)}
	end

	local i = 0

	for line in text:gmatch("[^\n]+") do
		i = i + 1

		for number in line:gmatch("%S+") do
			table.insert(list[i], tonumber(number))
		end
	end

	bones[body] = list
end

body_skeleton.Count = #bones.male
-- what hangs from the hips in front of and behind the legs, bound where the thighs are: a name and the bone it is a copy
-- of. hanging_skirt moves them
body_skeleton.SkirtBones = {}

for _, side in ipairs{"R", "L"} do
	for _, place in ipairs{"Front", "Back"} do
		table.insert(
			body_skeleton.SkirtBones,
			{"Skirt_" .. place .. "_" .. side, "ValveBiped.Bip01_" .. side .. "_Thigh"}
		)
	end
end

local function rotate(x, y, z, w, vx, vy, vz)
	local tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
	return vx + w * tx + y * tz - z * ty,
	vy + w * ty + z * tx - x * tz,
	vz + w * tz + x * ty - y * tx
end

-- where bones are in the model, by what they are on their parents
local function get_in_model(list)
	local out = {}

	for i, b in ipairs(list) do
		local parent = out[b[2] + 1]
		local x, y, z, qx, qy, qz, qw = b[3], b[4], b[5], b[6], b[7], b[8], b[9]

		if parent then
			local px, py, pz, pw = parent[6], parent[7], parent[8], parent[9]
			x, y, z = rotate(px, py, pz, pw, x, y, z)
			x, y, z = x + parent[3], y + parent[4], z + parent[5]
			qx, qy, qz, qw = pw * qx + px * qw + py * qz - pz * qy,
			pw * qy - px * qz + py * qw + pz * qx,
			pw * qz + px * qy - py * qx + pz * qw,
			pw * qw - px * qx - py * qy - pz * qz
		end

		out[i] = {b[1], b[2], x, y, z, qx, qy, qz, qw}
	end

	return out
end

-- a bone at a place in the model that is not turned there, on the one of a list that is called parent
local function get_placed(list, name, parent, position)
	for i, bone in ipairs(get_in_model(list)) do
		if bone[1] == parent then
			local qx, qy, qz, qw = -bone[6], -bone[7], -bone[8], bone[9]
			local x, y, z = rotate(
				qx,
				qy,
				qz,
				qw,
				position[1] - bone[3],
				position[2] - bone[4],
				position[3] - bone[5]
			)
			return {name, i - 1, x, y, z, qx, qy, qz, qw}
		end
	end

	error("no bone " .. parent)
end

-- the bones of a body ("male" or "female"), and what it has on top of them: a list of {name, the bone it is a copy of}, or for an eye
-- {name, the bone it is on, position = {x, y, z}, radius, ball = that of the eyeball that is drawn, cornea = its height and reach (eye.GetCorneaSize), rim = see animation/tear_line.lua, lids = see face.AddLids, edges = where the lids are (render3d/animation/face.lua)}, both in the model. extra.flex is the Flex of the skeleton
function body_skeleton.GetBones(body, extra)
	local out = {unpack(bones[body])}

	for _, info in ipairs(extra or {}) do
		if info.position then
			out[#out + 1] = get_placed(bones[body], info[1], info[2], info.position)
		end

		for _, bone in ipairs(bones[body]) do
			if not info.position and bone[1] == info[2] then
				local copy = {unpack(bone)}
				copy[1] = info[1]
				out[#out + 1] = copy
			end
		end
	end

	return out
end

-- where the bones are in the model: {name, parent, x, y, z, and the rotation}, first bone at 1
function body_skeleton.GetModelBones(body, extra)
	return get_in_model(body_skeleton.GetBones(body, extra))
end

-- bone index by the name without its prefix, first at 0, the same for both bodies
function body_skeleton.GetIndices(extra)
	local out = {}

	for i, bone in ipairs(body_skeleton.GetBones("male", extra)) do
		out[bone[1]:gsub(PREFIX, "")] = i - 1
	end

	return out
end

local function make(bones, extra)
	local count = #bones
	local names, parents = {}, {}
	local bind = ffi.new("float[?]", count * Skeleton.PoseSize)
	local inverse = ffi.new("float[?]", count * Skeleton.MatrixSize)

	for i, bone in ipairs(get_in_model(bones)) do
		names[i], parents[i] = bone[1], bone[2]

		for k = 0, 6 do
			bind[(i - 1) * 7 + k] = bones[i][k + 3]
		end

		-- the rows of the inverse are the axes of the bone
		local x, y, z, qx, qy, qz, qw = unpack(bone, 3)

		for row = 0, 2 do
			local ax, ay, az = rotate(qx, qy, qz, qw, row == 0 and 1 or 0, row == 1 and 1 or 0, row == 2 and 1 or 0)
			local o = (i - 1) * 12 + row * 4
			inverse[o], inverse[o + 1], inverse[o + 2] = ax, ay, az
			inverse[o + 3] = -(ax * x + ay * y + az * z)
		end
	end

	local skeleton = Skeleton.New{BoneNames = names, Parents = parents, BindLocal = bind, InverseBind = inverse}

	for _, info in ipairs(extra or {}) do
		if info.position then
			skeleton.Eyes = skeleton.Eyes or {}
			local eye = table.copy(info.lids)
			eye.name, eye.radius, eye.ball, eye.rim = info[1], info.radius, info.ball, info.rim
			eye.position, eye.cornea = info.position, info.cornea
			eye.up, eye.forward = {0, 1, 0}, {1, 0, 0}
			eye.outward = info.position[3] < 0 and EYE_OUTWARD or -EYE_OUTWARD
			eye.lids = info.edges
			table.insert(skeleton.Eyes, eye)
		end
	end

	skeleton.Flex = extra and extra.flex or nil
	return skeleton
end

function body_skeleton.New(body, extra)
	return make(body_skeleton.GetBones(body, extra), extra)
end

-- that of a head without a body: the head bone, turned as it is in the body, is where the model is, and extra is only the eyes on it
function body_skeleton.NewHead(body, extra)
	local list = {}

	for _, bone in ipairs(body_skeleton.GetModelBones(body)) do
		if bone[1] == HEAD then list[1] = {HEAD, -1, 0, 0, 0, unpack(bone, 6)} end
	end

	local head = {list[1]}

	for _, info in ipairs(extra) do
		list[#list + 1] = get_placed(head, info[1], info[2], info.position)
	end

	return make(list, extra)
end

return body_skeleton
