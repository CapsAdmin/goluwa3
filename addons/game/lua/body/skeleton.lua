local ffi = require("ffi")
local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
-- the bones of the male Source player models as they are bound, so that their clips, weapons and outfits fit the body:
-- name, parent, position and rotation on the parent
local BONES = {
	{
		"ValveBiped.Bip01_Pelvis",
		-1,
		0.010165,
		0.734700,
		0.000000,
		-0.0000000,
		0.0000000,
		-0.7071066,
		0.7071069,
	},
	{
		"ValveBiped.Bip01_Spine",
		0,
		-0.063725,
		-0.056805,
		-0.000000,
		-0.5211010,
		0.4779681,
		-0.4779681,
		0.5211014,
	},
	{
		"ValveBiped.Bip01_Spine1",
		1,
		0.000000,
		0.000000,
		-0.076549,
		-0.0000000,
		-0.0146205,
		-0.0000000,
		0.9998931,
	},
	{
		"ValveBiped.Bip01_Spine2",
		2,
		-0.000000,
		-0.000000,
		-0.067029,
		-0.0000000,
		0.0501470,
		0.0000000,
		0.9987419,
	},
	{
		"ValveBiped.Bip01_Spine4",
		3,
		-0.000000,
		-0.000000,
		-0.170357,
		-0.0000000,
		0.0968957,
		-0.0000000,
		0.9952945,
	},
	{
		"ValveBiped.Bip01_Neck1",
		4,
		0.000000,
		0.000000,
		-0.063003,
		-0.1989035,
		0.0000003,
		-0.9800191,
		0.0000012,
	},
	{
		"ValveBiped.Bip01_Head1",
		5,
		-0.000000,
		0.000000,
		-0.068460,
		0.0000005,
		0.2018961,
		-0.0000001,
		0.9794070,
	},
	{
		"ValveBiped.forward",
		6,
		0.057150,
		0.000000,
		-0.038100,
		-0.4353384,
		-0.4353384,
		0.5572078,
		0.5572078,
	},
	{
		"ValveBiped.Bip01_R_Clavicle",
		4,
		-0.019065,
		-0.036911,
		-0.038735,
		0.5498620,
		0.5789014,
		0.4597037,
		-0.3888412,
	},
	{
		"ValveBiped.Bip01_R_UpperArm",
		8,
		-0.000000,
		0.000000,
		-0.114836,
		0.2140509,
		-0.1945511,
		-0.6989245,
		0.6540921,
	},
	{
		"ValveBiped.Bip01_R_Forearm",
		9,
		-0.000000,
		0.000000,
		-0.222743,
		0.0000001,
		-0.0301814,
		0.0000000,
		0.9995444,
	},
	{
		"ValveBiped.Bip01_R_Hand",
		10,
		0.000000,
		0.000000,
		-0.218726,
		-0.0222186,
		0.0532000,
		0.7046937,
		0.7071653,
	},
	{
		"ValveBiped.Anim_Attachment_RH",
		11,
		0.032622,
		0.000000,
		-0.050979,
		-0.4999998,
		-0.4999999,
		0.5000000,
		0.5000002,
	},
	{
		"ValveBiped.Bip01_L_Clavicle",
		4,
		-0.019065,
		0.036912,
		-0.038735,
		-0.5287214,
		0.5982729,
		-0.4733677,
		-0.3720836,
	},
	{
		"ValveBiped.Bip01_L_UpperArm",
		13,
		-0.000000,
		0.000000,
		-0.114836,
		-0.2208982,
		-0.1867400,
		0.6749868,
		0.6787673,
	},
	{
		"ValveBiped.Bip01_L_Forearm",
		14,
		-0.000000,
		0.000000,
		-0.222743,
		0.0000000,
		-0.0301814,
		0.0000000,
		0.9995444,
	},
	{
		"ValveBiped.Bip01_L_Hand",
		15,
		-0.000000,
		-0.000001,
		-0.218726,
		0.0220017,
		0.0532938,
		-0.7076033,
		0.7042536,
	},
	{
		"ValveBiped.Anim_Attachment_LH",
		16,
		0.032622,
		0.000000,
		-0.050979,
		-0.5000002,
		0.5000001,
		-0.5000001,
		0.4999997,
	},
	{
		"ValveBiped.Bip01_R_Thigh",
		0,
		-0.000000,
		0.000000,
		0.074113,
		-0.5140618,
		-0.4882102,
		0.4855309,
		0.5115182,
	},
	{
		"ValveBiped.Bip01_R_Calf",
		18,
		-0.000000,
		0.000000,
		-0.340008,
		-0.0000000,
		0.0170927,
		-0.0000000,
		0.9998539,
	},
	{
		"ValveBiped.Bip01_R_Foot",
		19,
		-0.000000,
		0.000000,
		-0.314806,
		-0.0076738,
		-0.5106801,
		-0.0270022,
		0.8593125,
	},
	{
		"ValveBiped.Bip01_R_Toe0",
		20,
		0.000000,
		0.000000,
		-0.131054,
		-0.0102990,
		-0.2878659,
		0.0393568,
		0.9568063,
	},
	{
		"ValveBiped.Bip01_L_Thigh",
		0,
		0.000000,
		-0.000000,
		-0.074113,
		-0.5115172,
		-0.4855332,
		0.4882109,
		0.5140600,
	},
	{
		"ValveBiped.Bip01_L_Calf",
		22,
		0.000000,
		0.000000,
		-0.340008,
		0.0000000,
		0.0170992,
		0.0000000,
		0.9998538,
	},
	{
		"ValveBiped.Bip01_L_Foot",
		23,
		-0.000000,
		0.000000,
		-0.314806,
		0.0104059,
		-0.5106343,
		0.0224072,
		0.8594429,
	},
	{
		"ValveBiped.Bip01_L_Toe0",
		24,
		0.000000,
		0.000000,
		-0.131054,
		0.0003613,
		-0.2880498,
		0.0039198,
		0.9576073,
	},
	{
		"ValveBiped.Bip01_L_Finger4",
		16,
		0.002713,
		-0.022707,
		-0.073527,
		-0.1675822,
		-0.3962006,
		0.1826192,
		0.8840767,
	},
	{
		"ValveBiped.Bip01_L_Finger41",
		26,
		-0.000000,
		0.000000,
		-0.025004,
		-0.0047162,
		-0.2180904,
		-0.0010539,
		0.9759166,
	},
	{
		"ValveBiped.Bip01_L_Finger42",
		27,
		-0.000000,
		0.000000,
		-0.013894,
		-0.0024670,
		-0.1218456,
		-0.0003028,
		0.9925459,
	},
	{
		"ValveBiped.Bip01_L_Finger3",
		16,
		-0.000891,
		-0.008219,
		-0.075101,
		-0.0640958,
		-0.3902602,
		0.0566973,
		0.9167193,
	},
	{
		"ValveBiped.Bip01_L_Finger31",
		29,
		-0.000000,
		-0.000000,
		-0.029320,
		-0.0022129,
		-0.1235814,
		-0.0002756,
		0.9923319,
	},
	{
		"ValveBiped.Bip01_L_Finger32",
		30,
		0.000000,
		0.000000,
		-0.022790,
		-0.0035954,
		-0.2137378,
		-0.0007866,
		0.9768841,
	},
	{
		"ValveBiped.Bip01_L_Finger2",
		16,
		0.000891,
		0.008219,
		-0.073984,
		0.0020021,
		-0.2898833,
		-0.0442531,
		0.9560363,
	},
	{
		"ValveBiped.Bip01_L_Finger21",
		32,
		-0.000000,
		-0.000000,
		-0.032758,
		-0.0027118,
		-0.1822145,
		-0.0005026,
		0.9832549,
	},
	{
		"ValveBiped.Bip01_L_Finger22",
		33,
		-0.000000,
		0.000000,
		-0.023035,
		-0.0015330,
		-0.1079888,
		-0.0001665,
		0.9941509,
	},
	{
		"ValveBiped.Bip01_L_Finger1",
		16,
		0.002628,
		0.025383,
		-0.073530,
		0.0666091,
		-0.2549280,
		-0.1645379,
		0.9505273,
	},
	{
		"ValveBiped.Bip01_L_Finger11",
		35,
		-0.000000,
		0.000000,
		-0.032755,
		-0.0020036,
		-0.1805092,
		-0.0003677,
		0.9835712,
	},
	{
		"ValveBiped.Bip01_L_Finger12",
		36,
		-0.000000,
		0.000000,
		-0.020949,
		-0.0012884,
		-0.1218617,
		-0.0001582,
		0.9925463,
	},
	{
		"ValveBiped.Bip01_L_Finger0",
		16,
		0.006647,
		0.025170,
		-0.015355,
		0.0475871,
		-0.4730599,
		0.5994042,
		0.6439444,
	},
	{
		"ValveBiped.Bip01_L_Finger01",
		38,
		0.000000,
		0.000000,
		-0.034095,
		-0.0036693,
		0.1140122,
		0.0004211,
		0.9934725,
	},
	{
		"ValveBiped.Bip01_L_Finger02",
		39,
		-0.000000,
		-0.000000,
		-0.022993,
		-0.0055409,
		0.1804333,
		0.0010165,
		0.9835711,
	},
	{
		"ValveBiped.Bip01_R_Finger4",
		11,
		0.002525,
		0.022729,
		-0.073527,
		0.1702653,
		-0.3950505,
		-0.1813248,
		0.8843451,
	},
	{
		"ValveBiped.Bip01_R_Finger41",
		41,
		-0.000000,
		-0.000000,
		-0.025004,
		0.0058223,
		-0.2180656,
		0.0013010,
		0.9759158,
	},
	{
		"ValveBiped.Bip01_R_Finger42",
		42,
		-0.000000,
		0.000000,
		-0.013894,
		0.0030441,
		-0.1218314,
		0.0003737,
		0.9925461,
	},
	{
		"ValveBiped.Bip01_R_Finger3",
		11,
		-0.000959,
		0.008211,
		-0.075101,
		0.0668132,
		-0.3898004,
		-0.0555231,
		0.9167927,
	},
	{
		"ValveBiped.Bip01_R_Finger31",
		44,
		-0.000000,
		0.000000,
		-0.029320,
		0.0029046,
		-0.1235683,
		0.0003617,
		0.9923317,
	},
	{
		"ValveBiped.Bip01_R_Finger32",
		45,
		0.000000,
		-0.000000,
		-0.022790,
		0.0047198,
		-0.2137165,
		0.0010326,
		0.9768838,
	},
	{
		"ValveBiped.Bip01_R_Finger2",
		11,
		0.000959,
		-0.008211,
		-0.073984,
		0.0001884,
		-0.2898873,
		0.0449153,
		0.9560062,
	},
	{
		"ValveBiped.Bip01_R_Finger21",
		47,
		0.000000,
		0.000000,
		-0.032758,
		0.0039202,
		-0.1821932,
		0.0007264,
		0.9832547,
	},
	{
		"ValveBiped.Bip01_R_Finger22",
		48,
		-0.000000,
		0.000000,
		-0.023035,
		0.0022174,
		-0.1079768,
		0.0002409,
		0.9941509,
	},
	{
		"ValveBiped.Bip01_R_Finger1",
		11,
		0.002837,
		-0.025361,
		-0.073530,
		-0.0646447,
		-0.2554303,
		0.1650625,
		0.9504372,
	},
	{
		"ValveBiped.Bip01_R_Finger11",
		50,
		-0.000000,
		0.000000,
		-0.032755,
		0.0032522,
		-0.1804895,
		0.0005968,
		0.9835714,
	},
	{
		"ValveBiped.Bip01_R_Finger12",
		51,
		-0.000000,
		0.000000,
		-0.020949,
		0.0020898,
		-0.1218522,
		0.0002566,
		0.9925460,
	},
	{
		"ValveBiped.Bip01_R_Finger0",
		11,
		0.006855,
		-0.025114,
		-0.015355,
		-0.0445059,
		-0.4733576,
		-0.5982862,
		0.6449850,
	},
	{
		"ValveBiped.Bip01_R_Finger01",
		53,
		-0.000000,
		-0.000000,
		-0.034095,
		0.0031300,
		0.1140284,
		-0.0003593,
		0.9934725,
	},
	{
		"ValveBiped.Bip01_R_Finger02",
		54,
		-0.000000,
		0.000000,
		-0.022993,
		0.0047301,
		0.1804563,
		-0.0008678,
		0.9835712,
	},
}
local body_skeleton = {Bones = BONES}
-- what hangs from the hips in front of and behind the legs, bound where the thighs are. hanging_skirt moves them
body_skeleton.SkirtBones = {}

for _, side in ipairs{"R", "L"} do
	for _, place in ipairs{"Front", "Back"} do
		for _, bone in ipairs(BONES) do
			if bone[1] == "ValveBiped.Bip01_" .. side .. "_Thigh" then
				local copy = {unpack(bone)}
				copy[1] = "Skirt_" .. place .. "_" .. side
				table.insert(body_skeleton.SkirtBones, copy)
			end
		end
	end
end

-- the bones of the body, and what it has on top of them
local function with(extra)
	if not extra then return BONES end

	local out = {unpack(BONES)}

	for _, bone in ipairs(extra) do
		out[#out + 1] = bone
	end

	return out
end

local function rotate(x, y, z, w, vx, vy, vz)
	local tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
	return vx + w * tx + y * tz - z * ty,
	vy + w * ty + z * tx - x * tz,
	vz + w * tz + x * ty - y * tx
end

-- where the bones are in the model: {name, parent, x, y, z, and the rotation}, first bone at 1
function body_skeleton.GetModelBones(extra)
	local out = {}

	for i, b in ipairs(with(extra)) do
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

-- bone index by the name without its prefix, first at 0
function body_skeleton.GetIndices(extra)
	local out = {}

	for i, b in ipairs(with(extra)) do
		out[b[1]:gsub("^ValveBiped%.Bip01_", "")] = i - 1
	end

	return out
end

function body_skeleton.New(extra)
	local bones = with(extra)
	local count = #bones
	local names, parents = {}, {}
	local bind = ffi.new("float[?]", count * Skeleton.PoseSize)
	local inverse = ffi.new("float[?]", count * Skeleton.MatrixSize)

	for i, bone in ipairs(body_skeleton.GetModelBones(extra)) do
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

	return Skeleton.New{BoneNames = names, Parents = parents, BindLocal = bind, InverseBind = inverse}
end

return body_skeleton
