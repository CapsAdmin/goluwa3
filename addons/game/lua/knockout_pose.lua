local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local joint_range = import("lua/joint_range.lua")
local knockout_pose = {}
local X, Y, Z = Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)
local MIN_MASS = 0.006
local SWING_LIMIT = 1.6
local TWIST_LIMIT = 0.5
local CORE_SWING_LIMIT = 0.3
local CORE_PUSH = 0.35
local CORE_TWIST_LIMIT = 0.15
local MAX_ACCELERATION = 60
local MAX_DT = 1 / 30
local MAX_STEP = 1 / 120
local KICK = 1.2
local DRAG = 10
local SLACK = 0.35
local SMOOTHING = 40
local RAMP_RATE = 6
-- what is held feels its weight, which a body in flight does not
local HELD_WEIGHT = 30
-- who is thrown flails, and less so the longer it takes or when they are dead
local FLAIL = 0.8
local FLAIL_RATE = 9
local FLAIL_SPEED = 5
local FLAIL_FADE = 0.8
local FLAIL_DEAD = 0.4
local MAX_SPIN = 9
local rotation = Quat()
local velocity = Vec3()
local parent_rotation = Quat()
local turn = Quat()
local spin = Vec3()
local offset = Vec3()
local bone_matrix = Matrix44()
local CORE_MASS = 0.55
-- what hangs on a person without a joint of its own, such as fingers and clothes
local LOOSE_LIMIT = 0.25
-- how fast a pose beyond the range of a joint that an animation left it in is given up
local RANGE_RATE = 8
local ranged = Quat()
local base_rotation = Quat()

-- a bone weighs what the skin hangs on it and on everything below it, so the core is heavy and the tips of the limbs are light
function knockout_pose.GetMasses(rig)
	local skeleton = rig.skeleton
	local masses = skeleton.KnockoutMass

	if masses then return masses end

	local count, parents = skeleton.BoneCount, skeleton.parents
	masses = {}
	local total = 0

	for i = 0, count - 1 do
		masses[i] = 0
	end

	for _, skinned in ipairs(rig.skinned) do
		local indices, weights = skinned.skin.BoneIndices, skinned.skin.BoneWeights

		for i = 0, skinned.count * 4 - 1 do
			local weight = weights[i]

			if weight > 0 then
				masses[indices[i]] = masses[indices[i]] + weight
				total = total + weight
			end
		end
	end

	for i = count - 1, 0, -1 do
		local parent = parents[i]

		if parent >= 0 then masses[parent] = masses[parent] + masses[i] end
	end

	for i = 0, count - 1 do
		masses[i] = total > 0 and math.min(masses[i] / total, 1) or 0
	end

	skeleton.KnockoutMass = masses
	return masses
end

local function hash(index, axis)
	local value = math.sin(index * 12.9898 + axis * 78.233) * 43758.5453
	return (value - math.floor(value)) * 2 - 1
end

function knockout_pose.New()
	return {
		time = 0,
		entries = nil,
		position = nil,
		velocity = Vec3(),
		acceleration = Vec3(),
	}
end

local function read_world(world, index, out_rotation)
	local w = index * 12
	bone_matrix.m00, bone_matrix.m10, bone_matrix.m20 = world[w], world[w + 1], world[w + 2]
	bone_matrix.m01, bone_matrix.m11, bone_matrix.m21 = world[w + 4], world[w + 5], world[w + 6]
	bone_matrix.m02, bone_matrix.m12, bone_matrix.m22 = world[w + 8], world[w + 9], world[w + 10]
	bone_matrix:GetRotation(out_rotation)
	return world[w + 3], world[w + 7], world[w + 11]
end

-- where every bone is in its parent as the rig is drawn now, with whatever aims, solves or drives it, 7 floats per bone like a pose
function knockout_pose.ReadLocals(rig, out)
	if rig.dirty then rig:Compute() end

	local skeleton, world = rig.skeleton, rig.world

	for index = 0, skeleton.BoneCount - 1 do
		local parent = skeleton.parents[index]
		local x, y, z = read_world(world, index, rotation)

		if parent >= 0 then
			local px, py, pz = read_world(world, parent, parent_rotation)
			parent_rotation:Conjugate()
			offset:Set(x - px, y - py, z - pz)
			Quat.SetVecMul(offset, parent_rotation, offset)
			Quat.SetMul(rotation, parent_rotation, rotation)
			x, y, z = offset.x, offset.y, offset.z
		end

		local p = index * 7
		out[p], out[p + 1], out[p + 2] = x, y, z
		out[p + 3], out[p + 4], out[p + 5], out[p + 6] = rotation.x, rotation.y, rotation.z, rotation.w
	end

	return out
end

-- the last bone that still carries most of the body
function knockout_pose.GetCore(rig)
	local masses = knockout_pose.GetMasses(rig)
	local core = 0

	for index = 0, rig.skeleton.BoneCount - 1 do
		if masses[index] >= CORE_MASS then core = index end
	end

	return core
end

local function read_base(data, index)
	local p = index * 7 + 3
	base_rotation.x, base_rotation.y, base_rotation.z, base_rotation.w = data[p], data[p + 1], data[p + 2], data[p + 3]
	return base_rotation
end

-- how far the pose it starts from is beyond each limit
local function get_excess(joint, data, index)
	local excess = {}

	for axis, value in ipairs{joint_range.GetAngles(joint, read_base(data, index))} do
		local limits = joint.limits[axis]
		excess[axis] = {math.min(value - limits[1], 0), math.max(value - limits[2], 0)}
	end

	return excess
end

-- turns what is put on top of the pose so that the joint stays in its range, and tells whether it had to
local function limit_joint(entry, data, on_top, left)
	local joint, excess = entry.joint, entry.excess
	local base = read_base(data, entry.index)
	Quat.SetMul(ranged, base, on_top)
	local a, b, c = joint_range.GetAngles(joint, ranged)
	local limits = joint.limits
	local x = math.clamp(a, limits[1][1] + excess[1][1] * left, limits[1][2] + excess[1][2] * left)
	local y = math.clamp(b, limits[2][1] + excess[2][1] * left, limits[2][2] + excess[2][2] * left)
	local z = math.clamp(c, limits[3][1] + excess[3][1] * left, limits[3][2] + excess[3][2] * left)

	if x == a and y == b and z == c then return false end

	joint_range.GetRotation(joint, x, y, z, ranged)
	Quat.SetMul(on_top, base:GetConjugated(), ranged)
	return true
end

-- the angles of a turn around y, then x, then z
local function get_angles(q)
	local x, y, z, w = q.x, q.y, q.z, q.w
	return math.asin(math.clamp(2 * (w * x - y * z), -1, 1)),
	math.atan2(2 * (x * z + w * y), 1 - 2 * (x * x + y * y)),
	math.atan2(2 * (x * y + w * z), 1 - 2 * (x * x + z * z))
end

function knockout_pose.Drive(state, rig, animator, entity_position, entity_rotation, dt, scale, held, dead)
	if rig.held then return end

	if state.entries and (state.rig ~= rig or animator.clip) then
		state.entries = nil
	end

	local entries = state.entries

	if not entries then
		entries = {}
		state.entries = entries
		state.rig = rig
		local skeleton = rig.skeleton
		knockout_pose.ReadLocals(rig, rig.pose.data)
		rig:ClearBones()
		rig.dirty = true
		animator.clip = nil
		animator.clip_dirty = false
		animator.fade = nil
		animator.dirty = false
		local names, parents = skeleton.BoneNames, skeleton.parents
		local masses = knockout_pose.GetMasses(rig)
		state.core = knockout_pose.GetCore(rig) * 12

		for index = 0, skeleton.BoneCount - 1 do
			local mass = masses[index]
			local joint = joint_range.GetOfBone(skeleton, index)

			if parents[index] >= 0 and (joint or mass >= MIN_MASS) then
				local world = rig:GetBone(names[index + 1])
				local heaviest, best = nil, -1

				for child = 0, skeleton.BoneCount - 1 do
					if parents[child] == index and masses[child] > best then
						heaviest, best = child, masses[child]
					end
				end

				local direction
				local axis_x = Vec3(world.m00, world.m01, world.m02)
				local axis_y = Vec3(world.m10, world.m11, world.m12)
				local axis_z = Vec3(world.m20, world.m21, world.m22)
				local twist = 1

				if heaviest then
					local child_world = rig:GetBone(names[heaviest + 1])
					direction = Vec3(
						child_world.m30 - world.m30,
						child_world.m31 - world.m31,
						child_world.m32 - world.m32
					)

					if direction:GetLength() > 1e-4 then
						direction = direction:GetNormalized()
						local along = {
							math.abs(direction:Dot(axis_x)),
							math.abs(direction:Dot(axis_y)),
							math.abs(direction:Dot(axis_z)),
						}
						twist = along[2] > along[1] and 2 or 1

						if along[3] > along[twist] then twist = 3 end
					else
						direction = nil
					end
				end

				local lightness = 1 - mass
				local swing = SWING_LIMIT + (CORE_SWING_LIMIT - SWING_LIMIT) * mass

				if not joint and joint_range.IsPerson(skeleton) then swing = LOOSE_LIMIT end

				local twist_limit = TWIST_LIMIT + (CORE_TWIST_LIMIT - TWIST_LIMIT) * mass
				entries[#entries + 1] = {
					name = names[index + 1],
					frequency = 6 + 14 * mass ^ 0.7,
					damping = 0.2 + 0.75 * mass ^ 0.5,
					kick = KICK * (CORE_PUSH + (1 - CORE_PUSH) * lightness),
					drag = DRAG * (CORE_PUSH + (1 - CORE_PUSH) * lightness),
					slack = {
						hash(index, 1) * SLACK * lightness,
						hash(index, 2) * SLACK * lightness,
						hash(index, 3) * SLACK * lightness,
					},
					flail = FLAIL * lightness ^ 4,
					flail_rate = FLAIL_RATE * (1 + 0.3 * hash(index, 4)),
					flail_phase = {
						hash(index, 5) * math.pi,
						hash(index, 6) * math.pi,
						hash(index, 7) * math.pi,
					},
					angle = {0, 0, 0},
					speed = {0, 0, 0},
					limits = {
						twist == 1 and twist_limit or swing,
						twist == 2 and twist_limit or swing,
						twist == 3 and twist_limit or swing,
					},
					index = index,
					joint = joint,
					excess = joint and get_excess(joint, rig.pose.data, index),
					child = direction and heaviest,
					matrix = Matrix44():Identity(),
				}
			end
		end
	end

	local world = rig.world

	if rig.dirty then rig:Compute() end

	local position = entity_position + entity_rotation:VecMul(
			Vec3(world[state.core + 3], world[state.core + 7], world[state.core + 11]) * scale
		)

	if state.position and dt > 0 then
		local previous = state.velocity
		velocity:Set(
			(position.x - state.position.x) / dt,
			(position.y - state.position.y) / dt,
			(position.z - state.position.z) / dt
		)
		local blend = math.min(dt * SMOOTHING, 1)
		local smoothed = state.acceleration
		smoothed:Set(
			smoothed.x + ((velocity.x - previous.x) / dt - smoothed.x) * blend,
			smoothed.y + ((velocity.y - previous.y) / dt - smoothed.y) * blend,
			smoothed.z + ((velocity.z - previous.z) / dt - smoothed.z) * blend
		)
		previous:Set(
			previous.x + (velocity.x - previous.x) * blend,
			previous.y + (velocity.y - previous.y) * blend,
			previous.z + (velocity.z - previous.z) * blend
		)
	end

	if state.rotation and dt > 0 then
		Quat.SetMul(turn, entity_rotation, state.rotation:GetConjugated())
		local sign = turn.w < 0 and -2 or 2
		spin:Set(turn.x * sign / dt, turn.y * sign / dt, turn.z * sign / dt)
	else
		spin:Set(0, 0, 0)
	end

	animator.dirty = false
	state.rotation = entity_rotation:Copy()
	state.position = position
	state.time = state.time + dt
	local ramp = math.min(state.time * RAMP_RATE, 1)
	local inverse = entity_rotation:GetConjugated()
	local acceleration = state.acceleration

	if held then acceleration = acceleration + Vec3(0, HELD_WEIGHT * ramp, 0) end

	acceleration = inverse:VecMul(acceleration)
	local length = acceleration:GetLength()

	if length > MAX_ACCELERATION then
		acceleration = acceleration * (MAX_ACCELERATION / length)
	end

	local travel = inverse:VecMul(state.velocity)
	local axis_spin = inverse:VecMul(spin)
	local spin_rate = axis_spin:GetLength()

	if spin_rate > MAX_SPIN then axis_spin = axis_spin * (MAX_SPIN / spin_rate) end

	local spin_squared = axis_spin:Dot(axis_spin)
	local core_x, core_y, core_z = world[state.core + 3], world[state.core + 7], world[state.core + 11]
	local flail = held and
		0 or
		math.min(state.velocity:GetLength() / FLAIL_SPEED, 1) * math.exp(-state.time * FLAIL_FADE) * (
			dead and
			FLAIL_DEAD or
			1
		)
	local step_time = math.min(dt, MAX_DT)
	local steps = math.ceil(step_time / MAX_STEP)
	local step = steps > 0 and step_time / steps or 0

	for _, entry in ipairs(entries) do
		local angle, speed, limits, rest = entry.angle, entry.speed, entry.limits, entry.slack
		local push_x, push_y, push_z = 0, 0, 0

		if entry.child then
			local o, c = entry.index * 12, entry.child * 12
			local dx, dy, dz = world[c + 3] - world[o + 3],
			world[c + 7] - world[o + 7],
			world[c + 11] - world[o + 11]
			local reach = math.sqrt(dx * dx + dy * dy + dz * dz)

			if reach > 1e-5 then
				dx, dy, dz = dx / reach, dy / reach, dz / reach
				-- a spinning body throws its limbs outwards
				local rx, ry, rz = world[c + 3] - core_x, world[c + 7] - core_y, world[c + 11] - core_z
				local along = rx * axis_spin.x + ry * axis_spin.y + rz * axis_spin.z
				local fx = (
						rx * spin_squared - axis_spin.x * along - acceleration.x
					) * entry.kick - travel.x * entry.drag * ramp
				local fy = (
						ry * spin_squared - axis_spin.y * along - acceleration.y
					) * entry.kick - travel.y * entry.drag * ramp
				local fz = (
						rz * spin_squared - axis_spin.z * along - acceleration.z
					) * entry.kick - travel.z * entry.drag * ramp
				local torque_x, torque_y, torque_z = dy * fz - dz * fy, dz * fx - dx * fz, dx * fy - dy * fx
				-- the push is turned into the axes the bone had before its own override, which is what the override is applied in
				local row_x = torque_x * world[o] + torque_y * world[o + 4] + torque_z * world[o + 8]
				local row_y = torque_x * world[o + 1] + torque_y * world[o + 5] + torque_z * world[o + 9]
				local row_z = torque_x * world[o + 2] + torque_y * world[o + 6] + torque_z * world[o + 10]
				local q = entry.matrix
				push_x = q.m00 * row_x + q.m10 * row_y + q.m20 * row_z
				push_y = q.m01 * row_x + q.m11 * row_y + q.m21 * row_z
				push_z = q.m02 * row_x + q.m12 * row_y + q.m22 * row_z
			end
		end

		local frequency, damping = entry.frequency, entry.damping
		local stiffness, brake = frequency * frequency, 2 * damping * frequency
		local wave, phase, reach = state.time * entry.flail_rate, entry.flail_phase, entry.flail * flail

		for _ = 1, steps do
			for axis = 1, 3 do
				local push = axis == 1 and push_x or axis == 2 and push_y or push_z
				speed[axis] = speed[axis] + (
						stiffness * (
							rest[axis] * ramp + math.sin(wave + phase[axis]) * reach - angle[axis]
						) - brake * speed[axis] + push
					) * step
				local value = angle[axis] + speed[axis] * step
				local limit = limits[axis]

				if value < -limit then
					value = -limit
					speed[axis] = 0
				elseif value > limit then
					value = limit
					speed[axis] = 0
				end

				angle[axis] = value
			end
		end

		Quat.SetMul(rotation, QuatFromAxis(angle[2], Y), QuatFromAxis(angle[1], X))
		Quat.SetMul(rotation, rotation, QuatFromAxis(angle[3], Z))

		if
			entry.joint and
			limit_joint(entry, rig.pose.data, rotation, math.exp(-state.time * RANGE_RATE))
		then
			local x, y, z = get_angles(rotation)

			if step_time > 0 then
				speed[1] = speed[1] + (x - angle[1]) / step_time
				speed[2] = speed[2] + (y - angle[2]) / step_time
				speed[3] = speed[3] + (z - angle[3]) / step_time
			end

			angle[1], angle[2], angle[3] = x, y, z
		end

		entry.matrix:Identity()
		entry.matrix:SetRotation(rotation)
		rig:SetBone(entry.name, entry.matrix, "local")
	end

	rig:Compute()
end

function knockout_pose.Release(state, rig, animator)
	animator.clip_dirty = true
	animator.dirty = true

	for _, entry in ipairs(state.entries or {}) do
		rig:ClearBone(entry.name)
	end

	rig:Compute()
end

return knockout_pose
