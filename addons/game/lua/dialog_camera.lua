local event = import("goluwa/event.lua")
local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local camera_modes = import("lua/camera_modes.lua")
local camera_shots = import("lua/camera_shots.lua")
local character_scale = import("lua/character_scale.lua")
local dialog = import("lua/dialog.lua")
local look = RENDER_3D and import("goluwa/render3d/post/look.lua")
local dialog_camera = {Priority = 80}
local NEAR_Z = 0.05
local MAX_DT = 0.05
local BLOCK_RADIUS = 0.12
local BLOCK_OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = true}
local FACE_FOLLOW = 6
local FOCUS_FOLLOW = 10
local DOF_FADE_IN = 1.2
local DOF_FADE_OUT = 0.6
local DOF_MAX_RADIUS = 28
local DOF_APERTURE = 4
local DOF_CLOSED = 1 / 22
local DOF_OPEN = 1 / DOF_APERTURE
local shot = {serial = -1, time = 0}
local look_point = Vec3()
local look_rotation = Quat(0, 0, 0, 1)
local focus_distance = 1.5
local fade = 0
local last_params

local function is_static_geometry(entity)
	local body = entity.rigid_body
	return body ~= nil and body:IsStatic()
end

local function hash(seed, index)
	local value = math.sin(seed * 12.9898 + index * 78.233) * 43758.5453
	return value - math.floor(value)
end

local function get_seed(text)
	local seed = 0

	for i = 1, #text do
		seed = (seed * 31 + text:byte(i)) % 100003
	end

	return seed + dialog.GetState().shot * 7.31
end

local function choose_shot(speaker, listener)
	local state = dialog.GetState()
	local seed = get_seed(state.text or "")
	local scale = character_scale.Get(speaker)
	local speaker_face = camera_shots.GetFace(speaker)
	local listener_face = camera_shots.GetFace(listener)
	local between = speaker_face - listener_face
	between.y = 0

	if between:GetLength() < 0.01 then between:Set(0, 0, 1) end

	between = between:GetNormalized()
	local right = Vec3(-between.z, 0, between.x)
	local side = hash(seed, 1) > 0.5 and 1 or -1
	local position

	if hash(seed, 2) < 0.5 or speaker == listener then
		position = speaker_face - between * (
				0.9 + hash(seed, 3) * 0.5
			) * scale + right * side * (
				0.12 + hash(seed, 4) * 0.3
			) * scale
		shot.fov = math.rad(14 + hash(seed, 5) * 10)
	else
		position = listener_face - between * (
				0.35 + hash(seed, 3) * 0.2
			) * scale + right * side * (
				0.22 + hash(seed, 4) * 0.18
			) * scale
		shot.fov = math.rad(18 + hash(seed, 5) * 10)
	end

	position.y = position.y + (hash(seed, 6) - 0.4) * 0.16 * scale
	local to_camera = position - speaker_face
	local distance = to_camera:GetLength()
	local hit = physics.Sweep(
		speaker_face,
		to_camera,
		BLOCK_RADIUS * scale,
		speaker,
		is_static_geometry,
		BLOCK_OPTIONS
	)

	if hit then
		position = speaker_face + to_camera:GetNormalized() * math.max(hit.distance - 0.05, 0.3 * scale)
	end

	shot.position = position
	shot.drift = right * (hash(seed, 7) - 0.5) * 0.05 * scale
	shot.push = (hash(seed, 8) - 0.35) * 0.04 * scale
	shot.time = 0
	shot.snap = true
	look_point:CopyFrom(speaker_face)
end

function dialog_camera.IsEnabled()
	return dialog.IsActive()
end

function dialog_camera.IsFirstPerson()
	return false
end

function dialog_camera.IsHudHidden()
	return true
end

function dialog_camera.Disable() end

function dialog_camera.AddMouse(delta)
	return true
end

function dialog_camera.ApplyMovement(player_input, dt, attacking) end

function dialog_camera.AdjustCommand(cmd) end

function dialog_camera.AttackTarget(holder, target) end

function dialog_camera.Update(owner, eye, view_offset, aim, aim_fov, velocity, dt)
	dt = math.min(dt, MAX_DT)
	local state = dialog.GetState()
	local listener = state.speaker == state.npc and state.user or state.npc
	local speaker = state.speaker or state.npc

	if shot.serial ~= state.shot then
		shot.serial = state.shot
		choose_shot(speaker, listener)
	end

	shot.time = shot.time + dt
	local face = camera_shots.GetFace(speaker)
	look_point = look_point + (face - look_point) * math.min(dt * FACE_FOLLOW, 1)
	local to_face = shot.position - face
	local position = shot.position + shot.drift * shot.time - to_face:GetNormalized() * shot.push * shot.time
	local direction = (look_point - position):GetNormalized()
	look_rotation:Identity():RotateYaw(math.atan2(-direction.x, -direction.z)):RotatePitch(math.asin(math.clamp(direction.y, -1, 1)))
	focus_distance = shot.snap and
		(
			face - position
		):GetLength() or
		focus_distance + (
			(
				face - position
			):GetLength() - focus_distance
		) * math.min(dt * FOCUS_FOLLOW, 1)
	shot.snap = false
	return position, look_rotation, shot.fov, NEAR_Z
end

if look then
	local previous
	local steps = {}
	local mix = -1
	look.Register(
		"Soap opera",
		{
			{"dof", scale = 1, aperture = DOF_APERTURE, max = DOF_MAX_RADIUS},
			{"gain", stops = 0.45},
			{"softness", horizontal = 1.1, vertical = 1.1},
			{"saturation", amount = 0.22},
			{"curve", brightness = 0.12, contrast = -0.22, warmth = 0.3},
			{"bleed", distance = 4, lag = false},
			{"interlace", lines = 576},
		}
	)

	local function set_mix(value)
		if value == mix then return end

		mix = value

		for _, step in ipairs(steps) do
			if step.filter ~= "dof" then look.SetMix(step, value) end
		end
	end

	event.AddListener("Update", "dialog_camera_dof", function(dt)
		local target = dialog.IsActive() and 1 or 0
		local step = dt / (target > fade and DOF_FADE_IN or DOF_FADE_OUT)
		fade = fade + math.clamp(target - fade, -step, step)

		if fade <= 0 then
			if previous then
				look.Override("dof", nil)
				look.Apply(previous)
				look.SetAutosave(true)
				previous = nil
				steps = {}
				last_params = nil
			end

			return
		end

		local eased = fade * fade * (3 - 2 * fade)
		local aperture = math.floor(1 / math.lerp(eased, DOF_CLOSED, DOF_OPEN) * 20 + 0.5) / 20
		local distance = math.floor(math.clamp(focus_distance, 0.3, 100) * 100 + 0.5) / 100
		local key = aperture .. ":" .. distance

		if not previous then
			previous = look.GetConfig()
			look.SetAutosave(false)
			look.Override("dof", {aperture = DOF_CLOSED ^ -1, distance = distance})
			look.Load("Soap opera")
			steps = look.GetSteps()
			mix = -1
			set_mix(0)
		end

		set_mix(math.floor(eased * 50 + 0.5) / 50)

		if key == last_params then return end

		last_params = key
		look.Override("dof", {aperture = aperture, distance = distance})
	end)
end

camera_modes.Register(dialog_camera)
return dialog_camera
