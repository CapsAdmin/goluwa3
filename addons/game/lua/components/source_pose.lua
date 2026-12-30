local objects = import("goluwa/objects/objects.lua")
local prefab = import("goluwa/entities/prefab.lua")
local clip_redirect = import("lua/clip_redirect.lua")
local biped = import("lua/biped.lua")
local rig_profiles = import("lua/rig_profiles.lua")
local vfs = import("goluwa/vfs.lua")
local aim_pose = import("lua/aim_pose.lua")
local hit_pose = import("lua/hit_pose.lua")
local weight_pose = import("lua/weight_pose.lua")
local carry_pose = import("lua/carry_pose.lua")
local guard_pose = import("lua/guard_pose.lua")
local leg_pose = import("lua/leg_pose.lua")
local vital_pose = import("lua/vital_pose.lua")
local bone_keys = import("lua/bone_keys.lua")
local pose_variation = import("lua/pose_variation.lua")
local biped_clips = import("lua/biped_clips.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local REST_YAW_DEGREES = 90
local face_bind_pose_forward
local animations = import("lua/animations.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local movesets = import("lua/movesets.lua")
local keyframes = import("lua/keyframes.lua")
local impacts = import("lua/impacts.lua")
local UNIT = import("goluwa/static_world/units.lua").meters
local character_scale = import("lua/character_scale.lua")
local stage_pose = import("lua/stage_pose.lua")
local gait_changes = import("lua/gait_changes.lua")
local META = objects.CreateTemplate("source_pose")
local NO_RIG = {}
META:StartStorable()
META:GetSet("Profile", "creature")
META:GetSet("IdleSequence", "")
META:GetSet("WalkSequence", "")
META:GetSet("RunSequence", "")
META:IsSet("Mirror", false)
META:IsSet("OwnsArmature", false)
META:IsSet("LegIK", false)
META:GetSet("LegRig", NO_RIG)
META:GetSet("SocketProfile", "source_humanoid")
META:EndStorable()
local CLIP_BLEND = 0.15
local START_SPEED = 0.3
local STOP_SPEED = 0.12
local RUN_MARGIN = 1.1
local YAW_FOLLOW = 10
local MIN_RATE = 0.3
local MAX_RATE = 2.5
local armature_bone = Matrix44():Identity()
local PLAYER_WALK_SPEED = 100 * UNIT
local PLAYER_RUN_SPEED = 200 * UNIT
local SPRINT_START = 1.5
-- a weapon is carried from the first speed on and held again under the second, and only on the way forward
local CARRY_START = PLAYER_WALK_SPEED * 1.4
local CARRY_STOP = PLAYER_WALK_SPEED * 1.15
local CARRY_FORWARD_START = 0.4
local CARRY_FORWARD_STOP = 0.2
local MAX_SINK = 2.5 * UNIT
local SINK_PROBE = 0.1
local SINK_FOLLOW = 20
local DOWN = Vec3(0, -1, 0)
local SINK_OPTIONS = {IncludeRigidBodies = true}
local EXACT_LEGS_DISTANCE = 15
local LEG_PROBE = 0.5
local LEG_RISE = 0.35
local LEG_DROP = 0.45
local LEG_FOLLOW = 60
local PELVIS_FOLLOW = 12
local PELVIS_RISE_FOLLOW = 4
local STEP_LIFT = 0.04
local STEP_DESCEND = 0.4
local STEP_STOP = 0.15
local STEP_FLOOR_RISE = 0.02
local STEP_MAX_RATE = 4
local UP = Vec3(0, 1, 0)
local SPRINT_MAX_RATE = 1.5
local gait_context = {Forward = 1}
local GAIT_SPEED = {
	crouch = PLAYER_WALK_SPEED * 0.6,
	walk = PLAYER_WALK_SPEED,
	run = PLAYER_RUN_SPEED,
	sprint = PLAYER_RUN_SPEED * 2,
	swim = PLAYER_WALK_SPEED * 1.4,
}
local FORWARD_PARAMETERS = {move_x = 1, move_y = 0}
local DONOR_MALE = "models/humans/male_shared"
local DONOR_FEMALE = "models/humans/female_shared"
local FEMALE_MARKS = {"female", "alyx", "mossman", "chell"}
local DONOR_BIND_BONES = {
	["valvebiped.bip01_pelvis"] = true,
	["valvebiped.bip01_spine"] = true,
	["valvebiped.bip01_head1"] = true,
	["valvebiped.bip01_l_thigh"] = true,
	["valvebiped.bip01_l_calf"] = true,
	["valvebiped.bip01_l_foot"] = true,
	["valvebiped.bip01_l_upperarm"] = true,
	["valvebiped.bip01_l_forearm"] = true,
}
local SWITCH_TIME = 0.2
local ARM_BONES = {
	"clavicle_r",
	"upperarm_r",
	"forearm_r",
	"hand_r",
	"clavicle_l",
	"upperarm_l",
	"forearm_l",
	"hand_l",
}
local RIGHT_ARM = {"upperarm_r", "forearm_r", "hand_r"}
local LEFT_ARM = {"upperarm_l", "forearm_l", "hand_l"}
local native_speeds = setmetatable({}, {__mode = "k"})
local DONOR_GET_UP = "models/kleiner"
local ALYX_CLIP_DONORS = {male = "models/player/kleiner", female = "models/player/alyx"}
local clip_donors = {}

local function is_donor_clip(name)
	return name:starts_with("jump_holding_")
end

local function is_get_up_clip(name)
	return name == "Crouch_to_stand"
end

local function get_native_speed(clip)
	local speed = native_speeds[clip]

	if not speed then
		speed = clip:GetGroundSpeed(FORWARD_PARAMETERS)
		native_speeds[clip] = speed
	end

	return speed
end

function META:Initialize()
	-- a source_pose in a prefab is initialized once more when the build of its entity ends
	if self.initialized then return end

	self.initialized = true
	self.state = "idle"
	self.move_yaw = 0
	self.move_x = 0
	self.move_y = 0
	self.sequence = ""
	self.bones = {}
	self.read_bones = {}
	self.ground_sink = 0
	self.idle_bones = {}
	self.look_head = Matrix44()
	self.prev_bones = {}
	self.switch = 1
	self.layer_weight = 0
	self.carry_r, self.carry_l = carry_pose.NewState(), carry_pose.NewState()
	self.grip_follow = Matrix44():Identity()
	self.grip_blend = Matrix44():Identity()
	self.leg_shift = {0, 0}
	self.leg_state = leg_pose.NewState()
	self.vital = vital_pose.NewState()
	self.leg_ground = {0, 0}
	self.leg_scale = 1
	self.pelvis_ground = 0
	self.pelvis_mean = 0
	self.pelvis_rise = 0
	self.leg_normals = {Vec3(0, 1, 0), Vec3(0, 1, 0)}
	self.down_queries = setmetatable({}, {__mode = "k"})
	self.steps = {
		{
			height = 0,
			floor = math.huge,
			peak = 0,
			speed = 0,
			lifted = false,
			descending = false,
		},
		{
			height = 0,
			floor = math.huge,
			peak = 0,
			speed = 0,
			lifted = false,
			descending = false,
		},
	}

	if RENDER_3D and self.OwnsArmature then
		self.Owner:EnsureComponent("armature", {Skeleton = biped.SkeletonName})
	end

	self:AddGlobalEvent("Update")
end

function META:OnRemove()
	if self.character and self.character:IsValid() then
		local pose = self.character.character_pose

		if pose then pose.driver = nil end
	end
end

local function find_ancestor(entity, component)
	local node = entity

	while node:IsValid() do
		if node[component] then return node end

		node = node:GetParent()
	end
end

local function swim_sequence(prefix, suffix, clips)
	local name = prefix .. suffix

	if clips[name] then return name end

	return prefix .. "all"
end

function META:GetOverride(pose, suffix, clips)
	for i = #pose.anims, 1, -1 do
		local inst = pose.anims[i]

		if inst.def.Sequence then
			local sequence = inst.def.Sequence(inst, suffix, clips)

			if sequence then return sequence, inst end
		end
	end
end

function META:SwitchSequence(animator, sequence, override, redirect)
	self.sequence = sequence
	animator:SetLoop(not override or override.def.Loop ~= false or (redirect and redirect.Loop))
	animator:SetSequence(sequence)

	if override and override.def.Loop == false then animator:Restart() end

	if redirect and redirect.StartTime then animator:SetTime(redirect.StartTime) end
end

local function is_upside_down(pose)
	for i = 1, #pose.anims do
		if pose.anims[i].def.CreatureUpsideDown then return true end
	end

	return false
end

local function find_creature_sequence(pose, clips)
	local anims = pose.anims

	for i = #anims, 1, -1 do
		local names = anims[i].def.CreatureSequences

		if names then
			for _, name in ipairs(names) do
				if clips[name] then return name, anims[i] end
			end
		end
	end
end

local EYE_LOOK_DISTANCE = 10
local LOOK_HEAD = Vec3()
local LOOK_FORWARD = Vec3()

function META:DriveClip(animator, segment, time, other, other_time, weight)
	if self.clip_segment ~= segment then
		self.base_blend = self.base_blend or animator.BlendTime
		self.clip_segment = segment
		self.sequence = segment[3]
		animator:SetBlendTime(segment.Blend or CLIP_BLEND)
		animator:SetLoop(false)
		animator:SetSequence(segment[3])
	end

	animator:SetPlaying(false)
	animator:SetTime(time)
	animator:SetBlendClip(other and other[3], other_time, weight)
end

function META:ReleaseClip(animator)
	if not self.clip_segment then return end

	self.clip_segment = nil
	animator:SetBlendClip(nil)
	animator:SetPlaying(true)
	animator:SetBlendTime(self.base_blend)
end

function META:UpdateCreature(animator, skeleton, pose, dt)
	local reaction, inst

	-- one with the legs of a human stumbles by itself
	if not self.LegIK then
		reaction, inst = find_creature_sequence(pose, skeleton.ClipsByName)
	end

	if reaction then
		if self.reaction_inst ~= inst then
			self.reaction_inst = inst
			self.sequence = reaction
			animator:SetLoop(false)
			animator:SetSequence(reaction)
			animator:Restart()
		end

		animator:SetSpeed(pose:GetTimeScale() * pose.rate_variation)
		return
	end

	self.reaction_inst = nil

	-- on its back it kicks as if it could still run
	if is_upside_down(pose) and skeleton.ClipsByName[self.RunSequence] then
		self:ReleaseClip(animator)

		if self.sequence ~= self.RunSequence then
			self:SwitchSequence(animator, self.RunSequence)
		end

		animator:SetSpeed(pose:GetTimeScale() * pose.rate_variation)
		return
	end

	local action, phase = pose:GetActiveAction()
	local move = action and movesets.GetMove(action)
	local segment, time, _, other, other_time, weight

	if move and move.Clips then
		segment, time, _, other, other_time, weight = keyframes.SampleClip(move, phase, skeleton.ClipsByName)
	end

	if segment then
		self:DriveClip(animator, segment, time, other, other_time, weight)
		return
	end

	self:ReleaseClip(animator)
	local forward_speed = pose.locomotion and pose.forward_speed or 0
	local left_speed = pose.locomotion and -pose.right_speed or 0
	local speed = math.sqrt(forward_speed * forward_speed + left_speed * left_speed)
	local params = animator.pose_parameters
	local state = self.state

	if speed < (state == "idle" and START_SPEED or STOP_SPEED) then
		state = "idle"
	else
		local walk = skeleton.ClipsByName[self.WalkSequence]
		local run = skeleton.ClipsByName[self.RunSequence]

		if run and run ~= walk then
			local walk_speed = walk and walk:GetGroundSpeed(params) or 0
			local middle = (walk_speed + run:GetGroundSpeed(params)) / 2
			state = speed > middle * (
					state == "run" and
					1 / RUN_MARGIN or
					RUN_MARGIN
				)
				and
				"run" or
				"walk"
		else
			state = "walk"
		end
	end

	self.state = state
	local sequence = state == "run" and
		self.RunSequence or
		state == "walk" and
		self.WalkSequence or
		self.IdleSequence

	if sequence ~= self.sequence then self:SwitchSequence(animator, sequence) end

	local clip = skeleton.ClipsByName[sequence]
	local rate = 1

	if state ~= "idle" and clip then
		local ground_speed = clip:GetGroundSpeed(params)

		if ground_speed > 0 then
			rate = math.clamp(speed / ground_speed, MIN_RATE, MAX_RATE)
		end
	end

	animator:SetSpeed(rate * pose:GetTimeScale() * pose.rate_variation)

	if clip and clip.Duration > 0 and pose:GetTimeScale() == 1 then
		local ground_speed = clip:GetGroundSpeed(params)

		if state == "idle" then
			animator:SyncCycle(
				pose_variation.GetClockCycle(pose.seed, pose.rate_scale, system.GetGameTime(), clip.Duration),
				dt
			)
		elseif ground_speed > 0 then
			animator:SyncCycle(
				pose_variation.GetStrideCycle(pose.seed, pose.rate_scale, pose.Distance, ground_speed * clip.Duration),
				dt
			)
		end
	end

	local range = skeleton.PoseParameterRanges.move_yaw

	if range and state ~= "idle" then
		local target = math.deg(math.atan2(left_speed, forward_speed))
		local difference = (target - self.move_yaw + 180) % 360 - 180
		self.move_yaw = math.clamp(self.move_yaw + difference * math.min(dt * YAW_FOLLOW, 1), range[1], range[2])
		animator:SetPoseParameterByName("move_yaw", self.move_yaw)
	end
end

function META:AddDonorClips(skeleton)
	if skeleton.donor_checked then return end

	skeleton.donor_checked = true
	local path = self.Owner.model:GetModelPath():lower()
	local dressed = self.Owner.dressed_body
	local female = dressed and dressed:IsFemale() or false

	for _, mark in ipairs(FEMALE_MARKS) do
		if path:find(mark, 1, true) then
			female = true

			break
		end
	end

	if rig_profiles.Get(skeleton).Name == "alyx" then
		local donor_path = female and ALYX_CLIP_DONORS.female or ALYX_CLIP_DONORS.male

		if vfs.IsFile(donor_path .. ".mdl") then
			local animation_retarget = import("goluwa/render3d/animation/retarget.lua")
			local donor = clip_donors[donor_path]

			if not donor then
				donor = import("lua/model_decoders/mdl.lua").LoadSkeleton(donor_path)
				clip_donors[donor_path] = donor
			end

			animation_retarget.AddSkeleton(skeleton, donor, animation_retarget.ValveBipedToAlyx)
		end

		return
	end

	local bare = not skeleton.Clips[1]
	biped_clips.Add(skeleton, female)
	local donor = female and DONOR_FEMALE or DONOR_MALE
	local mdl_decoder = import("lua/model_decoders/mdl.lua")

	-- a body that is not from a game moves like the players of gmod
	if bare then
		local player = female and ALYX_CLIP_DONORS.female or ALYX_CLIP_DONORS.male

		if not vfs.IsFile(player .. ".mdl") then return end

		mdl_decoder.AddAnimations(skeleton, player, nil, DONOR_BIND_BONES)
	end

	mdl_decoder.AddAnimations(skeleton, donor, is_donor_clip, DONOR_BIND_BONES)
	mdl_decoder.AddAnimations(skeleton, DONOR_GET_UP, is_get_up_clip, DONOR_BIND_BONES)
	import("goluwa/render3d/animation/retarget.lua").AddBanks(skeleton)
end

-- if what is in the hands is carried as one does while running instead of being held ready
function META:UpdateCarry(pose, holder, speed, forward_speed, crouching)
	local right = holder and holder:GetPosedWeapon("right")
	local left = holder and holder:GetPosedWeapon("left")
	local carrying = pose.carry_wanted
	local wanted = (
			right and
			right.weapon:GetCarry() ~= "" or
			left and
			left.weapon:GetCarry() ~= ""
		)
		and
		not crouching and
		not pose.swimming and
		not pose:IsBlocking()
		and
		not pose.state_args.roll and
		not pose:GetActiveAction()
		and
		not animations.PosesWeapon(pose)

	if wanted then
		-- a jump keeps it as it was
		if pose.airborne then
			wanted = carrying
		else
			wanted = speed > (
					carrying and
					CARRY_STOP or
					CARRY_START
				)
				and
				forward_speed > speed * (
					carrying and
					CARRY_FORWARD_STOP or
					CARRY_FORWARD_START
				)
		end
	end

	pose.carry_wanted = wanted or false
end

function META:UpdatePlayer(animator, pose, dt)
	local forward_speed = pose.locomotion and pose.forward_speed or 0
	local right_speed = pose.locomotion and pose.right_speed or 0
	local speed = math.sqrt(forward_speed * forward_speed + right_speed * right_speed)
	local crouching = pose:IsCrouching() or pose.forced_crouch
	local override, sequence
	local clips = animator.skeleton.ClipsByName
	local holder = pose.Owner.weapon_holder
	local weapon = holder and holder:GetWeapon("right")
	local suffix = weapon and not weapon.weapon:IsSheathed() and weapon.weapon:GetStance() or "all"

	-- a state can say what stance the character is in, whatever it holds
	for i = #pose.anims, 1, -1 do
		local inst = pose.anims[i]

		if inst.def.Stance and inst.on then
			local stance = inst.def.Stance(inst, clips)

			if stance then
				suffix = stance

				break
			end
		end
	end

	sequence, override = self:GetOverride(pose, suffix, clips)
	self:UpdateCarry(pose, holder, speed, forward_speed, crouching)

	-- the stance is that of a weapon held in front
	if pose.carry_wanted then suffix = "all" end

	local redirect = override and override.redirect

	if redirect and redirect.Hold then
		self.hold_sequence, self.hold_inst, self.hold_time = sequence, override, redirect.Hold
	elseif self.hold_time then
		self.hold_time = self.hold_time - dt

		if self.hold_time <= 0 or pose.airborne or speed > PLAYER_WALK_SPEED * 0.5 then
			self.hold_time = nil
		else
			sequence, override = self.hold_sequence, self.hold_inst
		end
	end

	local swim_speed

	if pose.swimming then
		local vertical_speed = pose.vertical_speed or 0
		swim_speed = math.sqrt(speed * speed + vertical_speed * vertical_speed)
		crouching = false

		-- one-shot actions (flinch, reload...) still play over the swim; looping states like air do not
		if override and override.def.Kind ~= "action" then
			override, redirect = nil, nil
		end
	end

	local air_crouch = not swim_speed and
		crouching and
		pose.airborne and
		override and
		override.def.Kind == "state"
	local sprinting = not crouching and not pose.airborne and speed > PLAYER_RUN_SPEED * SPRINT_START
	self.sprinting = sprinting

	-- whoever looks out of the body keeps the weapon in view until a sprint
	if pose:IsFirstPerson() and not sprinting and not pose.airborne then
		pose.carry_wanted = false
	end

	self.gait_changes = self.gait_changes or gait_changes.New()

	if override or swim_speed or pose.airborne or not pose.locomotion then
		gait_changes.Reset(self.gait_changes, crouching)
	else
		sequence, override = gait_changes.Update(
			self.gait_changes,
			pose,
			speed,
			forward_speed,
			sprinting,
			crouching,
			suffix,
			clips,
			dt
		)
	end

	-- only one with legs that can step around keeps them where they are
	pose.steps_around = biped_clips.GetChange("biped_turn_left", "idle_" .. suffix, suffix, clips) ~= nil
	local gait = crouching and
		"crouch" or
		(
			sprinting and
			"sprint" or
			(
				speed > PLAYER_WALK_SPEED * 1.4 and
				"run" or
				"walk"
			)
		)
	local rate = 1

	if air_crouch then
		sequence = suffix == "all" and "cidle_all" or "cidle_" .. suffix
		override = nil
	elseif swim_speed and not override then
		sequence = swim_sequence(swim_speed >= 0.15 and "swimming_" or "swim_idle_", suffix, clips)
	elseif override then

	elseif speed < 0.15 then
		sequence = (crouching and "cidle_" or "idle_") .. suffix

		if suffix == "all" then
			sequence = crouching and "cidle_all" or "idle_all_01"
		end
	elseif gait == "crouch" then
		sequence = "cwalk_" .. suffix
	elseif gait == "sprint" then
		sequence = "run_all_02"
	elseif gait == "run" then
		sequence = suffix == "all" and "run_all_01" or "run_" .. suffix
	else
		sequence = "walk_" .. suffix
	end

	if swim_speed then gait = "swim" end

	if not override then
		local kind = gait

		if swim_speed then
			if swim_speed < 0.15 then kind = "swim_idle" end
		elseif air_crouch or speed < 0.15 then
			kind = crouching and "crouch_idle" or "idle"
		end

		gait_context.Forward = speed >= 0.15 and forward_speed / speed or 1
		sequence, redirect = clip_redirect.Resolve(kind, sequence, clips, gait_context)
	end

	-- a state can say what the character moves in on the ground, in place of what was picked for how fast it goes
	if not override and not air_crouch and not swim_speed then
		for i = #pose.anims, 1, -1 do
			local inst = pose.anims[i]

			if inst.def.Gait and inst.on then
				local held = inst.def.Gait(inst, clips)

				if held then
					sequence, redirect = held, nil

					break
				end
			end
		end
	end

	local clip = animator.skeleton.ClipsByName[sequence]
	local reference = GAIT_SPEED[gait]
	local native = clip and not override and get_native_speed(clip) or 0

	if native > 0 then reference = native end

	if redirect and redirect.SpeedScale then
		reference = reference * redirect.SpeedScale
	end

	if gait == "sprint" and (not redirect or redirect.SprintCap ~= false) then
		reference = math.max(reference, GAIT_SPEED.sprint / SPRINT_MAX_RATE)
	end

	local segment, clip_time, _, other, other_time, weight

	if override and override.def.Clips then
		segment, clip_time, _, other, other_time, weight = keyframes.SampleClip(override.def, override.phase, clips)
	end

	if segment and self.clip_segment ~= segment then
		self.base_blend = self.base_blend or animator.BlendTime
		animator:SetBlendTime(segment.Blend or CLIP_BLEND)
	end

	if sequence ~= self.sequence then
		-- a short clip is over before the usual blend is
		local blend = not segment and override and override.def.Blend

		if blend and override.def.Kind == nil then
			self.change_blend = self.change_blend or animator.BlendTime
			animator:SetBlendTime(blend)
		elseif self.change_blend then
			if not segment then animator:SetBlendTime(self.change_blend) end

			self.change_blend = nil
		end

		self:SwitchSequence(animator, sequence, override, redirect)
	end

	if segment then
		self.clip_segment = segment
		animator:SetPlaying(false)
		animator:SetTime(clip_time)
		animator:SetBlendClip(other and other[3], other_time, weight)
	else
		self:ReleaseClip(animator)
	end

	-- a state that says where in its sequence the character is holds the animator there
	local cycle = override and
		override.def.Cycle and
		not segment and
		clip and
		clip.Duration > 0 and
		override.def.Cycle(override, clip.Duration, dt)

	if cycle then
		self.cycle_held = true
		animator:SetPlaying(false)
		animator:SetTime(math.min(cycle, 0.9999) * clip.Duration)
	elseif self.cycle_held then
		self.cycle_held = nil
		animator:SetPlaying(true)
	end

	if swim_speed and not override then
		rate = swim_speed >= 0.15 and math.clamp(swim_speed / reference, 0.5, 1.6) or 1
	elseif speed >= 0.15 and not override and not air_crouch then
		rate = math.clamp(
			speed * pose_variation.GetStrideScale(forward_speed, right_speed, crouching) / reference,
			0.4,
			redirect and redirect.MaxRate or 2
		)
	end

	animator:SetSpeed(
		rate * (
				override and
				override.def.Speed or
				1
			) * pose:GetTimeScale() * pose.rate_variation
	)

	if clip and clip.Duration > 0 and not override and pose:GetTimeScale() == 1 then
		if (swim_speed or speed) < 0.15 then
			animator:SyncCycle(
				pose_variation.GetClockCycle(pose.seed, pose.rate_scale, system.GetGameTime(), clip.Duration),
				dt
			)
		else
			animator:SyncCycle(
				pose_variation.GetStrideCycle(pose.seed, pose.rate_scale, pose.Distance, reference * clip.Duration),
				dt
			)
		end
	end

	local follow = math.min(dt * 10, 1)
	self.move_x = self.move_x + (forward_speed / reference - self.move_x) * follow
	self.move_y = self.move_y + (right_speed / reference - self.move_y) * follow
	animator:SetPoseParameterByName("move_x", math.clamp(self.move_x, -1, 1))
	animator:SetPoseParameterByName("move_y", math.clamp(self.move_y, -1, 1))
	animator:SetPoseParameterByName("move_lean", gait_changes.GetLean(self.gait_changes, pose, dt))
	animator:SetPoseParameterByName("vertical_velocity", math.clamp(pose.vertical_speed / 4, -1, 1))
	self:UpdateGrip(animator, pose, holder)
	self:UpdateLayer(animator, pose, clips)
end

do
	local CLIP = "idle_melee2"
	local roots, weights = {}, {0, 0}

	-- the clips of the free arms have open hands, the fingers are closed around what is carried
	function META:UpdateGrip(animator, pose, holder)
		local right = holder and holder:GetPosedWeapon("right")
		local left = holder and holder:GetPosedWeapon("left")
		local names = rig_profiles.Get(animator.skeleton).Bones
		right = right and right.weapon
		left = left and left.weapon

		if
			not (
				right and
				right:GetCarry() ~= "" or
				left and
				left:GetCarry() ~= ""
			) or
			not animator.skeleton.ClipsByName[CLIP] or
			not names.hand_r or
			not names.hand_l
		then
			animator:SetGrip(nil)
			return
		end

		local hold = animations.GetWeight(pose, "hold")
		roots[1], roots[2] = names.hand_r, names.hand_l
		weights[1] = right and right:GetCarry() ~= "" and hold or 0
		weights[2] = (
				right and
				right:IsTwoHanded() or
				left and
				left:GetCarry() ~= ""
			)
			and
			hold or
			0
		animator:SetGrip(CLIP, roots, weights)
	end
end

do
	local cycle = {0}

	-- an action can play a clip on the upper body alone. How much it has of the arms is what is let go of the weapon's hold
	function META:UpdateLayer(animator, pose, clips)
		local inst = animations.GetLayer(pose)
		local layer = inst and inst.def.Layer

		if
			not layer or
			not clips[layer.Clip] and
			not animator.skeleton.DeltaClips[layer.Clip]
		then
			self.layer_weight = 0
			animator:SetLayer(nil)
			return
		end

		-- the one before can still be on its way out
		self.layer_weight = animations.GetLayerWeight(pose)
		inst.layered = true
		animations.SampleKeys(layer.Keys, inst.phase, cycle, 1)
		local names = rig_profiles.Get(animator.skeleton).Bones
		-- a waist that bends over the weapon puts the collar in front of the eyes of whoever looks out of the body
		local root = pose:IsFirstPerson() and names.back or names.waist
		animator:SetLayer(layer.Clip, math.min(cycle[1], 0.9999), inst.weight, root)
	end
end

function META:GetBodyScale()
	return character_scale.Get(self.character)
end

local down_ray = Vec3()

-- the legs are cosmetic: a ray of the last frame is good enough when the physics thread is busy, and from far away
-- always, where it is traced by that thread instead of in the frame
function META:CastDown(key, x, y, z, reach, character, position)
	down_ray:Set(x, y, z)
	local camera = render3d.GetCamera():GetPosition()

	if
		(
			camera.x - position.x
		) ^ 2 + (
			camera.y - position.y
		) ^ 2 + (
			camera.z - position.z
		) ^ 2 < EXACT_LEGS_DISTANCE * EXACT_LEGS_DISTANCE
	then
		return physics.RayCastAsync(key, down_ray, DOWN, reach, character, nil, SINK_OPTIONS)
	end

	local query = self.down_queries[key]

	if not query then
		query = {}
		self.down_queries[key] = query
	end

	physics.QueueRayCast(query, down_ray, DOWN, reach, character, nil, SINK_OPTIONS)
	local hit = query.result

	-- what it hit may have been removed since
	if hit and (hit.entity and not hit.entity:IsValid()) then return nil end

	return hit
end

function META:UpdateGroundSink(character, pose, dt)
	local target = 0
	local max_sink = MAX_SINK * character_scale.Get(character)

	if pose.grounded and physics.instance and not pose:GetSeat():IsValid() then
		local transform = character.transform
		local position = transform:GetRenderPositionRotation() or transform:GetPosition()
		local hit = self:CastDown(
			self,
			position.x,
			position.y + SINK_PROBE,
			position.z,
			SINK_PROBE + max_sink * 2,
			character,
			position
		)

		if hit then target = math.clamp(position.y - hit.position.y, 0, max_sink) end
	end

	self.ground_sink = self.ground_sink + (target - self.ground_sink) * math.min(dt * SINK_FOLLOW, 1)
end

local FEET = {"foot_r", "foot_l"}
-- how far above the ground the ankle of a foot that slides over it can be
local SLIDE_REACH = 0.25

function META:UpdateFeet(character, pose, dt, bones, feet, soles)
	local world = self.Owner.transform:GetWorldMatrix()
	local position = character.transform:GetRenderPositionRotation() or
		character.transform:GetPosition()
	local plane = position.y - self.ground_sink
	local grounded = pose.grounded and physics.instance
	local follow = math.min(dt * LEG_FOLLOW, 1)
	local rotation = world:GetRotation():GetConjugated()
	local ground = self.leg_ground
	local mean = 0
	local owner_scale = character_scale.Get(character)
	local scale = self.leg_scale * owner_scale

	if not self.leg_ready then
		self.leg_ready = true
		self.pelvis_ground, self.pelvis_mean = plane, plane

		for i = 1, #feet do
			ground[i] = plane
		end
	end

	for i, name in ipairs(feet) do
		local foot = bones[name]
		local sole = soles and soles[i]
		local sx, sy, sz = foot.m30, foot.m31, foot.m32

		if sole then
			sx, sy, sz = foot:TransformVectorUnpacked(sole.x, sole.y, sole.z)
		end

		local x, y, z = world:TransformVectorUnpacked(sx, sy, sz)
		local hit = grounded and
			self:CastDown(
				self.steps[i],
				x,
				y + LEG_PROBE * scale,
				z,
				LEG_PROBE * scale + LEG_DROP * scale,
				character,
				position
			)
		local target = grounded and ground[i] or plane
		local normal = UP

		if hit then
			target = math.clamp(hit.position.y, plane - LEG_DROP * scale, plane + LEG_RISE * scale)
			normal = rotation:VecMul(hit.normal or UP)
		end

		if hit and pose.state_args.slide and y - hit.position.y < SLIDE_REACH * scale then
			impacts.FireFootSlide(
				character,
				name,
				hit,
				Vec3(x, hit.position.y, z),
				math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2) * owner_scale
			)
		end

		local step = self.steps[i]
		local height = sy * owner_scale + self.ground_sink
		local rate = math.max((height - step.height) / dt, -STEP_MAX_RATE)
		step.height = height

		if pose.airborne then
			step.lifted, step.descending, step.peak = true, true, math.huge
			step.speed = math.max(step.speed, -rate - pose.vertical_speed)
		elseif step.lifted then
			step.speed = math.max(step.speed, -rate - math.min(pose.vertical_speed, 0))
			step.peak = math.max(step.peak, height)

			if rate < -STEP_DESCEND * scale then step.descending = true end

			if
				step.descending and
				rate > -STEP_STOP * scale and
				height < (
					step.peak + step.floor
				) * 0.5
			then
				if hit then impacts.FireFootstep(character, name, hit, step.speed) end

				step.lifted, step.descending, step.speed, step.floor = false, false, 0, height
			end
		elseif height > step.floor + STEP_LIFT * scale then
			step.lifted, step.peak = true, height
		else
			step.floor = math.min(step.floor + dt * STEP_FLOOR_RISE * scale, height)
		end

		ground[i] = ground[i] + (target - ground[i]) * follow
		local current = self.leg_normals[i]
		current:Set(
			current.x + (normal.x - current.x) * follow,
			current.y + (normal.y - current.y) * follow,
			current.z + (normal.z - current.z) * follow
		)
		self.leg_shift[i] = math.clamp(ground[i] - plane, -LEG_DROP * scale, LEG_RISE * scale)
		mean = mean + ground[i] / #feet
	end

	-- there is no ground to follow slowly, the hips would hang behind the rise and then above the legs
	if pose.leaping then
		for i = 1, #feet do
			ground[i] = plane
			self.leg_shift[i] = 0
		end

		self.pelvis_mean, self.pelvis_ground, self.pelvis_rise = plane, plane, 0
		return plane
	end

	local rise = (mean - self.pelvis_mean) / dt
	self.pelvis_mean = mean
	self.pelvis_rise = self.pelvis_rise + (
			rise - self.pelvis_rise
		) * math.min(dt * PELVIS_RISE_FOLLOW, 1)
	self.pelvis_ground = self.pelvis_ground + (
			mean + self.pelvis_rise / PELVIS_FOLLOW - self.pelvis_ground
		) * math.min(dt * PELVIS_FOLLOW, 1)
	return plane
end

local leg_before = {}

for _, name in ipairs(aim_pose.Bones) do
	leg_before[name] = Matrix44():Identity()
end

function META:UpdateLegs(character, pose, dt, bones)
	local plane = self:UpdateFeet(character, pose, dt, bones, FEET)
	local shift = self.leg_shift
	local owner_scale = character_scale.Get(character)
	leg_pose.ApplyKeys(
		bones,
		pose,
		self.held_l and not self.held_r and -1 or 1,
		self.leg_state,
		weight_pose.GetPelvis(pose.weight, pose, hit_pose.GetPelvis(pose.hits, pose, self.vital.pelvis))
	)
	leg_pose.Apply(
		bones,
		shift[1] / owner_scale,
		shift[2] / owner_scale,
		math.clamp((self.pelvis_ground - plane) / owner_scale, -LEG_DROP, LEG_RISE),
		self.leg_normals,
		self.leg_state
	)
end

do
	local SEAT_ARM_BONES = {
		{"clavicle_r", "upperarm_r", "forearm_r", "hand_r"},
		{"clavicle_l", "upperarm_l", "forearm_l", "hand_l"},
	}
	local SEAT_LEG_BONES = {
		{"thigh_r", "calf_r", "foot_r"},
		{"thigh_l", "calf_l", "foot_l"},
	}
	local SIDES = {1, -1}
	local SEAT_PELVIS_HEIGHT = 0.02
	local grip_position = Vec3()
	local grip_rotation = Quat()
	local world_rotation = Quat()
	local before = {}

	for i = 1, 4 do
		before[i] = Matrix44():Identity()
	end

	local function save_chain(bones, chain, weight)
		if weight >= 0.999 then return end

		for i, name in ipairs(chain) do
			aim_pose.CopyMatrix(before[i], bones[name])
		end
	end

	local function blend_chain(bones, chain, weight)
		if weight >= 0.999 then return end

		for i, name in ipairs(chain) do
			aim_pose.BlendMatrix(bones[name], before[i], bones[name], weight)
		end
	end

	function META:ApplySeat(pose, bones, weight)
		local pelvis = bones.body
		local dx = -pelvis.m30 * weight
		local dy = (SEAT_PELVIS_HEIGHT - pelvis.m31) * weight
		local dz = -pelvis.m32 * weight

		for _, name in ipairs(aim_pose.Bones) do
			local matrix = bones[name]
			matrix.m30, matrix.m31, matrix.m32 = matrix.m30 + dx, matrix.m31 + dy, matrix.m32 + dz
		end

		-- the leg ik smoothing is stale once the character stands up again
		self.leg_ready = false
		local seat = pose:GetSeatComponent()

		if not seat then return end

		local inverse = self.Owner.transform:GetWorldMatrixInverse()
		inverse:GetRotation(world_rotation)

		for i, side in ipairs(SIDES) do
			local node = seat:GetLimbNode(side == 1 and seat.FootRight or seat.FootLeft)

			if node then
				local world = node.transform:GetWorldMatrix()
				save_chain(bones, SEAT_LEG_BONES[i], weight)
				leg_pose.SolveFoot(bones, i, inverse:TransformVectorUnpacked(world.m30, world.m31, world.m32))
				blend_chain(bones, SEAT_LEG_BONES[i], weight)
			end

			node = seat:GetLimbNode(side == 1 and seat.HandRight or seat.HandLeft)

			if node then
				local world = node.transform:GetWorldMatrix()
				grip_position:Set(inverse:TransformVectorUnpacked(world.m30, world.m31, world.m32))
				world:GetRotation(grip_rotation)
				grip_rotation:SetMul(world_rotation, grip_rotation)
				save_chain(bones, SEAT_ARM_BONES[i], weight)
				aim_pose.SolveGrip(bones, side, grip_position, grip_rotation)
				blend_chain(bones, SEAT_ARM_BONES[i], weight)
			end
		end
	end
end

do
	local function get_weapon(entity)
		return entity and entity:IsValid() and entity.weapon or nil
	end

	local function is_gone(entity)
		return entity and not entity:IsValid()
	end

	function META:ApplyCarry(bones, pose, dt, weapon_r, weapon_l, carry_r, carry_l, weight)
		local forward = pose.Owner.transform:GetRotation():GetForward()
		local yaw = math.atan2(-forward.x, -forward.z)
		local turn = (yaw - (self.carry_yaw or yaw) + math.pi) % (math.pi * 2) - math.pi
		self.carry_yaw = yaw

		if not carry_r then self.carry_r.ready = false end

		if not carry_l then self.carry_l.ready = false end

		if not carry_r and not carry_l then return end

		local rise = pose.airborne and pose.vertical_speed * dt or 0

		-- a lean of the body would move the eyes of whoever looks out of it
		if not pose:IsFirstPerson() then
			carry_pose.ApplyBody(bones, pose, carry_r or carry_l, weight, carry_r and 1 or -1)
		end

		if carry_r then
			carry_pose.Solve(bones, self.carry_r, carry_r, weapon_r, 1, weight, dt, turn, rise, pose.weight)
		end

		if carry_l then
			carry_pose.Solve(bones, self.carry_l, carry_l, weapon_l, -1, weight, dt, turn, rise, pose.weight)
		end
	end

	function META:MirrorBones(rig, armature, pose, dt)
		-- the model can have a size of its own under the character (an outfit that sizes its wearer), which the
		-- armature does not have
		local scale = character_scale.Get(pose.Owner) * self.Owner.transform:GetScale().y
		local holder = pose.Owner.weapon_holder
		local right = holder and holder:GetPosedWeapon("right") or false
		local left = holder and holder:GetPosedWeapon("left") or false
		local armed = (
				right or
				left
			)
			and
			(
				right and
				right.weapon:IsAlwaysPose() or
				left and
				left.weapon:IsAlwaysPose()
				or
				not self.sprinting and
				not pose.airborne or
				pose.carry_wanted or
				not pose.airborne and
				(
					right and
					right.weapon:GetCarry() ~= "" or
					left and
					left.weapon:GetCarry() ~= ""
				)
				or
				animations.PosesWeapon(pose)
			)

		if animations.IsTumbling(pose) then armed = false end

		local bones = self.bones
		pose.hold_wanted = armed and true or false

		if armed and (self.held_r ~= right or self.held_l ~= left) then
			if self.held_r ~= nil then
				self.prev_r, self.prev_l = self.held_r, self.held_l
				self.switch = 0
			end

			self.held_r, self.held_l = right, left
		end

		if self.prev_r ~= nil then
			self.switch = math.min(self.switch + dt / SWITCH_TIME, 1)

			if self.switch >= 1 or is_gone(self.prev_r) or is_gone(self.prev_l) then
				self.prev_r, self.prev_l = nil, nil
			end
		end

		local layer = self.layer_weight
		local hold = animations.GetWeight(pose, "hold") * (1 - layer)
		local weapon_r = hold > 0.001 and get_weapon(self.held_r) or nil
		local weapon_l = hold > 0.001 and get_weapon(self.held_l) or nil
		local weapon = weapon_r or weapon_l
		local prev = weapon and self.prev_r ~= nil
		local idle = self.idle_bones
		local before = self.prev_bones
		-- the bones an outfit moves and turns are read as it has them
		local outfit_bones = self.Owner.bone_pose

		for _, name in ipairs(aim_pose.Bones) do
			biped.ClearBone(rig, name, outfit_bones)
		end

		biped.ReadBones(rig, bones, self.read_bones)
		-- as the clip has them, which is what the steps do to what is held
		pose.hips_height = bones.body.m31

		if weapon and hold < 0.999 then
			for name, matrix in pairs(bones) do
				if not idle[name] then idle[name] = Matrix44():Identity() end

				aim_pose.CopyMatrix(idle[name], matrix)
			end
		end

		if prev then
			for name, matrix in pairs(bones) do
				if not before[name] then before[name] = Matrix44():Identity() end

				aim_pose.CopyMatrix(before[name], matrix)
			end
		end

		local carry = weapon and animations.GetWeight(pose, "carry") * (1 - layer) or 0
		local carry_r = carry > 0.001 and carry_pose.Get(weapon_r) or nil
		local carry_l = carry > 0.001 and
			not (
				weapon_r and
				weapon_r:IsTwoHanded()
			)
			and
			carry_pose.Get(weapon_l) or
			nil
		aim_pose.Apply(
			bones,
			pose,
			weapon_r,
			weapon_l,
			carry_r and
				not weapon_l and
				not weapon_r:IsTwoHanded()
				and
				carry or
				0
		)
		self:ApplyCarry(bones, pose, dt, weapon_r, weapon_l, carry_r, carry_l, carry)

		if layer > 0 and not weapon then
			aim_pose.AimArms(bones, aim_pose.GetAim(pose, pose.hold_aim), layer)
		end

		-- an arm solved onto a weapon has lost what the outfit does to it. It is put back, so the weapon, which
		-- is drawn in the hand, goes where the outfit has the hand (only what is seen: aiming is not changed)
		if outfit_bones and weapon then
			if weapon_r then biped.ApplyBoneOffsets(rig, bones, RIGHT_ARM, outfit_bones) end

			if weapon_l or weapon_r and weapon_r:IsTwoHanded() then
				biped.ApplyBoneOffsets(rig, bones, LEFT_ARM, outfit_bones)
			end
		end

		if prev then
			aim_pose.Apply(before, pose, get_weapon(self.prev_r), get_weapon(self.prev_l))

			for _, name in ipairs(ARM_BONES) do
				aim_pose.BlendMatrix(
					bones[name],
					before[name],
					bones[name],
					self.switch * self.switch * (3 - 2 * self.switch)
				)
			end
		end

		if weapon and hold < 0.999 then
			aim_pose.Apply(idle, pose, nil, nil)

			if layer > 0 then
				aim_pose.AimArms(idle, aim_pose.GetAim(pose, pose.hold_aim), layer)
			end

			for _, name in ipairs(ARM_BONES) do
				aim_pose.BlendMatrix(bones[name], idle[name], bones[name], hold)
			end
		end

		local shield = aim_pose.UpdateShield(self, pose, holder, dt) * (1 - layer)

		if shield > 0.001 then
			guard_pose.ApplyStance(bones, pose, shield)
			aim_pose.SolveShield(bones, pose, shield, guard_pose.GetHit(pose) * guard_pose.HitShield)
		end

		-- whoever looks out of the body would have the view and the weapon go up and down with it
		local agent = pose.Owner.ai_controller
		vital_pose.Update(self.vital, pose, system.GetGameTime(), dt, agent)
		local choreography = pose.Owner.choreography
		local _, look_point = nil, nil

		if choreography then _, look_point = choreography:GetLook() end

		vital_pose.UpdateHead(
			self.vital,
			agent and
				not agent.focus and
				not look_point and
				self.Owner.eyes or
				nil,
			dt
		)

		if not pose:IsFirstPerson() then vital_pose.Apply(bones, self.vital) end

		if choreography then choreography:ApplyBones(bones) end

		local body_scale = self:GetBodyScale()

		for _, name in ipairs(aim_pose.Bones) do
			bones[name].m31 = bones[name].m31 - self.ground_sink / body_scale
		end

		for i = 1, #pose.anims do
			local inst = pose.anims[i]
			local def = inst.def

			if def.BoneKeys and not inst.clip then
				bone_keys.Apply(bones, def.BoneKeys, inst, pose)
			end

			if def.Bones then def.Bones(bones, inst, pose) end
		end

		hit_pose.ApplyBones(pose.hits, bones, pose)

		if pose.leg_block < 0.999 then
			if pose.leg_block > 0 then
				for _, name in ipairs(aim_pose.Bones) do
					aim_pose.CopyMatrix(leg_before[name], bones[name])
				end
			end

			self:UpdateLegs(pose.Owner, pose, dt, bones)

			if pose.leg_block > 0 then
				for _, name in ipairs(aim_pose.Bones) do
					aim_pose.BlendMatrix(bones[name], leg_before[name], bones[name], 1 - pose.leg_block)
				end
			end
		else
			-- the ground it knew is from before the flip, it starts over where the body comes down
			self.leg_ready = false
			self.pelvis_rise = 0
		end

		local seat_weight = animations.GetWeight(pose, "seat")

		if seat_weight > 0.001 then self:ApplySeat(pose, bones, seat_weight) end

		for _, name in ipairs(aim_pose.Bones) do
			if biped.HasBone(rig, name) then
				biped.WriteBone(rig, name, bones[name])
			end
		end

		local turn = right and right.weapon:GetHandTurn()

		for name in pairs(biped.SourceBones) do
			local matrix = bones[name]

			if name == "hand_r" or name == "hand_l" then
				local is_right = name == "hand_r"

				if weapon then
					local follow = (right or left) and aim_pose.GetFollowGripMatrix(matrix, is_right, turn) or matrix
					aim_pose.CopyMatrix(self.grip_follow, follow)
					local gripped = aim_pose.GetGripMatrix(
						matrix,
						aim_pose.GetGripAim(
							pose,
							aim_pose.GetHoldAim(pose, aim_pose.GetAim(pose, pose.hold_aim)),
							is_right and 1 or -1
						)
					)
					-- a weapon that is carried goes where the hand has it
					local aimed = (is_right and carry_r or not is_right and carry_l) and hold * (1 - carry) or hold

					if aimed < 0.999 then
						aim_pose.BlendMatrix(self.grip_blend, self.grip_follow, gripped, aimed)
						gripped = self.grip_blend
					end

					matrix = gripped
				elseif right or left then
					matrix = aim_pose.GetFollowGripMatrix(matrix, is_right, turn)
				end

				-- a shield is turned as the hand is, not as the weapon in the other one is aimed
				if not is_right and shield > 0.001 then
					aim_pose.CopyMatrix(self.grip_follow, matrix)
					aim_pose.BlendMatrix(
						self.grip_blend,
						self.grip_follow,
						aim_pose.GetFollowGripMatrix(bones[name], false),
						shield
					)
					matrix = self.grip_blend
				end
			end

			aim_pose.CopyMatrix(armature_bone, matrix)
			armature_bone.m30 = armature_bone.m30 * scale
			armature_bone.m31 = armature_bone.m31 * scale
			armature_bone.m32 = armature_bone.m32 * scale
			armature:SetBone(name, armature_bone, "model")
		end

		-- reading the pure animation above left the skin matrices without the overrides, and the skin is read after every update
		rig:Compute()
	end
end

function META:BuildLimbs(ragdoll)
	local definition = self.LegRig
	local sole_bones = {}

	for i, chain in ipairs(definition.Legs) do
		sole_bones[i] = chain[3] or chain[2]
	end

	local soles = leg_pose.GetSoles(ragdoll, sole_bones)
	local limbs = {}
	self.limb_feet, self.limb_samples, self.limb_soles = {}, {}, {}
	self.leg_shift, self.leg_ground, self.leg_normals, self.steps, self.limb_targets = {}, {}, {}, {}, {}

	for i, chain in ipairs(definition.Legs) do
		local virtual = chain[3] == nil

		if soles[i] or not virtual then
			local n = #limbs + 1
			limbs[n] = leg_pose.NewLimb(chain[1], chain[2], chain[3])
			self.limb_feet[n] = limbs[n].foot
			self.limb_samples[n] = not virtual and soles[i]
			self.limb_soles[n] = virtual and soles[i]
			self.leg_shift[n] = 0
			self.leg_ground[n] = 0
			self.leg_normals[n] = Vec3(0, 1, 0)
			self.limb_targets[n] = {x = 0, y = 0, z = 0}
			self.steps[n] = {
				height = 0,
				floor = math.huge,
				peak = 0,
				speed = 0,
				lifted = false,
				descending = false,
			}
		end
	end

	self.leg_scale = definition.Scale or 1
	self.leg_ready = false
	self.limbs = limbs
end

function META:UpdateCreatureLimbs(rig, pose, dt)
	local definition = self.LegRig
	local limbs = self.limbs
	local bones = self.bones
	local root = definition.Root

	if not limbs then
		if not self.limbs_loading then
			self.limbs_loading = true

			model_loader.LoadModel(self.Owner.model.ModelPath, function(data)
				self:BuildLimbs(data.physics.ragdoll)
			end)
		end

		return
	end

	rig:ClearBone(root)

	for _, limb in ipairs(limbs) do
		for _, name in ipairs(limb.bones) do
			rig:ClearBone(name)
		end
	end

	-- there is no ground for the feet to find
	if self.character.health:IsDead() or is_upside_down(pose) then return end

	bones[root] = rig:GetBone(root)

	for _, limb in ipairs(limbs) do
		for _, name in ipairs(limb.bones) do
			bones[name] = rig:GetBone(name)
		end
	end

	self:UpdateGroundSink(self.character, pose, dt)
	local body_scale = self:GetBodyScale()
	bones[root].m31 = bones[root].m31 - self.ground_sink / body_scale

	for i, limb in ipairs(limbs) do
		for _, name in ipairs(limb.bones) do
			bones[name].m31 = bones[name].m31 - self.ground_sink / body_scale
		end

		local sole = self.limb_soles[i]

		if sole then
			local lower = bones[limb.calf]
			local virtual = limb.virtual_matrix
			aim_pose.CopyMatrix(virtual, lower)
			virtual:SetTranslation(lower:TransformVectorUnpacked(sole.x, sole.y, sole.z))
			bones[limb.foot] = virtual
		end
	end

	local scale = self.leg_scale
	local owner_scale = character_scale.Get(pose.Owner)
	local plane = self:UpdateFeet(pose.Owner, pose, dt, bones, self.limb_feet, self.limb_samples)
	local body_shift = math.clamp((self.pelvis_ground - plane) / owner_scale, -LEG_DROP * scale, LEG_RISE * scale)

	for i, limb in ipairs(limbs) do
		local tip = bones[limb.foot]
		local target = self.limb_targets[i]
		target.x, target.y, target.z = tip.m30, tip.m31 + self.leg_shift[i] / owner_scale, tip.m32
	end

	bones[root].m31 = bones[root].m31 + body_shift

	for _, limb in ipairs(limbs) do
		for _, name in ipairs(limb.chain) do
			bones[name].m31 = bones[name].m31 + body_shift
		end
	end

	for i, limb in ipairs(limbs) do
		local target = self.limb_targets[i]
		leg_pose.SolveLimb(bones, limb, target.x, target.y, target.z, self.leg_normals[i])
	end

	rig:SetBone(root, bones[root], "model")

	for _, limb in ipairs(limbs) do
		for _, name in ipairs(limb.bones) do
			rig:SetBone(name, bones[name], "model")
		end
	end

	rig:Compute()
end

function META:UpdateCreatureLegs(rig, pose, dt)
	local bones = self.bones
	local outfit_bones = self.Owner.bone_pose

	for _, name in ipairs(aim_pose.Bones) do
		biped.ClearBone(rig, name, outfit_bones)
	end

	if self.character.health:IsDead() then return end

	biped.ReadBones(rig, bones, self.read_bones)
	self:UpdateGroundSink(self.character, pose, dt)
	local body_scale = self:GetBodyScale()

	for _, name in ipairs(aim_pose.Bones) do
		bones[name].m31 = bones[name].m31 - self.ground_sink / body_scale
	end

	for i = 1, #pose.anims do
		local inst = pose.anims[i]

		if inst.def.Bones then inst.def.Bones(bones, inst, pose) end
	end

	hit_pose.ApplyBones(pose.hits, bones, pose, true)

	if pose.legs then self:UpdateLegs(pose.Owner, pose, dt, bones) end

	for _, name in ipairs(aim_pose.Bones) do
		if biped.HasBone(rig, name) then biped.WriteBone(rig, name, bones[name]) end
	end

	rig:Compute()
end

-- puts the host's armature where the rig's bones are
local function copy_to_armature(rig, host, model_scale)
	local scale = character_scale.Get(host) * model_scale

	for name in pairs(biped.SourceBones) do
		if biped.HasBone(rig, name) then
			aim_pose.CopyMatrix(armature_bone, biped.GetBone(rig, name))
			armature_bone.m30 = armature_bone.m30 * scale
			armature_bone.m31 = armature_bone.m31 * scale
			armature_bone.m32 = armature_bone.m32 * scale
			host.armature:SetBone(name, armature_bone, "model")
		end
	end
end

local REST_YAW = Matrix44():Identity():Rotate(math.rad(REST_YAW_DEGREES), 0, 1, 0)

-- a Source model's bind pose faces a quarter turn away from the way its animations face, so a character put at
-- rest would turn on the spot. Its root bones are turned to have it face the way it did
function face_bind_pose_forward(rig)
	local skeleton = rig.skeleton

	for i = 1, skeleton.BoneCount do
		if skeleton.parents[i - 1] < 0 then
			local name = skeleton.BoneNames[i]
			rig:SetBone(name, rig:GetBone(name):GetMultiplied(REST_YAW), "model")
		end
	end
end

-- a model that is loaded again while it is worn goes on as the one before it: with the clips that are looked for in it next, or turned
-- the way it is at rest
function META:OnAnimatorBound(rig)
	if self.Profile == "gmod_player" then self:AddDonorClips(rig.skeleton) end

	stage_pose.OnBound(self, self.Owner.animator, rig)

	if self.Owner.animator:IsRest() then
		self.face_rest_forward = nil
		rig:Compute()
		face_bind_pose_forward(rig)
	end
end

-- what it plays, how fast and where the eyes look is what the character is doing and not something that was set:
-- none of it is written to the prefab the model is in
function META:OnUpdate(dt)
	prefab.Suppress()
	self:Drive(dt)
	prefab.Unsuppress()
end

-- the eyes of a person look where the character aims, those of an npc at who it has to do with or at whoever is
-- near and in front of it
function META:UpdateLook(rig, pose)
	local character = self.character
	local eyes = self.Owner.eyes
	local agent = character.ai_controller
	local stage = pose:GetStage()

	if stage and type(stage.Look) == "function" then
		eyes:SetLookTarget(stage.Look())
		return
	end

	if agent then
		local entity, point

		if character.choreography then
			entity, point = character.choreography:GetLook()
		end

		eyes:SetLookTarget(point)
		eyes:SetLookEntity(entity or agent.focus)
		return
	end

	local head = biped.GetNearestBone(rig, "head", self.look_head)
	local scale = character_scale.Get(character)
	local look = LOOK_HEAD
	look.x, look.y, look.z = head.m30 * scale, head.m31 * scale, head.m32 * scale
	Quat.SetVecMul(look, character.transform:GetRotation(), look)
	local position = character.transform:GetPosition()
	local forward = Quat.SetForwardAxis(LOOK_FORWARD, pose.aim_rotation)
	eyes:SetLookTarget(
		Vec3(
			position.x + look.x + forward.x * EYE_LOOK_DISTANCE,
			position.y + look.y + forward.y * EYE_LOOK_DISTANCE,
			position.z + look.z + forward.z * EYE_LOOK_DISTANCE
		)
	)
end

-- see stage_pose.lua
function META:TurnToLook(rig, pose, look)
	if type(look) ~= "function" then return end

	stage_pose.TurnHead(self, rig, look())

	if self.Owner.eyes then self:UpdateLook(rig, pose) end
end

function META:Drive(dt)
	local owner = self.Owner
	local animator = owner.animator
	local rig = animator and animator:GetRig()

	if not rig or dt <= 0 then return end

	if not self.character then
		self.character = find_ancestor(owner, "character_pose")

		if not self.character then return end

		self.character.character_pose.driver = self
	end

	local pose = self.character.character_pose
	local ragdoll = self.character.ragdoll
	local host = self.Mirror and find_ancestor(owner, "armature")
	-- at rest the rig is left in its bind pose: nothing plays, aims or solves, and the armature follows the rig
	local rest = pose.rest and
		not (
			ragdoll and
			(
				ragdoll.Limp or
				ragdoll.knockout_state or
				ragdoll.getup or
				ragdoll:HasLimp()
			)
		)
		or
		false

	if rest ~= animator:IsRest() then
		animator:SetRest(rest)

		if rest then
			rig:ClearBones()
			self.stage_turned, self.stage_adjusted = nil, nil
			-- once the rig is in its bind pose, which it is not before the animator has let go of it
			self.face_rest_forward = true

			-- the bones an outfit sizes, moves and turns stay as it has them
			if animator.Owner.bone_pose then animator.Owner.bone_pose:Reapply() end
		end
	end

	local stage = pose:GetStage()
	local look = stage and stage.Look

	if owner.eyes then
		owner.eyes:SetRest(rest and type(look) ~= "function" or look == "ahead")
		owner.eyes:SetHeldOpen(rest or stage_pose.IsHeld(stage))
	end

	if rest then
		stage_pose.Drive(self, animator, rig, stage, dt)
		stage_pose.Unturn(self, rig)

		if self.face_rest_forward and not animator.clip then
			self.face_rest_forward = nil
			rig:Compute()
			face_bind_pose_forward(rig)
		end

		stage_pose.Adjust(self, rig, stage)
		self:TurnToLook(rig, pose, look)

		if host then copy_to_armature(rig, host, owner.transform:GetScale().y) end

		return
	end

	if ragdoll then ragdoll:UpdateGetup(rig) end

	-- the knockout pose starts from what is drawn, so it is the one to clear the rig then
	if ragdoll and ragdoll.driven_rig and not ragdoll:IsKnockoutPosed() then
		ragdoll:ClearRig()
	end

	if ragdoll and ragdoll.knockout_state and not ragdoll:IsKnockoutPosed() then
		ragdoll:ClearKnockout(rig, animator)
		animator:Refresh()
	end

	local knocked_out = ragdoll and ragdoll:IsKnockoutPosed()

	if knocked_out then
		ragdoll:DriveKnockout(rig, animator, dt)
		animator:Refresh()

		if host then copy_to_armature(rig, host, owner.transform:GetScale().y) end
	end

	if owner.eyes then
		owner.eyes:SetStill(ragdoll ~= nil and ragdoll.Limp or false)
	end

	local is_staged = not knocked_out and
		not (
			ragdoll and
			ragdoll.Limp
		)
		and
		self.Profile == "gmod_player" and
		stage_pose.Drive(
			self,
			animator,
			rig,
			stage,
			dt,
			function(dt)
				self:UpdatePlayer(animator, pose, dt)

				if host then self:MirrorBones(rig, host.armature, pose, dt) end
			end
		)

	if is_staged then
		stage_pose.Adjust(self, rig, stage)
		self:TurnToLook(rig, pose, look)

		if host then copy_to_armature(rig, host, owner.transform:GetScale().y) end

		return
	end

	if not knocked_out and not (ragdoll and ragdoll.Limp) then
		if self.Profile == "gmod_player" then
			self:AddDonorClips(animator.skeleton)
			self:UpdatePlayer(animator, pose, dt)
			self:UpdateLook(rig, pose)
		else
			self:UpdateCreature(animator, animator.skeleton, pose, dt)

			if self.LegIK and not host then self:UpdateCreatureLegs(rig, pose, dt) end

			if self.LegRig.Root then self:UpdateCreatureLimbs(rig, pose, dt) end
		end
	end

	if host then
		local points = host.attachment_points

		if points and points.Profile ~= self.SocketProfile then
			points:SetProfile(self.SocketProfile)
		end

		if not knocked_out then
			self:UpdateGroundSink(self.character, pose, dt)
			self:MirrorBones(rig, host.armature, pose, dt)
			self:TurnToLook(rig, pose, look)
		end
	end

	if ragdoll and ragdoll:HasLimp() then
		ragdoll:DriveRig(rig, host and host.armature)
		animator:Refresh()
	end

	if ragdoll and ragdoll.getup then
		ragdoll:ApplyGetup(dt)

		if host then copy_to_armature(rig, host, owner.transform:GetScale().y) end

		animator:Refresh()
	end
end

return META:Register()
