local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local biped = import("lua/biped.lua")
-- how a character is held for whoever looks at it in an editor instead of being animated (character_pose:SetStage). Only here, nothing of it is
-- saved or sent. A stage is a table, which can be changed while it is on:
--	Pose		"live" as the game has it, "still" as it was when that began, "rest" for the pose the model was made in, or "clip"
--	Clip		the name of the animation for that, which goes on in place
--	Playing, Speed, Cycle	whether it goes on, how fast, and where in it it is from 0 to 1, which is written here while it does
--	Adjust		nil or how bones are turned on top of that, by name, each a Quat in the space of the bone. Not for "live"
--	Look		nil for what the eyes do in the game, "ahead", or a function that returns the point in the world that the head and the eyes turn to
local stage_pose = {}
local MOST_YAW, MOST_PITCH = math.rad(75), math.rad(40)
-- how much of the turn is in the neck
local NECK = 0.4
-- a body that has other bones is posed for some frames until its feet are on the ground
local SETTLE_FRAMES = 12

local function read_matrix(d, o)
	local m = Matrix44()
	m.m03, m.m13, m.m23, m.m33 = 0, 0, 0, 1
	m.m00, m.m10, m.m20, m.m30 = d[o], d[o + 1], d[o + 2], d[o + 3]
	m.m01, m.m11, m.m21, m.m31 = d[o + 4], d[o + 5], d[o + 6], d[o + 7]
	m.m02, m.m12, m.m22, m.m32 = d[o + 8], d[o + 9], d[o + 10], d[o + 11]
	return m
end

-- the bones that were put somewhere over the animation, by name
local function read_bones(rig)
	local out = {bones = {}, bind = rig.skeleton.InverseBind, count = rig.skeleton.BoneCount}
	local overrides = rig.overrides

	for i, name in ipairs(rig.skeleton.BoneNames) do
		if overrides.model_set[i - 1] ~= 0 then
			out.bones[name] = read_matrix(overrides.model_data, (i - 1) * 12)
		end
	end

	return out
end

local function write_bones(rig, held)
	for name, matrix in pairs(held.bones) do
		if rig.bone_indices[name:lower()] then rig:SetBone(name, matrix, "model") end
	end
end

local function has_same_bind(held, skeleton)
	if held.count ~= skeleton.BoneCount then return false end

	for i = 0, held.count * 12 - 1 do
		if math.abs(held.bind[i] - skeleton.InverseBind[i]) > 1e-4 then return false end
	end

	return true
end

function stage_pose.IsHeld(stage)
	return stage ~= nil and (stage.Pose == "still" or stage.Pose == "clip")
end

function stage_pose.IsRest(stage)
	return stage ~= nil and stage.Pose == "rest"
end

-- the model was made again. driver is the source_pose of it
function stage_pose.OnBound(driver, animator, rig)
	local still = driver.stage_still

	if not still then return end

	animator:SetTime(still.time)
	write_bones(rig, still.held)
	still.rig = rig

	if not has_same_bind(still.held, rig.skeleton) then
		still.frames = SETTLE_FRAMES
	end
end

-- pose_live(dt) poses it as the game would. Returns whether it is posed by this, so that nothing else is to
function stage_pose.Drive(driver, animator, rig, stage, dt, pose_live)
	local mode = stage and stage.Pose or "live"

	if driver.stage_adjusted then
		stage_pose.Unturn(driver, rig)
		stage_pose.Unadjust(driver, rig)
	end

	if mode ~= "still" and driver.stage_still then
		driver.stage_still = nil
		animator:SetPlaying(true)
	end

	if mode ~= "clip" and driver.stage_clip then
		driver.stage_clip = nil
		-- it is chosen again
		driver.sequence = nil
		animator:SetLoop(true)
		animator:SetPlaying(true)
	end

	if mode == "still" then
		local still = driver.stage_still

		if not still then
			-- the head can be turned already, which is not a part of what is held
			stage_pose.Unturn(driver, rig)
			still = {time = animator:GetTime(), held = read_bones(rig), rig = rig}
			driver.stage_still = still
			animator:SetPlaying(false)
			-- with nothing of the one before, which would go on without being moved
			animator.fade = nil
		elseif still.frames then
			pose_live(dt)
			animator:SetPlaying(false)
			animator:SetTime(still.time)
			still.frames = still.frames - 1

			if still.frames == 0 then
				still.frames = nil
				still.held = read_bones(rig)
			end
		else
			stage_pose.Unturn(driver, rig)
		end

		return true
	elseif mode == "clip" then
		local clip = animator.skeleton.ClipsByName[stage.Clip]

		if not clip then return false end

		if driver.stage_clip ~= stage.Clip or driver.stage_rig ~= rig then
			driver.stage_clip, driver.stage_rig = stage.Clip, rig
			driver:ReleaseClip(animator)
			animator:SetLayer(nil)
			animator:SetGrip(nil)
			animator:SetGestures(nil)
			rig:ClearBones()
			driver.stage_turned = nil

			if driver.Owner.bone_pose then driver.Owner.bone_pose:Reapply() end

			animator:SetLoop(true)
			animator:SetSequence(stage.Clip)
			animator:SetTime((stage.Cycle or 0) * clip.Duration)
			-- straight ahead, for one that has a way it goes
			animator:SetPoseParameterByName("move_x", 1)
			animator:SetPoseParameterByName("move_y", 0)
		end

		stage_pose.Unturn(driver, rig)
		animator:SetSpeed(stage.Speed or 1)

		if stage.Playing then
			if not animator.Playing then animator:SetPlaying(true) end

			if clip.Duration > 0 and animator:GetClip() == clip then
				stage.Cycle = animator:GetTime() / clip.Duration % 1
			end
		else
			if animator.Playing then animator:SetPlaying(false) end

			local time = math.min(stage.Cycle or 0, 0.9999) * clip.Duration

			if animator:GetTime() ~= time then animator:SetTime(time) end
		end

		return true
	end

	return false
end

-- takes back what TurnHead did
function stage_pose.Unturn(driver, rig)
	local turned = driver.stage_turned
	driver.stage_turned = nil

	if not turned or turned.rig ~= rig then return end

	for _, name in ipairs{"neck", "head"} do
		if biped.HasBone(rig, name) then
			biped.ClearBone(rig, name, driver.Owner.bone_pose)
			local source = biped.GetBoneName(rig, name)

			if turned.bones[source] then
				rig:SetBone(source, turned.bones[source], "model")
			end
		end
	end
end

-- a matrix turned around a place
local function turn(matrix, rotation, x, y, z)
	local out = matrix:GetMultiplied(Matrix44():Identity():SetRotation(rotation), Matrix44())
	local at = rotation:VecMul(Vec3(matrix.m30 - x, matrix.m31 - y, matrix.m32 - z))
	out.m30, out.m31, out.m32 = at.x + x, at.y + y, at.z + z
	return out
end

-- takes back what Adjust did
function stage_pose.Unadjust(driver, rig)
	local adjusted = driver.stage_adjusted
	driver.stage_adjusted = nil

	if not adjusted or adjusted.rig ~= rig then return end

	for name, was in pairs(adjusted.bones) do
		rig:ClearBone(name)

		if was.from_parent then rig:SetBone(name, was.from_parent, "local") end

		if was.model then rig:SetBone(name, was.model, "model") end
	end
end

-- turns bones on top of how they are posed, with what is on them. After what poses the rig, and before the head is turned
function stage_pose.Adjust(driver, rig, stage)
	local turns = stage and stage.Pose ~= "live" and stage.Adjust

	if not turns or not next(turns) then return end

	local skeleton, overrides = rig.skeleton, rig.overrides
	local parents = skeleton.parents
	-- by the index of the bone: how far it is turned in the model, and where it was and is
	local turned, from, to = {}, {}, {}
	local placed = {}

	for i, name in ipairs(skeleton.BoneNames) do
		local index = i - 1
		local parent = parents[index]
		local whole, own = turned[parent], turns[name]

		if whole or own then
			local matrix = rig:GetBone(name)
			local x, y, z = matrix.m30, matrix.m31, matrix.m32
			local at = Vec3(x, y, z)

			if whole then at = to[parent] + whole:VecMul(at - from[parent]) end

			if own then
				local rotation = matrix:GetRotation()
				local part = rotation * own * rotation:GetConjugated()
				whole = whole and whole * part or part
			end

			turned[index], from[index], to[index] = whole, Vec3(x, y, z), at

			-- the others follow the bone they are on by themselves
			if own or overrides.model_set[index] ~= 0 then
				matrix = turn(matrix, whole, x, y, z)
				matrix.m30, matrix.m31, matrix.m32 = at.x, at.y, at.z
				placed[name] = matrix
			end
		end
	end

	local was = {}

	for name, matrix in pairs(placed) do
		local index = rig.bone_indices[name:lower()]
		was[name] = {
			from_parent = overrides.local_set[index] ~= 0 and
				read_matrix(overrides.local_data, index * 12) or
				nil,
			model = overrides.model_set[index] ~= 0 and
				read_matrix(overrides.model_data, index * 12) or
				nil,
		}
		rig:SetBone(name, matrix, "model")
	end

	driver.stage_adjusted = {rig = rig, bones = was}
	rig:Compute()
end

local function get_yaw_pitch(x, y, z)
	return math.atan2(-x, -z), math.atan2(y, math.sqrt(x * x + z * z))
end

-- turns the head and the neck so that the face is to a point in the world, as far as they go. After everything else has posed the rig
function stage_pose.TurnHead(driver, rig, point)
	local eyes = rig.skeleton.Eyes and rig.skeleton.Eyes[1]

	if not (eyes and biped.HasBone(rig, "head")) then return end

	local overrides = rig.overrides
	local turned = {rig = rig, bones = {}}

	for _, name in ipairs{"neck", "head"} do
		local source = biped.HasBone(rig, name) and biped.GetBoneName(rig, name)

		if source and overrides.model_set[rig.bone_indices[source:lower()]] ~= 0 then
			turned.bones[source] = rig:GetBone(source)
		end
	end

	local head = biped.GetBoneName(rig, "head")
	local head_matrix = rig:GetBone(head)
	local m, o, f = rig.matrices, rig.skeleton.parents[rig.bone_indices[eyes.name]] * 12, eyes.forward
	local yaw, pitch = get_yaw_pitch(
		m[o] * f[1] + m[o + 1] * f[2] + m[o + 2] * f[3],
		m[o + 4] * f[1] + m[o + 5] * f[2] + m[o + 6] * f[3],
		m[o + 8] * f[1] + m[o + 9] * f[2] + m[o + 10] * f[3]
	)
	local ex, ey, ez = rig:GetBonePosition(eyes.name)
	local x, y, z = driver.Owner.transform:GetWorldMatrixInverse():TransformVectorUnpacked(point.x, point.y, point.z)
	local to_yaw, to_pitch = get_yaw_pitch(x - ex, y - ey, z - ez)
	local by_yaw = math.clamp((to_yaw - yaw + math.pi) % (math.pi * 2) - math.pi, -MOST_YAW, MOST_YAW)
	local by_pitch = math.clamp(to_pitch - pitch, -MOST_PITCH, MOST_PITCH)

	local function get_turn(share)
		local to = yaw + by_yaw * share
		-- up around what is to the right of where it looks then
		return QuatFromAxis(by_pitch * share, Vec3(math.cos(to), 0, -math.sin(to))) * QuatFromAxis(by_yaw * share, Vec3(0, 1, 0))
	end

	local whole = get_turn(1)

	if biped.HasBone(rig, "neck") then
		local neck = biped.GetBoneName(rig, "neck")
		local neck_matrix = rig:GetBone(neck)
		local part = get_turn(NECK)
		local at = part:VecMul(
			Vec3(
				head_matrix.m30 - neck_matrix.m30,
				head_matrix.m31 - neck_matrix.m31,
				head_matrix.m32 - neck_matrix.m32
			)
		)
		rig:SetBone(
			neck,
			turn(neck_matrix, part, neck_matrix.m30, neck_matrix.m31, neck_matrix.m32),
			"model"
		)
		local placed = turn(head_matrix, whole, head_matrix.m30, head_matrix.m31, head_matrix.m32)
		placed.m30, placed.m31, placed.m32 = neck_matrix.m30 + at.x, neck_matrix.m31 + at.y, neck_matrix.m32 + at.z
		rig:SetBone(head, placed, "model")
	else
		rig:SetBone(
			head,
			turn(head_matrix, whole, head_matrix.m30, head_matrix.m31, head_matrix.m32),
			"model"
		)
	end

	driver.stage_turned = turned
	rig:Compute()
end

return stage_pose
