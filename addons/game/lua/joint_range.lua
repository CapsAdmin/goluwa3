local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local rows = import("goluwa/physics/constraint_rows.lua")
local rig_profiles = import("lua/rig_profiles.lua")
local joint_range = {}
-- How far the joints of a person turn, in radians from the bind pose, which stands upright with the arms hanging out to the sides.
-- Flex bends towards Toward, Side away from the middle of the body and Twist turns outwards around the limb.
-- A Hinge only flexes, and what is below it may turn around itself by Roll
joint_range.Ranges = {
	spine = {
		Toward = "forward",
		Flex = {-0.12, 0.3},
		Side = {-0.15, 0.15},
		Twist = {-0.15, 0.15},
	},
	neck = {
		Toward = "forward",
		Flex = {-0.35, 0.4},
		Side = {-0.3, 0.3},
		Twist = {-0.4, 0.4},
	},
	head = {Toward = "forward", Flex = {-0.4, 0.4}, Side = {-0.3, 0.3}, Twist = {-0.7, 0.7}},
	clavicle = {
		Toward = "forward",
		Flex = {-0.2, 0.3},
		Side = {-0.15, 0.4},
		Twist = {-0.2, 0.2},
	},
	upperarm = {
		Toward = "forward",
		Flex = {-0.5, 1.8},
		Side = {-0.55, 1.1},
		Twist = {-0.8, 0.8},
	},
	forearm = {Toward = "forward", Hinge = {0, 2.5}, Roll = 0.3},
	hand = {Toward = "forward", Flex = {-0.35, 0.35}, Side = {-1.2, 1}, Twist = {-1.3, 1.3}},
	thigh = {
		Toward = "forward",
		Flex = {-0.35, 1.9},
		Side = {-0.35, 0.8},
		Twist = {-0.5, 0.7},
	},
	calf = {Toward = "back", Hinge = {0, 2.4}, Roll = 0.6},
	foot = {Toward = "up", Flex = {-0.8, 0.35}, Side = {-0.25, 0.25}, Twist = {-0.35, 0.35}},
	-- between the parts of a ragdoll, which span several bones
	torso_part = {
		Toward = "forward",
		Flex = {-0.3, 0.7},
		Side = {-0.35, 0.35},
		Twist = {-0.35, 0.35},
	},
	upperarm_part = {Toward = "forward", Flex = {-0.7, 2.2}, Side = {-0.8, 1.5}, Twist = {-1, 1}},
	head_part = {
		Toward = "forward",
		Flex = {-0.75, 0.9},
		Side = {-0.6, 0.6},
		Twist = {-1.1, 1.1},
	},
}
local HINGE_SLOP = 0.08
local KINDS = {waist = "spine", chest = "spine", back = "spine"}
local PART_KINDS = {
	torso = "torso_part",
	head = "head_part",
	upperarm_r = "upperarm_part",
	upperarm_l = "upperarm_part",
}
local ENDS = {
	foot = "toe",
	spine = "up",
	waist = "up",
	chest = "up",
	back = "up",
	neck = "up",
	head = "up",
}
local TOES = {"ValveBiped.Bip01_%s_Toe0", "ball_%s"}
local bind_matrix = Matrix44()
local relative = Quat()
local swing = Quat()
local STATE_0, STATE_1 = {}, {}

local function get_swing(y, z)
	local angle = math.sqrt(y * y + z * z)
	local scale = angle > 1e-6 and math.sin(angle * 0.5) / angle or 0.5
	swing.x, swing.y, swing.z, swing.w = 0, y * scale, z * scale, math.cos(angle * 0.5)
	return swing
end

-- rotation and position of every bone in the bind pose
local function get_bind(skeleton)
	local out = {}

	for index = 0, skeleton.BoneCount - 1 do
		local w, b = index * 12, skeleton.InverseBind
		bind_matrix.m00, bind_matrix.m10, bind_matrix.m20, bind_matrix.m30 = b[w], b[w + 1], b[w + 2], b[w + 3]
		bind_matrix.m01, bind_matrix.m11, bind_matrix.m21, bind_matrix.m31 = b[w + 4], b[w + 5], b[w + 6], b[w + 7]
		bind_matrix.m02, bind_matrix.m12, bind_matrix.m22, bind_matrix.m32 = b[w + 8], b[w + 9], b[w + 10], b[w + 11]
		local matrix = bind_matrix:GetInverse()
		out[index] = {
			rotation = matrix:GetRotation(),
			position = Vec3(matrix.m30, matrix.m31, matrix.m32),
		}
	end

	return out
end

local function get_body(skeleton)
	local body = skeleton.JointRangeBody

	if body then return body end

	local bones = rig_profiles.Get(skeleton).Bones
	local right, left = skeleton:GetBoneIndex(bones.thigh_r), skeleton:GetBoneIndex(bones.thigh_l)

	if not (right and left) then return nil end

	local bind = get_bind(skeleton)
	local across = bind[right].position - bind[left].position
	across.y = 0
	across = across:GetNormalized()
	local up = Vec3(0, 1, 0)
	local forward = up:GetCross(across)
	body = {
		bind = bind,
		bones = bones,
		right = across,
		up = up,
		forward = forward,
		back = forward * -1,
		joints = {},
	}
	skeleton.JointRangeBody = body
	return body
end

local function get_direction(skeleton, body, name, index, side)
	local target = ENDS[name]

	if target == "up" then return body.up end

	local position = body.bind[index].position
	local tip

	if target == "toe" then
		for _, pattern in ipairs(TOES) do
			tip = tip or
				skeleton:GetBoneIndex(pattern:format(side:upper())) or
				skeleton:GetBoneIndex(pattern:format(side))
		end

		if not tip then return body.forward end
	elseif name == "clavicle" then
		tip = skeleton:GetBoneIndex(body.bones["upperarm_" .. side])
	elseif name == "upperarm" then
		tip = skeleton:GetBoneIndex(body.bones["forearm_" .. side])
	elseif name == "forearm" then
		tip = skeleton:GetBoneIndex(body.bones["hand_" .. side])
	elseif name == "thigh" then
		tip = skeleton:GetBoneIndex(body.bones["calf_" .. side])
	elseif name == "calf" then
		tip = skeleton:GetBoneIndex(body.bones["foot_" .. side])
	else
		return (
			position - body.bind[skeleton:GetBoneIndex(body.bones["forearm_" .. side])].position
		):GetNormalized()
	end

	return (body.bind[tip].position - position):GetNormalized()
end

-- the joint that carries the bone with this biped name, on the bone parent_index: a frame in each of the two bones, which are the
-- same in the bind pose, and the limits of the three angles rows.GetSwingTwist gives between them. Hinges turn around the first
function joint_range.Get(skeleton, name, parent_index, as_part)
	local body = get_body(skeleton)

	if not body then return nil end

	local id = name .. (as_part and " part " or " ") .. parent_index
	local joint = body.joints[id]

	if joint ~= nil then return joint end

	local base, side = name:match("^(.-)_([lr])$")
	base = base or name
	local range = joint_range.Ranges[as_part and PART_KINDS[as_part] or KINDS[base] or base]
	local index = body.bones[name] and skeleton:GetBoneIndex(body.bones[name])

	if not range or not index then
		body.joints[id] = false
		return false
	end

	local along = get_direction(skeleton, body, base, index, side)
	local flex = along:GetCross(body[range.Toward]):GetNormalized()
	local frame, middle, limits

	if range.Hinge then
		local third = flex:GetCross(along)
		frame = rows.FrameFromAxes(flex.x, flex.y, flex.z, along.x, along.y, along.z, third.x, third.y, third.z)
		limits = {
			{range.Hinge[1], range.Hinge[2]},
			{-range.Roll, range.Roll},
			{-HINGE_SLOP, HINGE_SLOP},
		}
	else
		local outwards = along:GetCross(flex)
		frame = rows.FrameFromAxes(
			along.x,
			along.y,
			along.z,
			flex.x,
			flex.y,
			flex.z,
			outwards.x,
			outwards.y,
			outwards.z
		)
		local twist, sideways = range.Twist, range.Side

		if side == "l" then
			twist, sideways = {-twist[2], -twist[1]}, {-sideways[2], -sideways[1]}
		end

		-- the angles are measured from the middle of the range: they flip where the limb points the other way
		local y, z = (range.Flex[1] + range.Flex[2]) * 0.5, (sideways[1] + sideways[2]) * 0.5
		middle = frame * get_swing(y, z)
		limits = {
			twist,
			{range.Flex[1] - y, range.Flex[2] - y},
			{sideways[1] - z, sideways[2] - z},
		}
	end

	joint = {
		hinge = range.Hinge ~= nil,
		limits = limits,
		index = index,
		parent_frame = body.bind[parent_index].rotation:GetConjugated() * (middle or frame),
		child_frame = body.bind[index].rotation:GetConjugated() * frame,
	}
	body.joints[id] = joint
	return joint
end

-- the joint between a bone and its parent, by the index of the bone
function joint_range.GetOfBone(skeleton, index)
	local body = get_body(skeleton)

	if not body then return nil end

	if not body.names then
		body.names = {}

		for name, bone in pairs(body.bones) do
			local bone_index = skeleton:GetBoneIndex(bone)

			if bone_index and name ~= "root" and name ~= "body" then
				body.names[bone_index] = name
			end
		end
	end

	local name = body.names[index]
	return name and joint_range.Get(skeleton, name, skeleton.parents[index]) or nil
end

function joint_range.IsPerson(skeleton)
	return get_body(skeleton) ~= nil
end

local function set_state(state, q)
	state.qx, state.qy, state.qz, state.qw = q.x, q.y, q.z, q.w
	return state
end

function joint_range.GetAnglesBetween(parent_frame, child_frame)
	return rows.GetSwingTwist(set_state(STATE_0, parent_frame), set_state(STATE_1, child_frame))
end

-- of the rotation the child bone has in the parent bone
function joint_range.GetAngles(joint, rotation)
	Quat.SetMul(relative, rotation, joint.child_frame)
	return joint_range.GetAnglesBetween(joint.parent_frame, relative)
end

-- the opposite of GetAngles
function joint_range.GetRotation(joint, twist, y, z, out)
	relative.x, relative.y, relative.z, relative.w = math.sin(twist * 0.5), 0, 0, math.cos(twist * 0.5)
	Quat.SetMul(out, joint.parent_frame, get_swing(y, z))
	Quat.SetMul(out, out, relative)
	Quat.SetMul(out, out, joint.child_frame:GetConjugated())
	return out
end

return joint_range
