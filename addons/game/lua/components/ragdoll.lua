local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local system = import("goluwa/system.lua")
local Entity = import("goluwa/entities/entity.lua")
local constraints = import("goluwa/physics/constraints.lua")
local physics = import("goluwa/physics.lua")
local CapsuleShape = import("goluwa/physics/shapes/capsule.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local rows = import("goluwa/physics/constraint_rows.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local biped = import("lua/biped.lua")
local biped_pose = import("lua/biped_pose.lua")
local model_profile = import("lua/model_profile.lua")
local RagdollPart = import("lua/components/ragdoll_part.lua")
local CharacterMovement = import("lua/components/character_movement.lua")
local aim_pose = import("lua/aim_pose.lua")
local knockout_pose = import("lua/knockout_pose.lua")
local getup_pose = import("lua/getup_pose.lua")
local reel_pose = import("lua/reel_pose.lua")
local joint_range = import("lua/joint_range.lua")
local character_scale = import("lua/character_scale.lua")
local META = objects.CreateTemplate("ragdoll")
META.Network = {Limp = {"boolean", 0.1, "reliable", to_owner = true}}
META:IsSet("Limp", false)
META:StartStorable()
META:GetSet("CorpseTime", 0)
META:IsSet("HitLimp", false)
META:IsSet("CorpseWorldOnly", true)
META:IsSet("CheapCorpse", false)
META:IsSet("BoxRagdoll", false)
META:GetSet("CheapSleepThreshold", 0.5)
META:GetSet("Profile", "humanoid")
META:EndStorable()
local POSE_GAIN = 10
local POSE_RATE = 180
local ROOT_LIMP = 0.3
local ENTER_LIMP = 0.02
local EXIT_DISTANCE = 0.06
local EXIT_ANGLE = 0.2
local EXIT_FORCE_TIME = 1.5
local HOLD_LIMP = 0.8
local SETTLE_LIMP = 0.92
local HOLD_RATE = 4
local BLEND_TIME = 0.6
local SETTLE_MIN_TIME = 1
local SETTLE_MAX_TIME = 8
local SETTLE_SPEED = 0.35
local SETTLE_SPIN = 2
local NETWORK_LINGER = 1
local REST_DRIFT = 0.05
local REST_TIME = 1.5
local CORPSE_REST_SPEED = 0.6
local CORPSE_REST_SPIN = 4
local CORPSE_REST_TIME = 0.25
local CORPSE_SETTLE_TIME = 4
local GROUND_PROBE = 4
local STAND_HEIGHT = 0.05
local PART_LINEAR_DAMPING = 0.1
local PART_ANGULAR_DAMPING = 1
local PART_ROLLING_FRICTION = 6
local PART_MAX_SPEED = 40
local JOINT_FRICTION = 0.05
local CHEAP_ANGULAR_DAMPING = 3
local MIN_BOX_RADIUS = 0.075
local LANDING_PROBE = 0.04
local LANDED_ANGULAR_DAMPING = 6
local LANDED_LINEAR_DAMPING = 1.5
local LANDED_MAX_SPIN = 12
-- a body that comes down fast bounces off the ground once and goes on rolling, slippery and loose until it is slow
local LOOSE_ANGULAR_DAMPING = 1
local LOOSE_LINEAR_DAMPING = 0.3
local LOOSE_FRICTION = 0.8
local LOOSE_SPEED = 1.2
local LOOSE_TIME = 1.8
-- how fast the slide of a loose body turns into a roll, on the ground and in the hop before it, up to which spin, and how
-- much of its travel that costs
local ROLL_GRIP = 90
local ROLL_AIR_GRIP = 63
local ROLL_RADIUS = 0.3
local ROLL_MAX_SPIN = 11
local ROLL_BRAKE = 0.25
-- a body that lies along the way it goes hardly rolls, it is turned across
local ROLL_ALONG = 0.3
local ROLL_TURN = 60
local ROLL_TURN_SPEED = 7
local BOUNCE_MIN_FALL = 3.5
local BOUNCE_STOPPED = 0.4
local BOUNCE = 0.32
local BOUNCE_MAX_SPEED = 3
local BOUNCE_TRAVEL = 0.65
local BOUNCE_SPIN = 0.8
local BOUNCE_ROLL = 0.9
local BOUNCE_MAX_SPIN = 10
local LANDING_OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}
-- how far a thrown body turns before it hits the ground: a little past lying flat, so that its shoulders land first
local TUMBLE_ANGLE = math.rad(112)
local FLAT_TUMBLE_ANGLE = math.rad(165)
local TUMBLE_MIN_RATE = 1.5
local TUMBLE_MAX_RATE = 14
local SPIN_RATE = 4
local SPIN_PER_SPEED = 0.6
local TUMBLE_TWIST = 0.9
local MIN_AIRTIME = 0.35
local MAX_AIRTIME = 2
local MAX_FLIGHT_TIME = 8
local LANDED_REST_SPEED = 0.5
local LANDED_REST_TIME = 0.45
local LANDED_MIN_TIME = 0.8
local LANDED_MAX_TIME = 3
local RISING_SPEED = 0.5
local RELEASE_JITTER = 0.4
local RELEASE_SPIN = 1.5
local TOUCH_MARGIN = 0.02
local SPRING_HERTZ = 1
local SPRING_LIMIT_HERTZ = 12
local SPRING_DAMPING = 2
local SPRING_ZONE = 0.5
local neutral_rotation = Quat()
local neutral_state = {}
local FLING_MIN_SPEED = 1
local FLING_FULL_SPEED = 4
local FLING_RATE = 8
local FLING_STRENGTH = 0.8
local FLING_SOFTEN = 0.85
local FLING_HOLD = 2
local FLING_FADE = 0.5
local FLING_ARM_SPLAY = 0.5
local FLING_LEG_SPLAY = 0.3
local UP = Vec3(0, 1, 0)
local fling_axis = Vec3()
local fling_rotation = Quat()
local local_center = Vec3()
local world_offset = Vec3()
local local_rotation = Quat()
local world_rotation = Quat()
local pose_bone_rotation = Quat()
local pose_bone_direction = Vec3()
local pose_bone_frame = Quat()
local blend_position = Vec3()
local part_axis = Vec3()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.bones = {}
	self.parts = {}
	self.part_by_name = {}
	self.part_by_role = {}
	self.free_set = {}
	self.pose_bones = {}
	self.total_mass = 0
	self.sources = {}
	self.impulses = {}
	self.held = {}
	self.grabs = 0
	self.dynamic_count = 0
	self.frozen_count = 0
	self.fling = 0
	self.fling_age = 0
	self.fling_floor = 0
	self.fling_direction = Vec3(0, 0, 1)
	self.pose_rotation = Quat()
	self.fling_side_x, self.fling_side_z = 1, 0
	self.global_active = false
	self.rising = false
	self.previous_velocities = {}
	self.dead_time = 0
	self.corpse_age = 0
	self.rest_time = 0
	self.corpse_still = 0
	self.time = 0
	self.walking = nil
	self:AddGlobalEvent("PhysicsUpdate")
	self:AddGlobalEvent("Update")
	self:AddGlobalEvent("KeepDrawn", {event_name = "LateUpdate", priority = -200})
end

local function get_scale(self)
	return character_scale.Get(self.Owner)
end

function META:GetProfile()
	local profile = self.profile

	if profile then return profile end

	if self.Profile == "model" then
		profile = model_profile.Get(self.Owner.model.ModelPath)
	else
		profile = biped.Profiles[self.Profile]
		local scale = get_scale(self)

		if scale ~= 1 then
			local scaled = table.shallow_copy(profile)
			scaled.Parts = {}

			for i, definition in ipairs(profile.Parts) do
				local part = table.shallow_copy(definition)
				part.Radius = definition.Radius * scale
				part.Length = definition.Length and definition.Length * scale
				part.ToOffset = definition.ToOffset and definition.ToOffset * scale
				scaled.Parts[i] = part
			end

			profile = scaled
		end
	end

	self.profile = profile
	return profile
end

local scratch_bone = Matrix44():Identity()

local function scale_bone(matrix, scale)
	matrix.m30 = matrix.m30 * scale
	matrix.m31 = matrix.m31 * scale
	matrix.m32 = matrix.m32 * scale
	return matrix
end

local function read_biped_bones(self, rig)
	biped.ReadBones(rig, self.bones, {})
	local scale = get_scale(self)

	if scale ~= 1 then
		for _, matrix in pairs(self.bones) do
			scale_bone(matrix, scale)
		end
	end
end

local function set_rig_bone(rig, name, matrix, scale)
	aim_pose.CopyMatrix(scratch_bone, matrix)
	scale_bone(scratch_bone, 1 / scale)
	rig:SetBone(name, scratch_bone, "model")
end

function META:GetRig()
	local driver = self.Owner.character_pose.driver
	local animator = driver and driver.Owner.animator

	if not animator and self:GetProfile().Model then
		animator = self.Owner.animator
	end

	return animator and animator:GetRig(), driver
end

-- the rig carries the overrides of the last DriveRig until the next animation update clears them, the pose has to come from before them
function META:ReadPoseBones(rig)
	local pose_bones = self.pose_bones

	for _, definition in ipairs(self.profile.Parts) do
		local name = definition.Bone
		pose_bones[name] = scale_bone(rig:GetBone(name, pose_bones[name]), get_scale(self))
	end
end

function META:ComputePose()
	if self.landed then return end

	local owner = self.Owner
	local pose = owner.character_pose
	local rig, driver = self:GetRig()
	local profile = self:GetProfile()

	if profile.Model then
		if rig and not self.driven_rig then self:ReadPoseBones(rig) end

		for _, definition in ipairs(profile.Parts) do
			local name = definition.Bone
			self.bones[name] = self.pose_bones[name] or profile.Rest[name]
		end

		if not self.frames then self:BuildFrames() end

		return
	end

	if rig then
		if next(driver.bones) then
			local scale = get_scale(self)

			if scale == 1 then
				self.bones = driver.bones
			else
				local scaled = self.scaled_bones or {}
				self.scaled_bones = scaled

				for name, matrix in pairs(driver.bones) do
					local copy = scaled[name] or Matrix44():Identity()
					scaled[name] = copy
					aim_pose.CopyMatrix(copy, matrix)
					scale_bone(copy, scale)
				end

				self.bones = scaled
			end
		else
			read_biped_bones(self, rig)
		end

		if not self.frames then self:BuildFrames() end

		return
	end

	if self.Profile == "eye" then
		self.bones = owner.procedural_pose:GetPoseBones()
		return
	end

	local holder = owner.weapon_holder
	local right = holder and holder:GetPosedWeapon("right")
	local left = holder and holder:GetPosedWeapon("left")
	biped_pose.Compute(
		self.bones,
		owner.character_movement:GetHeight(),
		pose.crouch_alpha,
		pose,
		right and right.weapon,
		left and left.weapon
	)
end

-- a part is fixed to its bone: where the segment sits in the bone's own frame never changes, so the part follows the animation
-- and the bone follows the part without sampling anything at the moment of death
function META:BuildFrames()
	local frames = {}
	local profile = self.profile
	local part_bones = {}
	local owner_of = {}

	if profile.Model then
		for _, definition in ipairs(profile.Parts) do
			frames[definition.Name] = {
				rotation = definition.Frame.rotation:Copy(),
				center = definition.Frame.center,
			}
		end

		self.attached = {}
		self.part_bones = part_bones
		self.owner_of = owner_of
		self.frames = frames
		return
	end

	for _, definition in ipairs(profile.Parts) do
		part_bones[definition.Bone] = true
		owner_of[definition.Bone] = definition.Name
		local bone = self.bones[definition.Bone]
		local from, to = self.bones[definition.From], self.bones[definition.To]
		local offset = definition.ToOffset
		local dx, dy, dz = to.m30 - from.m30, to.m31 - from.m31, to.m32 - from.m32

		if offset then dx, dy, dz = dx + offset.x, dy + offset.y, dz + offset.z end

		local inverse = bone:GetRotation():GetConjugated()
		local direction = inverse:VecMul(Vec3(dx, dy, dz))
		local center = inverse:VecMul(
			Vec3(
				from.m30 - bone.m30 + dx * 0.5,
				from.m31 - bone.m31 + dy * 0.5,
				from.m32 - bone.m32 + dz * 0.5
			)
		)
		local rotation = Quat()
		aim_pose.SetBetween(rotation, 0, 1, 0, direction.x, direction.y, direction.z)
		frames[definition.Name] = {rotation = rotation, center = center}
	end

	local attached = {}

	for _, entry in ipairs(biped.Bones) do
		local name = entry[1]
		local parent = profile.Attach and profile.Attach[name] or entry[2]

		if not part_bones[name] and parent and self.bones[name] and self.bones[parent] then
			attached[#attached + 1] = {
				name = name,
				parent = parent,
				matrix = self.bones[name]:GetMultiplied(self.bones[parent]:GetInverse()),
			}
			owner_of[name] = owner_of[parent]
		end
	end

	self.attached = attached
	self.part_bones = part_bones
	self.owner_of = owner_of
	self.frames = frames
end

function META:GetPartTarget(definition)
	local frame = self.frames and self.frames[definition.Name]

	if frame then
		local bone = self.bones[definition.Bone]
		local bone_rotation = bone:GetRotation()
		Quat.SetVecMul(local_center, bone_rotation, frame.center)
		local_center:Set(local_center.x + bone.m30, local_center.y + bone.m31, local_center.z + bone.m32)
		Quat.SetMul(local_rotation, bone_rotation, frame.rotation)
	else
		local bones = self.bones
		local from, to = bones[definition.From], bones[definition.To]
		local offset = definition.ToOffset
		local dx, dy, dz = to.m30 - from.m30, to.m31 - from.m31, to.m32 - from.m32

		if offset then dx, dy, dz = dx + offset.x, dy + offset.y, dz + offset.z end

		local_center:Set(from.m30 + dx * 0.5, from.m31 + dy * 0.5, from.m32 + dz * 0.5)
		-- the arc is taken in the bone's frame: from world up it flips the twist of limbs that hang down whenever the body tilts
		local bone_rotation = bones[definition.Bone]:GetRotation(pose_bone_rotation):Conjugate()
		pose_bone_direction:Set(dx, dy, dz)
		Quat.SetVecMul(pose_bone_direction, bone_rotation, pose_bone_direction)
		aim_pose.SetBetween(
			pose_bone_frame,
			0,
			1,
			0,
			pose_bone_direction.x,
			pose_bone_direction.y,
			pose_bone_direction.z
		)
		Quat.SetMul(local_rotation, bone_rotation:Conjugate(), pose_bone_frame)
	end

	local transform = self.Owner.transform
	local rotation = transform:GetRotation()
	Quat.SetVecMul(world_offset, rotation, local_center)
	Quat.SetMul(world_rotation, rotation, local_rotation)
	local position = transform:GetPosition()
	world_offset:Set(world_offset.x + position.x, world_offset.y + position.y, world_offset.z + position.z)
	return world_offset, world_rotation
end

function META:UpdateTargets(dt)
	self:ComputePose()

	for _, part in ipairs(self.parts) do
		local position, rotation = self:GetPartTarget(part.definition)
		local last = part.last_target

		if last and dt > 0 then
			part.pose_velocity:Set((position.x - last.x) / dt, (position.y - last.y) / dt, (position.z - last.z) / dt)
		end

		part.target_position:Set(position.x, position.y, position.z)
		part.target_rotation:Set(rotation.x, rotation.y, rotation.z, rotation.w)
		part.last_target = last or Vec3()
		part.last_target:Set(position.x, position.y, position.z)
	end

	local transform = self.Owner.transform
	local position = transform:GetPosition()
	self.pose_rotation:CopyFrom(transform:GetRotation())

	for _, part in ipairs(self.parts) do
		local definition = part.joint_definition

		if definition then
			local bone = self.bones[definition.Anchor]
			part.anchor_target:Set(bone.m30, bone.m31, bone.m32)
			Quat.SetVecMul(part.anchor_target, self.pose_rotation, part.anchor_target)
			part.anchor_target:Set(
				part.anchor_target.x + position.x,
				part.anchor_target.y + position.y,
				part.anchor_target.z + position.z
			)
		end
	end

	if self.flinging and self.global_active then self:UpdateFling(dt) end
end

local function set_limb_springs(self, scale)
	for _, part in ipairs(self.parts) do
		local joint = part.joint

		if part.fling_side and joint then
			joint.SpringHertz = SPRING_HERTZ * scale
			joint.SpringLimitHertz = SPRING_LIMIT_HERTZ * scale
		end
	end
end

-- arms and legs of a thrown body trail out straight behind its travel, spread a little to either side
function META:UpdateFling(dt)
	local velocity = self.parts[1].body.Velocity
	local speed = velocity:GetLength()
	self.fling_age = self.fling_age + dt
	local fade = 1 - math.clamp((self.fling_age - FLING_HOLD) / FLING_FADE, 0, 1)

	if fade <= 0 then
		self.flinging = false
		self.fling = 0
		set_limb_springs(self, 1)
		return
	end

	local want = math.max(
			math.clamp((speed - FLING_MIN_SPEED) / (FLING_FULL_SPEED - FLING_MIN_SPEED), 0, 1),
			self.fling_floor
		) * fade
	self.fling = self.fling + math.clamp(want - self.fling, -FLING_RATE * dt, FLING_RATE * dt)
	set_limb_springs(self, 1 - self.fling * FLING_SOFTEN)

	if speed > FLING_MIN_SPEED then
		self.fling_direction:Set(-velocity.x / speed, -velocity.y / speed, -velocity.z / speed)
	end

	local back = self.fling_direction
	local side_length = math.sqrt(back.x * back.x + back.z * back.z)

	if side_length < 1e-3 then
		self.fling_side_x, self.fling_side_z = 1, 0
	else
		self.fling_side_x, self.fling_side_z = back.z / side_length, -back.x / side_length
	end
end

function META:DrivePart(part, teleport, position, rotation)
	position = position or part.target_position
	rotation = rotation or part.target_rotation
	local transform = part.entity.transform
	transform:SetPosition(position:Copy())
	transform:SetRotation(rotation:Copy())

	if teleport then part.body:Teleport(position, rotation) end
end

function META:Build()
	local owner = self.Owner
	self:ComputePose()
	local profile = self.profile
	local profile_mass = 0

	for _, definition in ipairs(profile.Parts) do
		profile_mass = profile_mass + definition.Mass
	end

	local mass_scale = owner.character_movement.BodyMass / profile_mass
	local joint_of = {}

	for _, definition in ipairs(profile.Joints) do
		joint_of[definition.Child] = definition
	end

	for _, definition in ipairs(profile.Parts) do
		local length = definition.Length

		if not length then
			local from, to = self.bones[definition.From], self.bones[definition.To]
			local offset = definition.ToOffset or Vec3()
			length = Vec3(
				to.m30 - from.m30 + offset.x,
				to.m31 - from.m31 + offset.y,
				to.m32 - from.m32 + offset.z
			):GetLength()
		end

		local position, rotation = self:GetPartTarget(definition)
		local entity = Entity.New{
			Name = "ragdoll_" .. definition.Name,
			transform = {Position = position:Copy(), Rotation = rotation:Copy()},
			rigid_body = {
				Shape = CapsuleShape.New(definition.Radius, length + definition.Radius * 2),
				MotionType = "kinematic",
				Mass = definition.Mass * mass_scale,
				AutomaticMass = false,
				Friction = self:GetFriction(),
				FrictionCombineMode = "multiply",
				LinearDamping = PART_LINEAR_DAMPING,
				AngularDamping = PART_ANGULAR_DAMPING,
				CollisionGroup = usercmd.RAGDOLL_PART_COLLISION_GROUP,
				CollisionMask = 0,
				NavObstacle = false,
			},
			ragdoll_part = {Group = definition.Name, Multiplier = definition.Multiplier},
		}
		entity.ragdoll_part.Character = owner
		local joint_definition = joint_of[definition.Name]
		local side = definition.Name:match("_([lr])$")
		local part = {
			fling_side = side and (side == "l" and 1 or -1),
			fling_splay = definition.Name:find("arm") and FLING_ARM_SPLAY or FLING_LEG_SPLAY,
			definition = definition,
			entity = entity,
			body = entity.rigid_body,
			half = length * 0.5,
			joint_definition = joint_definition,
			parent = joint_definition and self.part_by_name[joint_definition.Parent],
			children = {},
			limp = 0,
			dynamic = false,
			ignored = {},
			target_position = Vec3(),
			target_rotation = Quat(),
			anchor_target = joint_definition and Vec3(),
			pose_velocity = Vec3(),
		}
		part.body:SetTraceOwner(owner)

		if part.parent then table.insert(part.parent.children, part) end

		self.parts[#self.parts + 1] = part
		self.total_mass = self.total_mass + definition.Mass * mass_scale
		self.part_by_name[definition.Name] = part
		self.part_by_role[definition.Role] = self.part_by_role[definition.Role] or part
	end

	for _, part in ipairs(self.parts) do
		owner.rigid_body:IgnoreCollisionWith(part.body)
	end

	self:UpdateTargets(0)

	for _, part in ipairs(self.parts) do
		if part.parent then
			part.neutral = part.parent.target_rotation:GetConjugated() * part.target_rotation
		end

		self:DrivePart(part, true)
	end
end

function META:SetPartsCollidable(collidable)
	for _, part in ipairs(self.parts) do
		if not part.dynamic then part.body:SetCollisionEnabled(collidable) end
	end
end

local get_segment_distance

do
	local d1, d2, r = Vec3(), Vec3(), Vec3()

	function get_segment_distance(p1, axis_1, half_1, p2, axis_2, half_2)
		do
			local ax, ay, az = axis_1.x * half_1, axis_1.y * half_1, axis_1.z * half_1
			local bx, by, bz = axis_2.x * half_2, axis_2.y * half_2, axis_2.z * half_2
			d1:Set(ax * 2, ay * 2, az * 2)
			d2:Set(bx * 2, by * 2, bz * 2)
			r:Set(p1.x - ax - (p2.x - bx), p1.y - ay - (p2.y - by), p1.z - az - (p2.z - bz))
		end

		p1, axis_1, half_1, p2, axis_2, half_2 = nil, nil, nil, nil, nil, nil
		local a, c, b = d1:Dot(d1), d1:Dot(r), d1:Dot(d2)
		local s, t

		do
			local e, f = d2:Dot(d2), d2:Dot(r)
			local denominator = a * e - b * b
			s = denominator > 1e-9 and math.clamp((b * f - c * e) / denominator, 0, 1) or 0
			t = (b * s + f) / e
		end

		if t < 0 then
			t = 0
			s = math.clamp(-c / a, 0, 1)
		elseif t > 1 then
			t = 1
			s = math.clamp((b - c) / a, 0, 1)
		end

		local dx = r.x + d1.x * s - d2.x * t
		local dy = r.y + d1.y * s - d2.y * t
		local dz = r.z + d1.z * s - d2.z * t
		return math.sqrt(dx * dx + dy * dy + dz * dz)
	end
end

local HINGE_LIMITS = {{"LowerAngle", "UpperAngle"}}
local RAGDOLL_LIMITS = {
	{"TwistMin", "TwistMax"},
	{"SwingYMin", "SwingYMax"},
	{"SwingZMin", "SwingZMax"},
}
-- how fast a joint that was made beyond its range is brought back, radians per second
local NARROW_RATE = 2

-- limits are measured from the pose a joint is built in, which is why a part that joins a parent that has moved off its pose
-- is placed where that parent now has it (attach_rotation turns what the pose says into what the parent does)
-- where the frame of a joint of the rig is on a part
local function get_part_frame(self, rig, name, part, frame)
	local bone = rig:GetBone(biped.GetBoneName(rig, name)):GetRotation()
	local fix = bone:GetConjugated() * biped.GetBone(rig, name):GetRotation()
	return (fix * self.frames[part.definition.Name].rotation):GetConjugated() * frame
end

-- a joint of a person turns as far as theirs do, whatever pose they are in when they go limp
function META:BuildRangedJoint(part, anchor)
	local rig = self:GetRig()

	if self.Profile ~= "humanoid" or not rig or not self.frames then
		return nil
	end

	local parent = part.parent
	local parent_name, name = parent.definition.Bone, part.definition.Bone
	local range = joint_range.Get(
		rig.skeleton,
		name,
		rig.skeleton:GetBoneIndex(biped.GetBoneName(rig, parent_name)),
		part.definition.Name
	)

	if not range then return nil end

	local parent_frame = get_part_frame(self, rig, parent_name, parent, range.parent_frame)
	local frame = get_part_frame(self, rig, name, part, range.child_frame)
	local world_frame = parent.body.Rotation * parent_frame
	local limits = {}

	for axis, value in ipairs{joint_range.GetAnglesBetween(world_frame, part.body.Rotation * frame)} do
		limits[axis] = {math.min(range.limits[axis][1], value), math.max(range.limits[axis][2], value)}
		limits[axis].value = value
	end

	local joint
	part.widened = {}

	for axis, keys in ipairs(range.hinge and HINGE_LIMITS or RAGDOLL_LIMITS) do
		for i, key in ipairs(keys) do
			if limits[axis][i] ~= range.limits[axis][i] then
				part.widened[key] = {at = limits[axis][i], to = range.limits[axis][i]}
			end
		end
	end

	if range.hinge then
		joint = constraints.Hinge(
			parent.body,
			part.body,
			anchor,
			world_frame:VecMul(Vec3(1, 0, 0)),
			{LowerAngle = limits[1][1], UpperAngle = limits[1][2], Friction = JOINT_FRICTION}
		)
		-- how far the limb is turned around itself stays as it is
		parent_frame = parent.body.Rotation:GetConjugated() * part.body.Rotation * frame * QuatFromAxis(-limits[1].value, Vec3(1, 0, 0))
	else
		joint = constraints.Ragdoll(
			parent.body,
			part.body,
			anchor,
			world_frame:VecMul(Vec3(1, 0, 0)),
			{
				TwistMin = limits[1][1],
				TwistMax = limits[1][2],
				SwingYMin = limits[2][1],
				SwingYMax = limits[2][2],
				SwingZMin = limits[3][1],
				SwingZMax = limits[3][2],
				TwistFriction = JOINT_FRICTION,
				SwingFriction = JOINT_FRICTION,
			}
		)
	end

	joint.LocalFrame0 = parent_frame
	joint.LocalFrame1 = frame
	return joint
end

function META:NarrowJoints(dt)
	for _, part in ipairs(self.parts) do
		if part.joint and part.widened then
			for key, limit in pairs(part.widened) do
				local step = NARROW_RATE * dt
				limit.at = limit.at + math.clamp(limit.to - limit.at, -step, step)
				part.joint[key] = limit.at

				if limit.at == limit.to then part.widened[key] = nil end
			end
		end
	end
end

function META:BuildJoint(part, attach_rotation)
	local definition = part.joint_definition
	local parent = part.parent
	local entity_rotation = self.pose_rotation
	local anchor = parent.body.Position + attach_rotation:VecMul(part.anchor_target - parent.target_position)
	local ranged = self:BuildRangedJoint(part, anchor)

	if ranged then return ranged end

	if definition.Hinge then
		local bend = math.acos(
			math.clamp(parent.target_rotation:VecMul(UP):Dot(part.target_rotation:VecMul(UP)), -1, 1)
		)
		local pose_angle = definition.Hinge[2] > 0 and bend or -bend
		return constraints.Hinge(
			parent.body,
			part.body,
			anchor,
			attach_rotation:VecMul(entity_rotation:VecMul(Vec3(1, 0, 0))),
			{
				LowerAngle = definition.Hinge[1] - pose_angle,
				UpperAngle = definition.Hinge[2] - pose_angle,
				Friction = JOINT_FRICTION,
			}
		)
	end

	return constraints.Ragdoll(
		parent.body,
		part.body,
		anchor,
		attach_rotation:VecMul(part.target_rotation:VecMul(UP)),
		{
			TwistMin = -definition.Twist,
			TwistMax = definition.Twist,
			SwingYMin = -definition.Swing,
			SwingYMax = definition.Swing,
			SwingZMin = -definition.Swing,
			SwingZMax = definition.Swing,
			TwistFriction = JOINT_FRICTION,
			SwingFriction = JOINT_FRICTION,
		}
	)
end

function META:SetCheapJoint(part)
	local joint = part.joint
	joint:ClearSpring()
	part.body:SetAngularDamping(CHEAP_ANGULAR_DAMPING)

	if joint.Friction then
		joint.Friction = 0
		joint.FrictionImpulse = 0
	else
		joint.TwistFriction = 0
		joint.SwingFriction = 0
		joint.FrictionImpulses = {0, 0, 0}
	end
end

function META:SetCheapSleep(part)
	local body = part.body
	part.sleep_linear = part.sleep_linear or body.SleepLinearThreshold
	part.sleep_angular = part.sleep_angular or body.SleepAngularThreshold
	body:SetSleepLinearThreshold(self.CheapSleepThreshold)
	body:SetSleepAngularThreshold(self.CheapSleepThreshold)
end

-- a body falls as heavily as the characters around it
function META:GetGravityScale()
	local movement = self.Owner.character_movement
	return movement.Gravity * (
			self.rising and
			movement.RiseGravity or
			movement.FallGravity
		) / self.Owner.rigid_body:GetPhysics().Gravity:GetLength()
end

-- the extra weight does not shorten how far it slides
function META:GetFriction()
	return CharacterMovement.RagdollFriction / self:GetGravityScale()
end

function META:UpdateGravity(body)
	local rising = body.Velocity.y > RISING_SPEED

	if rising == self.rising then return end

	self.rising = rising
	local scale = self:GetGravityScale()

	if self.box_entity then
		body:SetGravityScale(scale)
		return
	end

	for _, part in ipairs(self.parts) do
		if part.dynamic then part.body:SetGravityScale(scale) end
	end
end

function META:MakeDynamic(part, keep_pose, jitter)
	local body = part.body
	local cheap = self.CheapCorpse and (self.landed or self.Owner.health:IsDead())
	local parent = part.parent

	if not keep_pose then
		if parent then
			local conjugate = parent.target_rotation:GetConjugated()
			self:DrivePart(
				part,
				true,
				parent.body.Position + parent.body.Rotation:VecMul(conjugate:VecMul(part.target_position - parent.target_position)),
				parent.body.Rotation * conjugate * part.target_rotation
			)
		else
			self:DrivePart(part, true)
		end
	end

	if parent then
		local joint = self:BuildJoint(part, parent.body.Rotation * parent.target_rotation:GetConjugated())
		part.joint = joint

		if cheap then
			self:SetCheapJoint(part)
		else
			local s0, s1 = joint:LoadStates()
			Quat.SetMul(neutral_rotation, parent.body.Rotation, part.neutral)
			Quat.SetMul(neutral_rotation, neutral_rotation, joint.LocalFrame1)
			neutral_state.qx, neutral_state.qy, neutral_state.qz, neutral_state.qw = neutral_rotation.x, neutral_rotation.y, neutral_rotation.z, neutral_rotation.w

			if part.joint_definition.Hinge then
				local angle = joint:UpdateAngle(s0, s1)
				local delta = rows.GetTwist(s0, neutral_state) - joint.RawAngle

				if delta > math.pi then
					delta = delta - 2 * math.pi
				elseif delta < -math.pi then
					delta = delta + 2 * math.pi
				end

				joint:SetSpring(angle + delta, SPRING_HERTZ, SPRING_LIMIT_HERTZ, SPRING_DAMPING, SPRING_ZONE)
			else
				joint:SetSpring(
					{rows.GetSwingTwist(s0, neutral_state)},
					SPRING_HERTZ,
					SPRING_LIMIT_HERTZ,
					SPRING_DAMPING,
					SPRING_ZONE
				)
			end
		end

		local axis = body.Rotation:VecMul(UP)

		for _, other in ipairs(self.parts) do
			if
				other ~= part and
				not (
					body.IgnoredBodies and
					body.IgnoredBodies[other.body]
				)
				and
				get_segment_distance(
					body.Position,
					axis,
					part.half,
					other.body.Position,
					other.body.Rotation:VecMul(UP),
					other.half
				) < part.definition.Radius + other.definition.Radius + TOUCH_MARGIN
			then
				body:IgnoreCollisionWith(other.body)
				part.ignored[#part.ignored + 1] = other.body
			end
		end
	end

	body:SetCollisionEnabled(true)
	body:SetCollisionMask(-1)
	body:SetCollideWorldOnly(self.landed or self.CorpseWorldOnly and self.Owner.health:IsDead())
	body:SetCCD(not cheap)

	-- a living body would fall asleep propped up on its head and feet
	if cheap and self.Owner.health:IsDead() then self:SetCheapSleep(part) end

	body:SetMaxLinearSpeed(PART_MAX_SPEED)
	body:SetGravityScale(self:GetGravityScale())
	body:SetFrictionCombineMode("multiply")
	body:SetRollingFriction(PART_ROLLING_FRICTION)
	body:SetRollingFrictionCombineMode("max")
	body:SetMotionType("dynamic")
	local velocity = part.pose_velocity
	local jitter_x, jitter_z, spin_x, spin_z = 0, 0, 0, 0

	if jitter then
		jitter_x, jitter_z = math.randomf(-RELEASE_JITTER, RELEASE_JITTER),
		math.randomf(-RELEASE_JITTER, RELEASE_JITTER)
		spin_x, spin_z = math.randomf(-RELEASE_SPIN, RELEASE_SPIN),
		math.randomf(-RELEASE_SPIN, RELEASE_SPIN)
	end

	body:SetVelocity(Vec3(velocity.x + jitter_x, velocity.y, velocity.z + jitter_z))
	body:SetAngularVelocity(Vec3(spin_x, 0, spin_z))
	body:Wake()
	part.dynamic = true
	part.exit_time = nil
	part.network_until = nil
	self.dynamic_count = self.dynamic_count + 1
	part.entity.ragdoll_part:SetLimp(true)
	local character_id = SERVER and self.Owner.network and self.Owner.network.NetworkId or -1

	if character_id ~= -1 then
		part.entity.ragdoll_part:SetCharacterId(character_id)

		if not part.entity.network then part.entity:AddComponent("network") end
	end
end

function META:RemoveJoint(part)
	if part.joint then
		part.joint:Remove()
		part.joint = nil
	end

	for _, other in ipairs(part.ignored) do
		part.body:RestoreCollisionWith(other)
	end

	part.ignored = {}
end

function META:MakeKinematic(part)
	self:RemoveJoint(part)
	part.body:SetMotionType("kinematic")
	part.body:SetCollisionMask(0)
	part.body:SetCollideWorldOnly(false)

	if part.sleep_linear then
		part.body:SetSleepLinearThreshold(part.sleep_linear)
		part.body:SetSleepAngularThreshold(part.sleep_angular)
		part.sleep_linear = nil
		part.sleep_angular = nil
	end

	self:DrivePart(part, true)
	part.dynamic = false
	self.dynamic_count = self.dynamic_count - 1
	part.entity.ragdoll_part:SetLimp(false)
	part.network_until = self.time + NETWORK_LINGER
end

function META:IsSettled()
	for _, part in ipairs(self.parts) do
		local body = part.body

		if
			body.Velocity:GetLength() > SETTLE_SPEED or
			body.AngularVelocity:GetLength() > SETTLE_SPIN
		then
			return false
		end
	end

	return true
end

function META:FreezeCorpse()
	self.corpse_static = true

	for _, part in ipairs(self.parts) do
		part.body:SetVelocity(Vec3())
		part.body:SetAngularVelocity(Vec3())
		part.body:SetMotionType("static")
	end
end

function META:ThawCorpse()
	self.corpse_static = false
	self.rest_time = 0

	for _, part in ipairs(self.parts) do
		if not part.frozen then
			part.body:SetMotionType("dynamic")
			part.body:Wake()
		end
	end
end

function META:UpdateRest(dt)
	if self.corpse_static then return end

	if self.CheapCorpse then
		local asleep = true

		for _, part in ipairs(self.parts) do
			if part.body:GetAwake() then
				asleep = false

				break
			end
		end

		if asleep then
			self:FreezeCorpse()
			return
		end

		self.corpse_age = self.corpse_age + dt
		local still, grounded, slow = true, false, true

		for _, part in ipairs(self.parts) do
			local body = part.body

			if body.Velocity:GetLength() > CORPSE_REST_SPEED then
				still, slow = false, false

				break
			end

			if body.AngularVelocity:GetLength() > CORPSE_REST_SPIN then still = false end

			if body.Grounded then grounded = true end
		end

		if slow and self.corpse_age >= CORPSE_SETTLE_TIME then
			still, grounded = true, true
		end

		if still and grounded then
			self.corpse_still = self.corpse_still + dt

			if self.corpse_still >= CORPSE_REST_TIME then
				for _, part in ipairs(self.parts) do
					part.body:Sleep()
				end

				self:FreezeCorpse()
				return
			end
		else
			self.corpse_still = 0
		end
	end

	local anchors = self.rest_anchors

	if not anchors then
		anchors = {}
		self.rest_anchors = anchors
	end

	if self.rest_time == 0 then
		for i, part in ipairs(self.parts) do
			anchors[i] = anchors[i] or Vec3()
			anchors[i]:CopyFrom(part.body.Position)
		end
	else
		for i, part in ipairs(self.parts) do
			local position = part.body.Position
			local anchor = anchors[i]
			local dx, dy, dz = position.x - anchor.x, position.y - anchor.y, position.z - anchor.z

			if dx * dx + dy * dy + dz * dz > REST_DRIFT * REST_DRIFT then
				self.rest_time = 0
				return
			end
		end
	end

	self.rest_time = self.rest_time + dt

	if self.rest_time < REST_TIME then return end

	for _, part in ipairs(self.parts) do
		part.body:Sleep()
	end
end

function META:FindPart(key)
	return self.part_by_name[key] or self.part_by_role[key]
end

function META:GetPartLimp(name)
	local part = self:FindPart(name)
	return part and part.limp or 0
end

function META:GetJoints()
	local joints = {}

	for _, part in ipairs(self.parts) do
		if part.joint then joints[#joints + 1] = part.joint end
	end

	return joints
end

function META:Capture()
	self.landed = nil

	if not self.parts[1] then return end

	if self.box_entity then self:RemoveBox() end

	self.sources = {}
	self.impulses = {}

	for body, mass in pairs(self.held) do
		body:SetMass(mass)
	end

	self.held = {}
	self.grabs = 0
	self.frozen_count = 0
	self.hold = nil
	self.blend = nil
	self.flinging = false
	self.thrown = false
	self.fling = 0
	self.global_active = false
	self.rising = false
	self.previous_velocities = {}
	self.dead_time = 0
	self.corpse_age = 0
	self.rest_time = 0
	self:SetLimp(false)
	self:UpdateTargets(0)

	for _, part in ipairs(self.parts) do
		self:RemoveJoint(part)

		if part.dynamic then
			part.dynamic = false
			self.dynamic_count = self.dynamic_count - 1
		end

		part.limp = 0
		part.frozen = false
		part.entity.ragdoll_part:SetLimp(false)

		if part.entity.network then part.entity:RemoveComponent("network") end

		part.network_until = nil
		part.body:SetMotionType("kinematic")
		part.body:SetCollisionMask(0)
		self:DrivePart(part, true)
	end
end

function META:EnterGlobal(dead)
	local owner = self.Owner
	self.global_active = true

	if self.profile.Model then
		self.follow_offset = self.parts[1].target_position - owner.transform:GetPosition()
	end

	self.limp_mode = owner.character_movement.mode
	owner.rigid_body:SetCollisionEnabled(false)
	owner.rigid_body:SetMotionType("kinematic")
	self:SetLimp(true)
	self.previous_velocities = {}

	if not dead then owner:CallLocalEvent("OnCharacterModeChanged", "limp") end
end

-- a held limb pulls the rest of the body along, and how much the rest of the body resists is the hold strength
function META:Grab(body)
	if self.corpse_static then self:ThawCorpse() end

	self.grabs = self.grabs + 1
	self.held[body] = body:GetMass()
	body:SetMass(self.total_mass)
	local hold = self.hold or {value = ROOT_LIMP}
	self.hold = hold
	hold.held = true
	hold.timer = 0
	hold.target = HOLD_LIMP

	if network.HasAuthority() then self:UpdateLimp(0) end
end

function META:Ungrab(body)
	if body.BoxRagdoll then
		self:UngrabBox()
		return
	end

	self.grabs = math.max(self.grabs - 1, 0)
	body:SetMass(self.held[body])
	self.held[body] = nil

	if self.grabs > 0 or not self.hold then return end

	self.hold.held = false
	self.hold.timer = 0
	self.hold.target = SETTLE_LIMP
end

do
	local function find_part(self, body)
		for _, part in ipairs(self.parts) do
			if part.body == body then return part end
		end
	end

	-- a frozen part is static and left alone by the pose, the body stays limp while any part is frozen
	function META:Freeze(body)
		local part = find_part(self, body)
		part.frozen = true
		self.frozen_count = self.frozen_count + 1
		body:SetVelocity(Vec3())
		body:SetAngularVelocity(Vec3())
		body:SetMotionType("static")
	end

	function META:Unfreeze(body)
		local part = find_part(self, body)

		if not part.frozen then return end

		part.frozen = false
		self.frozen_count = self.frozen_count - 1
		body:SetMotionType("dynamic")
		body:Wake()
		self.hold = self.hold or
			{value = SETTLE_LIMP, held = false, timer = 0, target = SETTLE_LIMP}
	end
end

function META:StartFling(floor)
	self.flinging = true
	self.fling = 0
	self.fling_age = 0
	self.fling_floor = floor
end

function META:IsLaunchDelayed()
	local pose = self.Owner.character_pose
	-- one that dies in a grab stays in it until it is let go
	return pose and (pose:IsFrozen() or self:IsHeld())
end

function META:Knockdown(velocity, source)
	if self:IsLaunchDelayed() then
		self.delayed_knock = {velocity = velocity:Copy(), source = source}
		return
	end

	self:LaunchKnockdown(velocity, source)
end

function META:CanBeKnockedDown()
	return self.Owner.health:IsDead() or event.Call("CanKnockdown", self.Owner) ~= false
end

function META:LaunchKnockdown(velocity, source)
	self.delayed_knock = nil

	if not self:CanBeKnockedDown() then return end

	self.knocked_by = source
	local runner = self.Owner.move_runner

	-- it would go on where it stopped once the body is up again, and pull it back there
	if runner and runner:IsPlaying() then runner:Interrupt() end

	if self.BoxRagdoll then
		self:Throw(velocity)
		return
	end

	self.knock = velocity:Copy()
	self.thrown = true
	self:StartFling(0)
end

-- what hits somebody who is down or on the way there throws them again
function META:AddKnock(velocity)
	if self.knock then
		self.knock = self.knock + velocity
		return true
	end

	if not self.box_entity or self:IsHeld() then return false end

	self:Throw(velocity)
	return true
end

function META:AddSource(part, policy)
	self.sources[#self.sources + 1] = {
		part = part,
		value = policy.Amount,
		amount = policy.Amount,
		hold = policy.Hold,
		recover = policy.Recover,
		timer = 0,
	}
end

function META:OnTakeDamage(info)
	if
		not self.HitLimp or
		not network.HasAuthority()
		or
		not info.Part or
		not self.parts[1] or
		self.global_active or
		self.blend
	then
		return
	end

	local policy = self.profile.Hits[info.Part]
	local part = self.part_by_name[info.Part]

	if not policy or not part then return end

	for _, target in ipairs(part.parent and {part} or part.children) do
		self:AddSource(target, policy)
	end

	if info.Force and info.Position then
		self.impulses[part] = {force = info.Force * policy.Impulse, position = info.Position:Copy()}
	end
end

local function get_height_span(self, direction)
	local lowest, highest = math.huge, -math.huge

	for _, part in ipairs(self.parts) do
		local axis = part.target_rotation:VecMul(UP)
		local middle = part.target_position:Dot(direction)
		local reach = math.abs(axis:Dot(direction)) * part.half + part.definition.Radius
		lowest = math.min(lowest, middle - reach)
		highest = math.max(highest, middle + reach)
	end

	return highest - lowest
end

local function is_landing(entity)
	return not (
		entity.ragdoll_part or
		entity.character_movement or
		entity.rigid_body and
		entity.rigid_body.BoxRagdoll
	)
end

-- the head goes along with the push and the feet stay behind, so a body lands on its back, face or side by how it was facing,
-- and it turns as fast as it was thrown, rounded to the flips that have it come down lying
function META:GetTumble(velocity, position, rotation)
	local length = math.sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
	local forward = self.box_rotation:VecMul(Vec3(0, 0, 1))
	local x, z = forward.x, forward.z

	if length > 0.5 then x, z = velocity.x / length, velocity.z / length end

	local movement = self.Owner.character_movement
	local rise, drop = movement.Gravity * movement.RiseGravity, movement.Gravity * movement.FallGravity
	local up_speed, down_speed = math.max(velocity.y, 0), math.min(velocity.y, 0)
	local hit = physics.RayCast(position, Vec3(0, -1, 0), GROUND_PROBE * 2, self.Owner, is_landing)
	local fall = hit and math.max(hit.distance - self.box_half, 0) or GROUND_PROBE
	local airtime = math.clamp(
		up_speed / rise + (
				down_speed + math.sqrt(down_speed * down_speed + 2 * drop * fall + up_speed * up_speed * drop / rise)
			) / drop,
		MIN_AIRTIME,
		MAX_AIRTIME
	)
	local up = rotation:VecMul(UP)
	local tilt = math.atan2(up.x * x + up.z * z, up.y)
	local angle = self.tumble_angle - tilt
	local flips = math.round(
		(
				(
					SPIN_RATE + SPIN_PER_SPEED * velocity:GetLength()
				) * airtime - angle
			) / (
				math.pi * 2
			)
	)
	angle = angle + math.max(flips, 0) * math.pi * 2
	local rate = math.clamp(angle / airtime, TUMBLE_MIN_RATE, TUMBLE_MAX_RATE)
	local twist = math.randomf(-TUMBLE_TWIST, TUMBLE_TWIST)
	return Vec3(z * rate + up.x * twist, up.y * twist, -x * rate + up.z * twist)
end

function META:Throw(velocity)
	if self.landed then
		self:ThrowParts(velocity)
		return
	end

	if not self.box_entity then
		-- it goes on from how it is seen to lie in the air
		if self.Owner.character_pose then
			local transform = self.Owner.transform
			local position, rotation = transform:GetPosition():Copy(), transform:GetRotation():Copy()
			reel_pose.TurnBody(self.Owner.character_pose, position, rotation)
			transform:SetPosition(position)
			transform:SetRotation(rotation)
		end

		self:EnterBox()
	end

	local body = self.box_entity.rigid_body
	self.box_time = 0
	body:SetVelocity(velocity)
	body:SetAngularVelocity(self:GetTumble(velocity, body.Position, body.Rotation))
	body:Wake()
end

function META:EnterBox()
	local owner = self.Owner

	if not self.parts[1] then self:Build() end

	self.blend = nil
	self.box_time = 0

	if not self.global_active then self:EnterGlobal(owner.health:IsDead()) end

	for _, part in ipairs(self.parts) do
		part.body:SetCollisionEnabled(false)
	end

	local root = self.parts[1]
	local half = math.max(root.definition.Radius, MIN_BOX_RADIUS * get_scale(self))
	self:UpdateTargets(0)
	local center = root.target_position:Copy()
	local rotation = owner.transform:GetRotation():Copy()
	local entity = Entity.New{
		Name = "corpse_box",
		transform = {Position = center:Copy(), Rotation = rotation:Copy()},
		rigid_body = {
			Shape = SphereShape.New(half),
			MotionType = "dynamic",
			Mass = owner.character_movement.BodyMass,
			AutomaticMass = false,
			Friction = self:GetFriction(),
			FrictionCombineMode = "multiply",
			GravityScale = self:GetGravityScale(),
			LinearDamping = PART_LINEAR_DAMPING,
			AngularDamping = 0,
			CollisionMask = -1,
		},
	}
	local body = entity.rigid_body
	body:SetCollideWorldOnly(true)
	body:SetCCD(false)
	body:SetMaxLinearSpeed(PART_MAX_SPEED)
	body.BoxRagdoll = self
	self.box_entity = entity
	self.box_held = 0
	self.box_half = half
	self.box_rotation = rotation
	self.box_offset = rotation:GetConjugated():VecMul(owner.transform:GetPosition() - center)
	self.root_rotation = rotation:GetConjugated() * root.target_rotation
	local tall = get_height_span(self, rotation:VecMul(UP)) > get_height_span(self, rotation:VecMul(Vec3(0, 0, 1)))
	self.tumble_angle = tall and TUMBLE_ANGLE or FLAT_TUMBLE_ANGLE

	if self:GetRig() then self.bones = {} end
end

function META:FollowBox(position, rotation)
	local transform = self.Owner.transform
	Quat.SetVecMul(world_offset, rotation, self.box_offset)
	transform:SetPosition(position + world_offset)
	transform:SetRotation(rotation:Copy())
end

-- puts the character where its physics body ends up around the torso
function META:FollowTorso(position)
	local transform = self.Owner.transform
	Quat.SetVecMul(world_offset, transform:GetRotation(), self.Owner.rigid_body:GetCenterOffset())
	transform:SetPosition(position - world_offset)
end

-- The physics tick moves the character of a limp body at the end of a frame, after the rig was posed for where it was. So the
-- tick has a placement of its own, and what is drawn stays where it was posed. A thrown body is placed between two ticks
function META:PlaceDrawn()
	local frame = system.GetFrameNumber()

	if not self.tick_position or not self.Limp or self.placed_frame == frame then
		return
	end

	local transform = self.Owner.transform
	local box = self.box_entity

	if box then
		local position, rotation = box.transform:GetRenderPositionRotation()
		self:FollowBox(position or box.rigid_body.Position, rotation or box.rigid_body.Rotation)
	else
		transform:SetPosition(self.tick_position:Copy())
		transform:SetRotation(self.tick_rotation:Copy())

		if self.BoxRagdoll then self:FollowTorso(self:GetBodyPosition()) end
	end

	self.placed_frame = frame
	self.placed_position = transform:GetPosition():Copy()
	self.placed_rotation = transform:GetRotation():Copy()
end

function META:BeginTick()
	if self.tick_position and self.Limp then
		local transform = self.Owner.transform
		transform:SetPosition(self.tick_position)
		transform:SetRotation(self.tick_rotation)
	end

	self.tick_position, self.tick_rotation = nil, nil
end

function META:EndTick()
	if not self.Limp or self.corpse_static then return end

	local transform = self.Owner.transform
	self.tick_position = transform:GetPosition():Copy()
	self.tick_rotation = transform:GetRotation():Copy()
end

-- the last thing in a frame that moves it: a tick, or the result of one, may have come after it was placed
function META:OnKeepDrawn()
	if
		not self.tick_position or
		not self.Limp or
		self.placed_frame ~= system.GetFrameNumber()
	then
		return
	end

	local transform = self.Owner.transform
	transform:SetPosition(self.placed_position:Copy())
	transform:SetRotation(self.placed_rotation:Copy())
	self.Owner.rigid_body:SynchronizeFromTransform()
end

function META:IsHeld()
	local pose = self.Owner.character_pose
	return pose ~= nil and pose.state_args.held ~= nil
end

-- a body hangs limp in a grab already, so that it flies on in the pose it was thrown in
function META:IsKnockoutPosed()
	return self.BoxRagdoll and (self.Limp or self:IsHeld()) and not self:HasLimp()
end

function META:DriveKnockout(rig, animator, dt)
	local state = self.knockout_state

	if not state then
		state = knockout_pose.New()
		self.knockout_state = state
		self.driven_rig = nil
		self.free_set = {}
	end

	self:RememberFrame()
	knockout_pose.Drive(
		state,
		rig,
		animator,
		self.drawn_position,
		self.drawn_rotation,
		dt,
		get_scale(self),
		self:IsHeld(),
		self.Owner.health:IsDead()
	)
end

-- once the parts drive the rig they take over from the pose it is in, which has to stay on it until they have read it
function META:ClearKnockout(rig, animator)
	if self:HasLimp() then
		self:KeepFreeBones(rig)
		animator.clip_dirty = true
		animator.dirty = true
	else
		knockout_pose.Release(self.knockout_state, rig, animator)
	end

	self.knockout_state = nil
end

-- called before anything poses the rig, which is then still as it was last drawn: lying on the ground
function META:UpdateGetup(rig)
	local getup = self.getup

	if getup then
		if not self.Limp then getup_pose.Release(getup) end
	elseif
		self.BoxRagdoll and
		not self.Limp and
		not self:IsHeld()
		and
		not self:HasLimp()
		and
		(
			self.driven_rig or
			self.knockout_state
		)
	then
		if not self.skip_getup then
			self.getup = getup_pose.New(rig, self.drawn_position, self.drawn_rotation, get_scale(self))
		end

		self.skip_getup = nil
	end

	if self.Limp then self.getup = nil end
end

-- for a character that is put back on its feet somewhere else, call it right after it is captured or let go of
function META:SkipGetup()
	self.getup = nil
	self.skip_getup = (self.driven_rig or self.knockout_state) and true or nil
end

function META:ApplyGetup(dt)
	self:RememberFrame()

	if not getup_pose.Apply(self.getup, self.drawn_position, self.drawn_rotation, dt) then
		self.getup = nil
	end
end

-- a held box is what the physgun carries, the networked part it grabbed follows the box so clients can still point the beam at something
function META:GrabBox(grabbed_body)
	if not self.box_entity then self:EnterBox() end

	local body = self.box_entity.rigid_body
	self.box_held = self.box_held + 1

	if not self.box_proxy then
		local proxy = self.parts[1]

		for _, part in ipairs(self.parts) do
			if part.body == grabbed_body then proxy = part end
		end

		self.box_proxy = proxy
		local character_id = SERVER and self.Owner.network and self.Owner.network.NetworkId or -1

		if character_id ~= -1 then
			proxy.entity.ragdoll_part:SetCharacterId(character_id)

			if not proxy.entity.network then proxy.entity:AddComponent("network") end
		end
	end

	return body
end

function META:UngrabBox()
	self.box_held = math.max(self.box_held - 1, 0)
	self.box_time = 0
end

local function read_drawn_bones(self)
	local rig = self:GetRig()

	if not rig then return end

	if self.profile.Model then
		self:ReadPoseBones(rig)

		for _, definition in ipairs(self.profile.Parts) do
			self.bones[definition.Bone] = self.pose_bones[definition.Bone]
		end
	else
		read_biped_bones(self, rig)
	end
end

local function touches(self, hit, velocity, min_speed)
	local normal, point = hit.normal, hit.position

	if velocity:Dot(normal) > -min_speed then return false end

	for _, part in ipairs(self.parts) do
		local position, rotation = self:GetPartTarget(part.definition)
		Quat.SetVecMul(part_axis, rotation, UP)
		local height = (
				position.x - point.x
			) * normal.x + (
				position.y - point.y
			) * normal.y + (
				position.z - point.z
			) * normal.z

		if
			height - math.abs(part_axis:Dot(normal)) * part.half < part.definition.Radius + LANDING_PROBE
		then
			return true
		end
	end

	return false
end

function META:HasBoxLanded(body, dt)
	if self.box_time >= MAX_FLIGHT_TIME then return true end

	local position, velocity = body.Position, body.Velocity
	read_drawn_bones(self)
	local reach = self.box_offset:GetLength() * 1.5 + self.box_half
	local hit = physics.RayCast(position, Vec3(0, -1, 0), reach, self.Owner, is_landing, LANDING_OPTIONS)

	if hit and touches(self, hit, velocity, 0) then return true end

	local speed = velocity:GetLength()

	if speed < 1 then return false end

	hit = physics.RayCast(
		position,
		velocity / speed,
		reach + speed * dt,
		self.Owner,
		is_landing,
		LANDING_OPTIONS
	)
	return hit and touches(self, hit, velocity, 1)
end

function META:ThrowParts(velocity)
	local root = self.parts[1].body
	local rotation = root.Rotation * self.root_rotation:GetConjugated()
	local spin = self:GetTumble(velocity, root.Position, rotation)
	self.landed_time = 0
	self.landed_quiet = 0

	if self.corpse_static then self:ThawCorpse() end

	for _, part in ipairs(self.parts) do
		if not part.frozen then
			part.body:SetVelocity(velocity + spin:GetCross(part.body.Position - root.Position))
			part.body:SetAngularVelocity(spin)
			part.body:Wake()
		end
	end
end

-- a body flies as one box with the procedural pose and, once any of it touches something, turns into the part ragdoll in that
-- exact pose, so that it crumples, slides and comes to rest on whatever is there
function META:LandBox()
	local body = self.box_entity.rigid_body
	local velocity, spin, center = body.Velocity:Copy(), body.AngularVelocity:Copy(), body.Position:Copy()
	local start, turn = body.StepStartPosition:Copy(), body.StepStartRotation * body.Rotation:GetConjugated()
	spin = spin * math.min(LANDED_MAX_SPIN / math.max(spin:GetLength(), 1e-3), 1)
	read_drawn_bones(self)
	self.landed = true
	self.landed_time = 0
	self.landed_quiet = 0
	self:RemoveBox()
	self:UpdateTargets(0)

	for _, part in ipairs(self.parts) do
		part.pose_velocity:CopyFrom(velocity + spin:GetCross(part.target_position - center))
	end

	self:UpdateLimp(0)

	for _, part in ipairs(self.parts) do
		local part_body = part.body
		part_body:SetAngularVelocity(spin)
		-- the parts go on from the step the box took, or they would be drawn standing still until their first one
		part_body:SetStepStart(start + turn:VecMul(part_body.Position - center), turn * part_body.Rotation)
	end

	self.fall_speed = math.max(-velocity.y, 0)
	self.fall_velocity = velocity
	self.fall_spin = spin
	self:SetLoose(true)
end

function META:SetLoose(loose)
	self.loose = loose
	self.loose_time = 0
	local friction = self:GetFriction() * (loose and LOOSE_FRICTION or 1)

	for _, part in ipairs(self.parts) do
		part.body:SetAngularDamping(loose and LOOSE_ANGULAR_DAMPING or LANDED_ANGULAR_DAMPING)
		part.body:SetLinearDamping(loose and LOOSE_LINEAR_DAMPING or LANDED_LINEAR_DAMPING)
		part.body:SetFriction(friction)
	end
end

-- the joints and the friction of a hard impact take nearly all of the motion, so the body gets some of it back
function META:Bounce()
	local root = self.parts[1].body
	local position = root.Position:Copy()
	local travel = Vec3(self.fall_velocity.x, 0, self.fall_velocity.z)
	local speed = travel:GetLength()
	local lift = Vec3(
		0,
		math.max(math.min(self.fall_speed * BOUNCE, BOUNCE_MAX_SPEED) - root.Velocity.y, 0),
		0
	)
	local spin = self.fall_spin * BOUNCE_SPIN

	if speed > 0.5 then
		local axis = UP:GetCross(travel) / speed
		local rolling = spin:Dot(axis)
		spin = spin + axis * math.max(speed * BOUNCE_ROLL - rolling, 0)
		local lost = speed * BOUNCE_TRAVEL - root.Velocity:Dot(travel) / speed
		lift = lift + travel * (math.max(lost, 0) / speed)
	end

	local rate = spin:GetLength()

	if rate > BOUNCE_MAX_SPIN then spin = spin * (BOUNCE_MAX_SPIN / rate) end

	spin = spin - root.AngularVelocity

	for _, part in ipairs(self.parts) do
		local body = part.body
		body:SetVelocity(body.Velocity + lift + spin:GetCross(body.Position - position))
		body:SetAngularVelocity(body.AngularVelocity + spin)
	end
end

-- friction only holds back the part that touches, and the rest of a limp body folds over it instead of rolling
function META:Roll(dt)
	local mass, center, velocity, touches = 0, Vec3(), Vec3(), false

	for _, part in ipairs(self.parts) do
		local body = part.body
		mass = mass + body.Mass
		center = center + body.Position * body.Mass
		velocity = velocity + body.Velocity * body.Mass
		touches = touches or body.Grounded
	end

	center, velocity = center / mass, velocity / mass
	velocity.y = 0
	local speed = velocity:GetLength()

	if speed < 0.5 then return end

	local axis = UP:GetCross(velocity) / speed
	local momentum, inertia, turning, turn_inertia = 0, 0, 0, 0

	for _, part in ipairs(self.parts) do
		local body = part.body
		local arm = body.Position - center
		local moment = arm:GetCross(body.Velocity - velocity) * body.Mass
		momentum = momentum + moment:Dot(axis)
		turning = turning + moment.y
		inertia = inertia + (arm:Dot(arm) - arm:Dot(axis) ^ 2) * body.Mass
		turn_inertia = turn_inertia + (arm.x ^ 2 + arm.z ^ 2) * body.Mass
	end

	local radius = ROLL_RADIUS * get_scale(self)
	local wanted = math.min(speed / radius, ROLL_MAX_SPIN)
	local root, head = self.parts[1].body.Position, self.part_by_name.head
	local along, side = 0, 0

	if head then
		local long = (head.body.Position - root):GetNormalized()
		along, side = long:Dot(velocity) / speed, long:Dot(axis)
	end

	local gain = math.clamp(
		wanted - momentum / math.max(inertia, 1e-3),
		0,
		(
				touches and
				ROLL_GRIP or
				ROLL_AIR_GRIP
			) * dt * math.lerp(math.abs(along), 1, ROLL_ALONG)
	)
	local turn = along * (side < 0 and -1 or 1) * ROLL_TURN_SPEED
	turn = math.clamp(turn - turning / math.max(turn_inertia, 1e-3), -ROLL_TURN * dt, ROLL_TURN * dt) * math.min(math.abs(along) * 2, 1)
	local spin = axis * gain + UP * turn
	local brake = velocity * (touches and -math.min(gain * radius * ROLL_BRAKE / speed, 1) or 0)

	for _, part in ipairs(self.parts) do
		local body = part.body
		body:SetVelocity(body.Velocity + brake + spin:GetCross(body.Position - center))
		body:SetAngularVelocity(body.AngularVelocity + spin)
	end
end

function META:UpdateLanding(dt)
	self:NarrowJoints(dt)

	if self.grabs > 0 or self.frozen_count > 0 then
		self.fall_speed = 0
		return
	end

	local root = self.parts[1].body
	local velocity = root.Velocity

	if -velocity.y >= self.fall_speed then
		self.fall_speed = -velocity.y
		self.fall_velocity = velocity:Copy()
		self.fall_spin = root.AngularVelocity:Copy()
	elseif -velocity.y < self.fall_speed * BOUNCE_STOPPED then
		if self.fall_speed > BOUNCE_MIN_FALL then
			self:Bounce()
			self:SetLoose(true)
		end

		self.fall_speed = 0
	end

	if self.loose then
		self:Roll(dt)
		self.loose_time = self.loose_time + dt

		if
			self.loose_time > LOOSE_TIME or
			velocity:GetLength() < LOOSE_SPEED and
			self.loose_time > 0.2
		then
			self:SetLoose(false)
		end
	end
end

function META:UpdateLanded(dt)
	self:UpdateLimp(dt)
	local root = self.parts[1].body
	local position = root.Position
	self.Owner.transform:SetPosition(Vec3(position.x, position.y - self.box_half, position.z))
	self.Owner.transform:SetRotation(QuatFromAxis(self:GetStandYaw(), UP))

	if self.grabs > 0 or self.frozen_count > 0 then
		self.landed_time = 0
		self.landed_quiet = 0
		return
	end

	self.landed_time = self.landed_time + dt
	self.landed_quiet = root.Velocity:GetLength() < LANDED_REST_SPEED and self.landed_quiet + dt or 0

	if
		self.landed_time >= LANDED_MAX_TIME or
		(
			self.landed_time >= LANDED_MIN_TIME and
			self.landed_quiet >= LANDED_REST_TIME
		)
	then
		self:StandUp()
	end
end

-- upright, turned so that the body gets there from how it lies by the shortest way
function META:GetStandYaw()
	local turn = self.parts[1].body.Rotation * (
			self.box_rotation * self.root_rotation
		):GetConjugated()
	local forward = self.box_rotation:VecMul(Vec3(0, 0, -1))
	return 2 * math.atan2(turn.y, turn.w) + math.atan2(-forward.x, -forward.z)
end

function META:StandUp()
	local owner = self.Owner
	local root = self.parts[1].body.Position:Copy()
	local yaw = self:GetStandYaw()
	local hit = physics.RayCast(Vec3(root.x, root.y + 0.3, root.z), Vec3(0, -1, 0), GROUND_PROBE, owner)
	local position = Vec3(root.x, hit and hit.position.y + STAND_HEIGHT or root.y, root.z)
	owner.transform:SetRotation(QuatFromAxis(yaw, UP))

	if owner.ai_controller then owner.ai_controller.yaw = yaw end

	self:Capture()
	local movement = owner.character_movement
	self.resetting = true
	movement:Reset(self.limp_mode)
	self.resetting = false
	movement:TeleportTo(position)
	self:UpdateTargets(0)

	for _, part in ipairs(self.parts) do
		self:DrivePart(part, true)
	end

	if owner.character_pose then
		owner.character_pose:PlayAction("getup", getup_pose.Duration)
	end
end

function META:UpdateBox(dt)
	local body = self.box_entity.rigid_body
	local owner = self.Owner

	if self.box_proxy then
		self:DrivePart(self.box_proxy, true, body.Position, body.Rotation)
	end

	self:FollowBox(body.Position, body.Rotation)

	if self.box_held > 0 or body:IsStatic() then
		self.box_time = 0
		return
	end

	self:UpdateGravity(body)
	self.box_time = self.box_time + dt

	if self:HasBoxLanded(body, dt) then self:LandBox() end
end

function META:RemoveBox()
	local proxy = self.box_proxy

	if proxy then
		if proxy.entity.network then proxy.entity:RemoveComponent("network") end

		self.box_proxy = nil
	end

	self.box_entity:Remove()
	self.box_entity = nil
	self.walking = nil
end

function META:OnUpdate()
	self:PlaceDrawn()
	local animator = self.Owner.animator

	if not animator then return end

	if self.Limp and animator.Playing then
		animator:SetPlaying(false)
		self.animation_frozen = true
	elseif not self.Limp and self.animation_frozen then
		animator:SetPlaying(true)
		self.animation_frozen = nil
	end
end

function META:OnDeath(info)
	if not network.HasAuthority() or not self:GetProfile() then return end

	if self:IsLaunchDelayed() then
		self.delayed_death = info
		return
	end

	self:LaunchDeath(info)
end

function META:FlushDelayedLaunch()
	local knock = self.delayed_knock
	local death = self.delayed_death
	self.delayed_knock = nil
	self.delayed_death = nil

	if knock then self:LaunchKnockdown(knock.velocity, knock.source) end

	if death and self.Owner.health:IsDead() then self:LaunchDeath(death) end
end

function META:LaunchDeath(info)
	if not self.parts[1] then self:Build() end

	if self.BoxRagdoll and not self.landed then
		self.dead_time = 0
		self.corpse_age = 0
		local box = self.box_entity
		local velocity = (box and box.rigid_body or self.Owner.rigid_body):GetVelocity():Copy()

		if info.Force then velocity = velocity + info.Force end

		self:Throw(velocity)
		return
	end

	self.keep_pose = self.blend ~= nil
	self.blend = nil
	self:UpdateLimp(0)
	self.keep_pose = false

	if self.CorpseWorldOnly then
		for _, part in ipairs(self.parts) do
			part.body:SetCollideWorldOnly(true)
		end
	end

	if self.CheapCorpse then
		for _, part in ipairs(self.parts) do
			part.body:SetCCD(false)
			self:SetCheapSleep(part)

			if part.joint then self:SetCheapJoint(part) end
		end
	end

	if info.Force and info.Force:GetLength() > 1e-3 then
		self:StartFling(1)
		self.fling_direction:CopyFrom(info.Force:GetNormalized() * -1)
	end

	local part = self.part_by_name[info.Part]

	if not info.Force or not info.Position or not part or not part.dynamic then
		return
	end

	part.body:ApplyImpulse(info.Force * part.body:GetMass(), info.Position)
	part.body:Wake()
end

function META:OnCharacterReset()
	if network.HasAuthority() and not self.resetting then self:Capture() end
end

function META:FollowHead()
	local owner = self.Owner

	-- nobody looks out of its eyes
	if self.BoxRagdoll then
		self:FollowTorso(self.parts[1].body.Position)
		return
	end

	if self.profile.Model then
		local root = self.parts[1].body.Position
		local offset = self.follow_offset
		owner.transform:SetPosition(Vec3(root.x - offset.x, root.y - offset.y, root.z - offset.z))
		return
	end

	local head = self.part_by_name.head.body
	local rotation = head.Rotation
	local view = owner.character_movement:GetEyeOffset()
	Quat.SetVecMul(world_offset, rotation, view)
	owner.transform:SetPosition(
		Vec3(
			head.Position.x - world_offset.x,
			head.Position.y - world_offset.y,
			head.Position.z - world_offset.z
		)
	)
	owner.transform:SetRotation(rotation:Copy())
end

function META:BeginBlend()
	local owner = self.Owner
	local position = owner.transform:GetPosition():Copy()
	local root = self.parts[1].body.Position
	local hit = physics.RayCast(Vec3(root.x, root.y + 0.3, root.z), Vec3(0, -1, 0), GROUND_PROBE, owner)

	if hit then position.y = hit.position.y + STAND_HEIGHT end

	self.previous_velocities = {}
	self.sources = {}
	self.impulses = {}
	self.global_active = false
	self.dead_time = 0
	self.corpse_age = 0
	self.flinging = false
	self.thrown = false
	self.fling = 0
	self:SetLimp(false)
	self.blend = 0
	self.blend_from = {}

	for i, part in ipairs(self.parts) do
		local body = part.body
		self.blend_from[i] = {position = body.Position:Copy(), rotation = body.Rotation:Copy()}
		self:RemoveJoint(part)

		if part.dynamic then
			part.dynamic = false
			self.dynamic_count = self.dynamic_count - 1
		end

		body:SetMotionType("kinematic")
		body:SetCollisionMask(0)
		body:SetVelocity(Vec3())
		body:SetAngularVelocity(Vec3())
		part.limp = 0
	end

	local movement = owner.character_movement
	self.resetting = true
	movement:Reset(self.limp_mode)
	self.resetting = false
	movement:TeleportTo(position)
	self:UpdateTargets(0)
end

function META:BlendParts(dt)
	self.blend = self.blend + dt / BLEND_TIME
	local t = math.min(self.blend, 1)
	t = t * t * (3 - 2 * t)

	for i, part in ipairs(self.parts) do
		local from = self.blend_from[i]
		local position, rotation = part.target_position, part.target_rotation
		blend_position:Set(
			from.position.x + (position.x - from.position.x) * t,
			from.position.y + (position.y - from.position.y) * t,
			from.position.z + (position.z - from.position.z) * t
		)
		local target = rotation

		if
			from.rotation.x * rotation.x + from.rotation.y * rotation.y + from.rotation.z * rotation.z + from.rotation.w * rotation.w < 0
		then
			target = Quat(-rotation.x, -rotation.y, -rotation.z, -rotation.w)
		end

		self:DrivePart(part, false, blend_position, from.rotation:GetLerped(t, target):Normalize())
	end

	if self.blend < 1 then return end

	self.blend = nil
	self.blend_from = nil

	for _, part in ipairs(self.parts) do
		part.entity.ragdoll_part:SetLimp(false)
		part.network_until = self.time + NETWORK_LINGER
	end
end

function META:CheckImpact()
	local previous = self.previous_velocities
	local worst = 0

	for _, part in ipairs(self.parts) do
		local body = part.body
		local velocity = body.Velocity
		local last = previous[part]

		if last then
			if part.touched and not self.held[body] then
				local lost_x = math.max((last.x - velocity.x) * math.sign(last.x), 0)
				local lost_y = math.max((last.y - velocity.y) * math.sign(last.y), 0)
				local lost_z = math.max((last.z - velocity.z) * math.sign(last.z), 0)
				worst = math.max(worst, math.sqrt(lost_x * lost_x + lost_y * lost_y + lost_z * lost_z))
			end

			last:Set(velocity.x, velocity.y, velocity.z)
		else
			previous[part] = velocity:Copy()
		end

		part.touched = false
	end

	if worst > 0 then self.Owner.character_movement:Impact(worst) end
end

-- through angular velocity only, relative to its parent as it is now
function META:DrivePose(part, dt)
	local body = part.body
	local strength = math.max(1 - part.limp, 0)

	if strength <= 0 or self.held[body] then return end

	local target = part.target_rotation
	local parent = part.parent

	if parent then
		target = parent.body.Rotation * parent.target_rotation:GetConjugated() * target
	end

	if part.fling_side and self.fling > 0 then
		local back = self.fling_direction
		local spread = part.fling_side * part.fling_splay
		Quat.SetVecMul(fling_axis, body.Rotation, UP)
		aim_pose.SetBetween(
			fling_rotation,
			fling_axis.x,
			fling_axis.y,
			fling_axis.z,
			back.x + self.fling_side_x * spread,
			back.y,
			back.z + self.fling_side_z * spread
		)
		Quat.SetMul(fling_rotation, fling_rotation, body.Rotation)
		target = target:Interpolate(fling_rotation, self.fling)
	end

	local rate = 1 - math.exp(-POSE_RATE * strength * strength * dt)
	local delta = (target * body.Rotation:GetConjugated()):GetNormalized()

	if delta.w < 0 then delta = delta * -1 end

	local w = math.min(delta.w, 1)
	local axis_scale = math.sqrt(math.max(0, 1 - w * w))

	if axis_scale <= 0.0001 then return end

	local spin = body.AngularVelocity
	local angle = 2 * math.acos(w) * POSE_GAIN / axis_scale
	body:SetAngularVelocity(
		Vec3(
			spin.x + (delta.x * angle - spin.x) * rate,
			spin.y + (delta.y * angle - spin.y) * rate,
			spin.z + (delta.z * angle - spin.z) * rate
		)
	)
	body:Wake()
end

function META:GetTrackingError(part)
	local parent = part.parent
	local position, rotation = part.target_position, part.target_rotation

	if parent then
		local conjugate = parent.target_rotation:GetConjugated()
		position = parent.body.Position + parent.body.Rotation:VecMul(conjugate:VecMul(position - parent.target_position))
		rotation = parent.body.Rotation * conjugate * rotation
	end

	local body = part.body
	local dot = math.abs(
		body.Rotation.x * rotation.x + body.Rotation.y * rotation.y + body.Rotation.z * rotation.z + body.Rotation.w * rotation.w
	)
	return body.Position:Distance(position), 2 * math.acos(math.min(dot, 1))
end

-- each part ends up with a limpness from 0 to 1 and is dynamic while it has any
function META:UpdateLimp(dt)
	self.time = self.time + dt
	local owner = self.Owner
	local dead = owner.health:IsDead()
	local global = (dead or self.landed) and 1 or 0

	if self.knock then
		self.hold = {value = SETTLE_LIMP, held = false, timer = 0, target = SETTLE_LIMP}
	end

	local hold = self.hold

	if hold then
		local step = HOLD_RATE * dt
		hold.value = hold.value + math.clamp(hold.target - hold.value, -step, step)

		if not hold.held then
			hold.timer = hold.timer + dt

			if
				hold.timer >= SETTLE_MAX_TIME or
				(
					hold.timer >= SETTLE_MIN_TIME and
					self:IsSettled()
				)
			then
				self.hold = nil
				hold = nil
			end
		end

		if hold then global = math.max(global, hold.value) end
	end

	if self.frozen_count > 0 then global = math.max(global, SETTLE_LIMP) end

	if global >= ROOT_LIMP and not self.global_active then
		self:EnterGlobal(dead)
	elseif global < ROOT_LIMP and self.global_active then
		self:BeginBlend()
		return
	end

	local sources = self.sources
	local parts = self.parts

	for _, part in ipairs(parts) do
		part.limp = 0
	end

	for i = #sources, 1, -1 do
		local source = sources[i]
		source.timer = source.timer + dt

		if source.timer > source.hold then
			source.value = source.amount * (1 - (source.timer - source.hold) / source.recover)
		end

		if source.value <= 0 then
			table.remove(sources, i)
		elseif source.value > source.part.limp then
			source.part.limp = source.value
		end
	end

	parts[1].limp = math.max(parts[1].limp, global)

	for _, part in ipairs(parts) do
		local parent = part.parent

		if parent and parent.limp > part.limp then part.limp = parent.limp end
	end

	if self.fling > 0 and self.global_active then
		for _, part in ipairs(parts) do
			if part.fling_side then
				part.limp = math.min(part.limp, 1 - FLING_STRENGTH * self.fling)
			end
		end
	end

	local now = self.time

	for i, part in ipairs(parts) do
		local want = part.limp > ENTER_LIMP

		if i == 1 then want = global >= ROOT_LIMP end

		if want and not part.dynamic then
			self:MakeDynamic(part, self.keep_pose, self.global_active)
		elseif not want and part.dynamic then
			part.exit_time = part.exit_time or now
			local distance, angle = self:GetTrackingError(part)

			if
				(
					distance < EXIT_DISTANCE and
					angle < EXIT_ANGLE
				)
				or
				now - part.exit_time > EXIT_FORCE_TIME
			then
				self:MakeKinematic(part)
			end
		elseif want then
			part.exit_time = nil
		end

		if
			part.network_until and
			not part.dynamic and
			now >= part.network_until and
			not self.blend
		then
			if part.entity.network then part.entity:RemoveComponent("network") end

			part.network_until = nil
		end
	end

	for part, impulse in pairs(self.impulses) do
		if part.dynamic then
			part.body:ApplyImpulse(impulse.force, impulse.position)
			self.impulses[part] = nil
		end
	end

	if self.knock then
		for _, part in ipairs(parts) do
			if part.dynamic then
				part.body:SetVelocity(self.knock)
				part.body:Wake()
			end
		end

		self.knock = nil
	end
end

function META:OnPhysicsUpdate(dt)
	if not network.HasAuthority() then return end

	self:BeginTick()
	self:UpdateTick(dt)
	self:EndTick()
end

function META:UpdateTick(dt)
	local owner = self.Owner
	local movement = owner.character_movement

	if not movement or not owner.rigid_body or not self:GetProfile() then return end

	if not self.parts[1] then self:Build() end

	if self.delayed_knock or self.delayed_death then
		if self:IsLaunchDelayed() then return end

		self:FlushDelayedLaunch()
	end

	if self.box_entity then
		self:UpdateBox(dt)
		return
	end

	if self.blend then
		self:UpdateTargets(dt)
		self:BlendParts(dt)
		return
	end

	local walking = movement.mode == "walk"

	if walking ~= self.walking then
		self.walking = walking
		self:SetPartsCollidable(walking)
	end

	self:UpdateTargets(dt)

	if not walking and not self.global_active then
		for _, part in ipairs(self.parts) do
			self:DrivePart(part, true)
		end

		return
	end

	if self.corpse_static and not owner.health:IsDead() then self:ThawCorpse() end

	if self.global_active then
		if not self.corpse_static then
			self:UpdateGravity(self.parts[1].body)

			if self.landed then self:UpdateLanding(dt) end
		end

		if owner.health:IsDead() then
			self:UpdateLimp(dt)

			if self.global_active then
				self:FollowHead()
				self:UpdateRest(dt)

				if self.fling > 0 and not self.corpse_static then
					for _, part in ipairs(self.parts) do
						if part.fling_side then self:DrivePose(part, dt) end
					end
				end

				if self.CorpseTime > 0 then
					self.dead_time = self.dead_time + dt

					if self.dead_time >= self.CorpseTime then owner:Remove() end
				end
			end

			return
		end

		if self.landed then
			self:UpdateLanded(dt)
			return
		end

		local root = self.parts[1]
		local target = root.target_position
		local position = owner.transform:GetPosition()
		local dx, dy, dz = root.body.Position.x - target.x,
		root.body.Position.y - target.y,
		root.body.Position.z - target.z
		owner.transform:SetPosition(Vec3(position.x + dx, position.y + dy, position.z + dz))

		for _, part in ipairs(self.parts) do
			part.target_position:Set(part.target_position.x + dx, part.target_position.y + dy, part.target_position.z + dz)

			if part.anchor_target then
				part.anchor_target:Set(part.anchor_target.x + dx, part.anchor_target.y + dy, part.anchor_target.z + dz)
			end
		end

		self:CheckImpact()
	end

	self:UpdateLimp(dt)

	if self.blend then return end

	for _, part in ipairs(self.parts) do
		if not part.frozen then
			if part.dynamic then self:DrivePose(part, dt) else self:DrivePart(part) end
		end
	end
end

function META:GetPresentParts()
	if network.HasAuthority() then return self.parts end

	local frame = system.GetFrameNumber()

	if self.present_frame == frame then return self.present end

	self.present_frame = frame
	self.present = {}
	local owner = self.Owner

	if not owner.network then return self.present end

	local by_group = {}

	for _, component in ipairs(RagdollPart.Instances or {}) do
		if component.CharacterId == owner.network.NetworkId then
			by_group[component.Group] = component
		end
	end

	local profile = self:GetProfile()

	if not profile then return self.present end

	for _, definition in ipairs(profile.Parts) do
		local component = by_group[definition.Name]

		if component then
			self.present[#self.present + 1] = {
				definition = definition,
				entity = component.Owner,
				limp = component:IsLimp(),
			}
		end
	end

	return self.present
end

-- where the middle of the body is drawn while it is limp or thrown, nil while it is not. The transform of a limp character
-- hangs from its head, so a height above it says nothing about where the body lies
function META:GetBodyPosition()
	local entity = self.box_entity

	if not entity then
		local root = (self.global_active or not network.HasAuthority()) and self:GetPresentParts()[1]

		if not root then return end

		entity = root.entity
	end

	return entity.transform:GetRenderPositionRotation() or entity.transform:GetPosition()
end

function META:IsDriven(part)
	if network.HasAuthority() then return part.dynamic or self.blend ~= nil end

	return part.limp
end

function META:HasLimp()
	if network.HasAuthority() then
		return self.dynamic_count > 0 or self.blend ~= nil
	end

	for _, part in ipairs(self:GetPresentParts()) do
		if part.limp then return true end
	end

	return false
end

function META:IsPartLimp(name)
	for _, part in ipairs(self:GetPresentParts()) do
		if part.definition.Name == name then return self:IsDriven(part) end
	end

	return false
end

function META:ClearRig()
	local rig = self.driven_rig

	if rig and self.profile.Model then
		for _, part in ipairs(self.profile.Parts) do
			rig:ClearBone(part.Bone)
		end

		for _, name in ipairs(self.free_set) do
			rig:ClearBone(name)
		end

		self.free_set = {}
	elseif rig then
		for _, name in ipairs(aim_pose.Bones) do
			biped.ClearBone(rig, name)
		end

		for _, part in ipairs(self.profile.Parts) do
			biped.ClearBone(rig, part.Bone)
		end

		for _, name in ipairs(self.free_set) do
			rig:ClearBone(name)
		end

		self.free_set = {}
	end

	self.driven_rig = nil
end

do
	local entity_position = Vec3()

	local function get_entity_frame(self)
		local owner_transform = self.Owner.transform
		local position, rotation = owner_transform:GetRenderPositionRotation()
		entity_position = position or owner_transform:GetPosition()
		return rotation or owner_transform:GetRotation()
	end

	local function get_part_bone(self, part, entity_rotation, out)
		local transform = part.entity.transform
		local position, rotation = transform:GetRenderPositionRotation()
		position = position or transform:GetPosition()
		rotation = rotation or transform:GetRotation()
		local frame = self.frames[part.definition.Name]
		local inverse = entity_rotation:GetConjugated()
		local bone_rotation = inverse * rotation * frame.rotation:GetConjugated()
		local local_position = inverse:VecMul(position - entity_position) - bone_rotation:VecMul(frame.center)
		out:Identity()
		out:SetRotation(bone_rotation)
		out:SetTranslation(local_position.x, local_position.y, local_position.z)
		return out
	end

	-- joints give way on a hard landing, so limbs only take their rotation from the bodies and each starts where the one above ends
	local function begin_links(self, get_bone)
		local frame = system.GetFrameNumber()

		if not self.links or frame - self.link_frame > 1 then
			local profile = self.profile
			local bone_of = {}
			self.links = {}

			for _, definition in ipairs(profile.Parts) do
				bone_of[definition.Name] = definition.Bone
			end

			for _, joint in ipairs(profile.Joints) do
				local parent_bone = bone_of[joint.Parent]
				local anchor, parent, child = get_bone(joint.Anchor), get_bone(parent_bone), get_bone(bone_of[joint.Child])

				if anchor and parent and child then
					self.links[joint.Child] = {
						parent = joint.Parent,
						parent_bone = parent_bone,
						from = parent:GetRotation():GetConjugated():VecMul(Vec3(anchor.m30 - parent.m30, anchor.m31 - parent.m31, anchor.m32 - parent.m32)),
						to = child:GetRotation():GetConjugated():VecMul(Vec3(anchor.m30 - child.m30, anchor.m31 - child.m31, anchor.m32 - child.m32)),
					}
				end
			end
		end

		self.link_frame = frame
		self.linked = {}
	end

	local function link_bone(self, part, get_bone, matrix)
		local name = part.definition.Name
		local link = self.links[name]
		local position, rotation = Vec3(matrix.m30, matrix.m31, matrix.m32), matrix:GetRotation()

		if link then
			local parent = self.linked[link.parent]

			if not parent then
				local bone = get_bone(link.parent_bone)
				parent = {position = Vec3(bone.m30, bone.m31, bone.m32), rotation = bone:GetRotation()}
			end

			local linked = parent.position + parent.rotation:VecMul(link.from) - rotation:VecMul(link.to)
			position = linked + (position - linked) * (self.blend and math.min(self.blend, 1) or 0)
			matrix:SetTranslation(position.x, position.y, position.z)
		end

		self.linked[name] = {position = position, rotation = rotation}
		return matrix
	end

	-- a client gets part transforms from a server that placed the parts from its own pose, so each part's frame is fitted once, when the part first goes limp, to leave the bone where the animation had it
	local function calibrate_frame(self, part, entity_rotation, bone)
		local frame = self.frames[part.definition.Name]

		if frame.calibrated or network.HasAuthority() then return end

		local _, part_rotation = part.entity.transform:GetRenderPositionRotation()
		part_rotation = part_rotation or part.entity.transform:GetRotation()
		frame.rotation = bone:GetRotation():GetConjugated() * (
				entity_rotation:GetConjugated() * part_rotation
			)
		frame.calibrated = true
	end

	function META:ReadBones(out)
		if not self.frames then
			self:ComputePose()
			self:BuildFrames()
		end

		local entity_rotation = get_entity_frame(self)
		local limp = {}

		local function get_bone(name)
			return out[name]
		end

		begin_links(self, get_bone)

		for _, part in ipairs(self:GetPresentParts()) do
			if self:IsDriven(part) then
				limp[part.definition.Name] = true
				calibrate_frame(self, part, entity_rotation, out[part.definition.Bone])
				link_bone(
					self,
					part,
					get_bone,
					get_part_bone(self, part, entity_rotation, out[part.definition.Bone])
				)
			else
				self.frames[part.definition.Name].calibrated = nil
			end
		end

		for _, attached in ipairs(self.attached) do
			if limp[self.owner_of[attached.name]] then
				attached.matrix:GetMultiplied(out[attached.parent], out[attached.name])
			end
		end
	end

	-- bones that map onto no part keep the pose they had when their parent went limp and follow it rigidly
	local function begin_free(self, rig)
		local skeleton = rig.skeleton
		local names, parents = skeleton.BoneNames, skeleton.parents
		local count = skeleton.BoneCount
		local worlds, affected = self.free_worlds, self.free_affected

		if not worlds then
			worlds, affected = {}, {}
			self.free_worlds, self.free_affected = worlds, affected
			self.free_part_bones = {}

			for _, definition in ipairs(self.profile.Parts) do
				local name = self.profile.Model and definition.Bone or biped.GetBoneName(rig, definition.Bone)
				local index = name and rig.bone_indices[name:lower()]

				if index then self.free_part_bones[index] = true end
			end

			for i = 0, count - 1 do
				worlds[i] = Matrix44():Identity()
			end
		end

		local frame = system.GetFrameNumber()

		if not self.free_locals or frame - self.free_frame > 1 then
			local locals = {}

			for i = 0, count - 1 do
				worlds[i] = scale_bone(rig:GetBone(names[i + 1]), get_scale(self))
			end

			for i = 0, count - 1 do
				if not self.free_part_bones[i] then
					local parent = parents[i]
					locals[i] = parent >= 0 and
						worlds[i]:GetMultiplied(worlds[parent]:GetInverse()) or
						worlds[i]
				end
			end

			self.free_locals = locals
		end

		self.free_frame = frame

		for i = 0, count - 1 do
			affected[i] = false
		end

		return worlds, affected
	end

	local function end_free(self, rig)
		local skeleton = rig.skeleton
		local names, parents = skeleton.BoneNames, skeleton.parents
		local worlds, affected = self.free_worlds, self.free_affected

		for i = 0, skeleton.BoneCount - 1 do
			local parent = parents[i]

			if not self.free_part_bones[i] and parent >= 0 and affected[parent] then
				self.free_locals[i]:GetMultiplied(worlds[parent], worlds[i])
				set_rig_bone(rig, names[i + 1], worlds[i], get_scale(self))
				self.free_set[#self.free_set + 1] = names[i + 1]
				affected[i] = true
			end
		end
	end

	-- what maps onto no part goes on in the pose it is drawn in now
	function META:KeepFreeBones(rig)
		self.free_locals = nil
		begin_free(self, rig)
	end

	-- where the rig is drawn this frame
	function META:RememberFrame()
		self:PlaceDrawn()
		self.drawn_rotation = get_entity_frame(self):Copy()
		self.drawn_position = entity_position:Copy()
	end

	function META:DriveRig(rig, armature)
		self:RememberFrame()
		local entity_rotation = self.drawn_rotation

		if self.profile.Model then
			if not self.frames then self:BuildFrames() end

			self:ReadPoseBones(rig)

			local function get_bone(name)
				return scale_bone(rig:GetBone(name), get_scale(self))
			end

			begin_links(self, get_bone)
			local worlds, affected = begin_free(self, rig)

			for _, part in ipairs(self:GetPresentParts()) do
				local name = part.definition.Bone

				if self:IsDriven(part) then
					local index = rig.bone_indices[name:lower()]
					calibrate_frame(self, part, entity_rotation, scale_bone(rig:GetBone(name), get_scale(self)))
					set_rig_bone(
						rig,
						name,
						link_bone(self, part, get_bone, get_part_bone(self, part, entity_rotation, worlds[index])),
						get_scale(self)
					)
					affected[index] = true
				else
					self.frames[part.definition.Name].calibrated = nil
				end
			end

			end_free(self, rig)
			rig:Compute()
			self.driven_rig = rig
			return
		end

		if not self.frames then
			read_biped_bones(self, rig)
			self:BuildFrames()
		end

		local limp = {}

		local function get_bone(name)
			return biped.HasBone(rig, name) and
				scale_bone(biped.GetBone(rig, name), get_scale(self)) or
				nil
		end

		begin_links(self, get_bone)
		local worlds, affected = begin_free(self, rig)

		for _, part in ipairs(self:GetPresentParts()) do
			if self:IsDriven(part) then
				limp[part.definition.Name] = true

				if biped.HasBone(rig, part.definition.Bone) then
					local key = part.definition.Bone
					local name = biped.GetBoneName(rig, key)
					local index = rig.bone_indices[name:lower()]
					calibrate_frame(self, part, entity_rotation, scale_bone(biped.GetBone(rig, key), get_scale(self)))
					biped.ToRigFrame(
						rig,
						key,
						link_bone(self, part, get_bone, get_part_bone(self, part, entity_rotation, worlds[index]))
					)
					set_rig_bone(rig, name, worlds[index], get_scale(self))
					affected[index] = true
				end
			else
				self.frames[part.definition.Name].calibrated = nil
			end
		end

		for _, name in ipairs(aim_pose.Bones) do
			if limp[self.owner_of[name]] and not self.part_bones[name] then
				biped.ClearBone(rig, name)
			end
		end

		end_free(self, rig)
		rig:Compute()
		self.driven_rig = rig

		if armature then
			for name in pairs(biped.SourceBones) do
				if limp[self.owner_of[name]] and biped.HasBone(rig, name) then
					armature:SetBone(name, scale_bone(biped.GetBone(rig, name), get_scale(self)), "model")
				end
			end
		end
	end
end

function META:ResetParts()
	if not self.initialized or self.global_active or self.box_entity then return end

	for _, part in ipairs(self.parts) do
		if part.joint then part.joint:Remove() end

		if part.entity:IsValid() then part.entity:Remove() end
	end

	self.parts = {}
	self.part_by_name = {}
	self.part_by_role = {}
	self.bones = {}
	self.pose_bones = {}
	self.scaled_bones = nil
	self.profile = nil
	self.frames = nil
	self.attached = nil
	self.part_bones = nil
	self.owner_of = nil
	self.driven_rig = nil
	self.free_worlds, self.free_affected, self.free_part_bones, self.free_locals = nil, nil, nil, nil
	self.free_set = {}
	self.sources = {}
	self.impulses = {}
	self.held = {}
	self.total_mass = 0
	self.dynamic_count = 0
	self.frozen_count = 0
end

function META:OnRemove()
	if self.box_entity then self.box_entity:Remove() end

	for _, part in ipairs(self.parts) do
		if part.joint then part.joint:Remove() end

		if part.entity:IsValid() then part.entity:Remove() end
	end
end

return META:Register()
