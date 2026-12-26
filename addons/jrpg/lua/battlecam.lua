local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local pvars = import("goluwa/cli/pvars.lua")
local targeting = import("lua/targeting.lua")
local actors = import("lua/actors.lua")
local camera_modes = import("lua/camera_modes.lua")
local camera_shots = import("lua/camera_shots.lua")
local character_scale = import("lua/character_scale.lua")
local movesets = import("lua/movesets.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local event = import("goluwa/event.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local usable = import("lua/components/usable.lua")
local inventory_menu = import("lua/inventory_menu.lua")
local raycast = RENDER_3D and import("goluwa/render3d/core/raycast.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local U = import("goluwa/static_world/units.lua").meters
local UP = orientation.UP_VECTOR
local FORWARD = orientation.FORWARD_VECTOR
local RIGHT = orientation.RIGHT_VECTOR
local MAX_DT = 0.1
local CAM_SPEED = 6
local ROOM_SIZE = 200 * U
local MIN_DISTANCE = 60 * U
local START_DISTANCE = 175 * U
local TARGET_SIZE = 150 * U
local FOLLOW_NEAR = 100 * U
local FOLLOW_FAR = 300 * U
local TARGET_BASE_PITCH = 0.3
local TARGET_PITCH_LIMIT = 1
local TARGET_DEADZONE = math.rad(35)
local TRACE_MARGIN = 10 * U
local CHEST = 40 * U
local MAX_ORBIT_PITCH = 1.2
local FREE_FOV = math.rad(60)
local FREE_PITCH = math.rad(15)
local FREE_PITCH_SPEED = 2
local TARGET_FOV = math.rad(50)
local ZOOM_FOV = math.rad(48)
local ZOOM_NEAR = 150 * U
local ZOOM_FAR = 185 * U
local HEAD_NEAR = 70 * U
local HEAD_FAR = 130 * U
local WALK_AREA = 0.2
local TURN_SPEED = 12
local AIM_LIFT = 0.15
local SHOT_FOLLOW = 8
local SHOT_AIM = 20
-- how far a shot can be left behind by a dash, further and the player runs through the camera
local SHOT_LAG = 0.5
-- how many time constants of the spring a blend takes to look finished
local BLEND_SETTLE = 4.7
local BLEND_DONE = 1e-3
local BLEND_NEAR = 0.05
local battlecam = {}
local enabled = false
pvars.Setup2{
	key = "cl_battlecam",
	default = false,
	category = "Game",
	group = "Battle camera",
	friendly = "battle camera",
	help = "jrpg style camera that trails the player and locks on to bodies, client side only",
	callback = function(value)
		battlecam.SetEnabled(value)
	end,
}
local state = {
	origin = Vec3(),
	rotation = Quat():Identity(),
	fov = FREE_FOV,
	roll = 0,
	initialized = false,
	prev_enabled = false,
	cam_away = nil,
	orbit_yaw = 0,
	target_pitch = 0,
	mouse_x = 0,
	mouse_y = 0,
	walking = false,
	walk_yaw = 0,
	owner = nil,
	look_center = nil,
	use_captured = false,
}
local pivot = Vec3()
local target_point = Vec3()
local shot = {
	move = nil,
	index = 0,
	phase = 0,
	origin = Vec3(),
	look = Vec3(),
	forward = Vec3(),
	right = Vec3(),
}
local blend_shots = pvars.Setup2{
	key = "cl_battlecam_blend_shots",
	default = true,
	category = "Game",
	group = "Battle camera",
	friendly = "blend camera shots",
	help = "the camera swings around the player into the shots of a special attack and back instead of cutting",
}
-- a view as seen from the player: yaw, pitch and log distance of the camera around the pivot, the point it looks at from
-- the pivot, log zoom and roll. A blend adds what is left of the difference to the previous view on top of the new one,
-- so the camera goes around the player and not through them, and keeps its speed when the next shot comes early
local CHANNELS = 8
local blend = {
	active = false,
	shown = false,
	rate = 0,
	view = {},
	last = {},
	speed = {},
	error = {},
	error_speed = {},
}

local function wrap_angle(angle)
	return (angle + math.pi) % (math.pi * 2) - math.pi
end

local function write_view(out, origin, look, fov, roll)
	local offset = origin - pivot
	local distance = math.max(offset:GetLength(), 1e-3)
	out[1] = math.atan2(offset.x, offset.z)
	out[2] = math.asin(math.clamp(offset.y / distance, -1, 1))
	out[3] = math.log(distance)
	out[4] = look.x - pivot.x
	out[5] = look.y - pivot.y
	out[6] = look.z - pivot.z
	out[7] = math.log(math.tan(fov / 2))
	out[8] = roll
end

local function read_view(view)
	local distance = math.exp(view[3])
	local flat = math.cos(view[2]) * distance
	return pivot + Vec3(math.sin(view[1]) * flat, math.sin(view[2]) * distance, math.cos(view[1]) * flat),
	pivot + Vec3(view[4], view[5], view[6]),
	math.atan(math.exp(view[7])) * 2,
	view[8]
end

local function reset_blend()
	blend.active = false
	blend.shown = false
end

-- time is given when the view changed to another shot, 0 cuts
local function update_blend(origin, look, fov, roll, time, dt)
	local view, last, speed = blend.view, blend.last, blend.speed
	local error, error_speed = blend.error, blend.error_speed
	write_view(view, origin, look, fov, roll)

	if time then
		blend.active = time > 0 and blend.shown

		if blend.active then
			blend.rate = BLEND_SETTLE / time

			for i = 1, CHANNELS do
				error[i] = last[i] - view[i]
				error_speed[i] = speed[i]
			end

			error[1] = wrap_angle(error[1])
		else
			render3d.CutCamera()
			blend.shown = false
		end
	end

	if blend.active then
		local rate = blend.rate
		local decay = math.exp(-rate * dt)
		local left = 0

		for i = 1, CHANNELS do
			local push = error_speed[i] + error[i] * rate
			error[i] = (error[i] + push * dt) * decay
			error_speed[i] = (error_speed[i] - push * rate * dt) * decay
			view[i] = view[i] + error[i]
			left = math.max(left, math.abs(error[i]), math.abs(error_speed[i]) / rate)
		end

		blend.active = left > BLEND_DONE
	end

	if dt > 0 then
		for i = 1, CHANNELS do
			local change = view[i] - (last[i] or view[i])

			if i == 1 then change = wrap_angle(change) end

			speed[i] = blend.shown and change / dt or 0
			last[i] = view[i]
		end

		blend.shown = true
	end

	return blend.active
end

local function blocks_camera(entity, owner, target)
	if entity == owner or entity:ContainsParent(owner) then return false end

	if target and (entity == target or entity:ContainsParent(target)) then
		return false
	end

	if entity.weapon then return false end

	local movement = entity.character_movement

	if movement and movement.latch and movement.latch.Grabber == owner then
		return false
	end

	for _, parent in ipairs(entity:GetParentList()) do
		if parent.weapon then return false end

		movement = parent.character_movement

		if movement and movement.latch and movement.latch.Grabber == owner then
			return false
		end
	end

	return true
end

local pending_target

event.AddListener("KeyInput", "battlecam_target", function(key, press)
	if key == "e" and not press then state.use_captured = false end

	if not enabled or not press then return end

	if key == "e" then
		local owner = state.owner

		if
			camera_modes.GetActive() ~= battlecam or
			not owner or
			not owner:IsValid()
			or
			inventory_menu.IsOpen()
		then
			return
		end

		local player_input = owner.player_input

		if
			not player_input.mouse_trapped or
			not player_input:IsReceivingInput()
			or
			owner.health:IsDead() or
			owner.character_movement:IsSeated() or
			owner.character_pose:IsHolding()
		then
			return
		end

		local target = targeting.Get()
		local found = usable.Find(owner)

		if found and (not target or found.Owner == target.Owner) then return end

		pending_target = "enemy"
		state.use_captured = target ~= nil
	elseif key == "insert" or key == "tab" then
		pending_target = "toggle"
	elseif key == "home" or key == "right" then
		pending_target = 1
	elseif key == "pageup" or key == "left" then
		pending_target = -1
	end
end)

event.AddListener("MouseInput", "battlecam_target", function(key, press)
	if enabled and press and key == "button_3" then pending_target = "toggle" end
end)

function battlecam.IsEnabled()
	return enabled
end

function battlecam.SetEnabled(value)
	if enabled and not value then battlecam.Disable() end

	enabled = value
end

function battlecam.IsFirstPerson()
	return false
end

function battlecam.IsHudHidden()
	return shot.move ~= nil
end

function battlecam.Disable()
	state.prev_enabled = false
	shot.move = nil
	reset_blend()
	targeting.Clear()
end

function battlecam.AttackTarget(holder, target)
	if not enabled or holder ~= state.owner then return end

	local body = target.rigid_body

	if body and body ~= targeting.Get() then
		targeting.Set(body)
		state.cam_away = nil
		state.target_pitch = 0
	end
end

function battlecam.AddMouse(delta)
	state.mouse_x = state.mouse_x + delta.x
	state.mouse_y = state.mouse_y + delta.y
end

-- where the camera is without the walls between it and what it looks at
local function trace_camera(origin, from, owner, target)
	local to_origin = origin - from
	local length = to_origin:GetLength()

	if length < 1e-4 then return origin end

	local hit = raycast.CastClosestSolid(from, to_origin / length, length, blocks_camera, owner, target)

	if not hit then return origin end

	return from + to_origin / length * math.max(hit.distance - TRACE_MARGIN * render3d.GetMainCamera():GetScale(), 0)
end

-- returns the time to blend for in the frame the shot changes, and the view of the shot unless it is the battle camera
local function update_shot(owner, dt)
	local pose = owner.character_pose
	local move, phase = movesets.GetActive(pose)
	local index, name = 0, nil

	if move and move.Shots then
		index, name = camera_shots.Sample(move.Shots, phase)
	end

	local time = move and
		move.Shots and
		move.Shots[index] and
		move.Shots[index].Blend or
		camera_shots.BlendTime

	if not blend_shots:Get() then time = 0 end

	if not name or name == camera_shots.Battle then
		if not shot.move then return end

		shot.move = nil
		return time
	end

	local changed = move ~= shot.move or index ~= shot.index or phase < shot.phase
	shot.move, shot.index, shot.phase = move, index, phase

	if changed then
		local victim = movesets.GetVictim(pose)
		local to_victim = (victim and actors.GetCenter(victim) or pose.FocusPoint) - actors.GetCenter(owner)
		to_victim.y = 0
		local forward = to_victim:GetLength() > 1e-3 and
			to_victim:GetNormalized() or
			actors.GetForward(owner)
		shot.forward:CopyFrom(forward)
		shot.right:Set(-forward.z, 0, forward.x)
	end

	local origin, look, fov, roll = camera_shots.Place(move.Shots[index], owner, shot.forward, shot.right)

	if changed then
		shot.origin:CopyFrom(origin)
		shot.look:CopyFrom(look)
	else
		local lag = (shot.origin - origin) * math.exp(-dt * SHOT_FOLLOW)
		local limit = SHOT_LAG * character_scale.Get(owner)
		shot.origin:CopyFrom(origin + lag * math.min(limit / math.max(lag:GetLength(), 1e-4), 1))
		shot.look:CopyFrom(shot.look + (look - shot.look) * (1 - math.exp(-dt * SHOT_AIM)))
	end

	return changed and time or nil, shot.origin, shot.look, fov, roll
end

function battlecam.Update(owner, eye, view_offset, aim, aim_fov, velocity, dt)
	dt = math.min(dt, MAX_DT)
	local scale = render3d.GetMainCamera():GetScale()
	local ROOM_SIZE = ROOM_SIZE * scale
	local MIN_DISTANCE = MIN_DISTANCE * scale
	local START_DISTANCE = START_DISTANCE * scale
	local TARGET_SIZE = TARGET_SIZE * scale
	local FOLLOW_NEAR = FOLLOW_NEAR * scale
	local FOLLOW_FAR = FOLLOW_FAR * scale
	local ZOOM_NEAR = ZOOM_NEAR * scale
	local ZOOM_FAR = ZOOM_FAR * scale
	local HEAD_NEAR = HEAD_NEAR * scale
	local HEAD_FAR = HEAD_FAR * scale
	local TRACE_MARGIN = TRACE_MARGIN * scale
	local CHEST = CHEST * scale
	state.owner = owner
	local feet_y = eye.y - view_offset.y
	local dead = owner.health:IsDead()
	local body_position = dead and owner.ragdoll and owner.ragdoll:GetBodyPosition()

	if body_position then
		pivot:CopyFrom(body_position)
	else
		pivot:Set(eye.x, feet_y + CHEST, eye.z)
	end

	if not state.initialized or not state.prev_enabled then
		reset_blend()
		local back = aim:VecMul(FORWARD)
		back.y = 0
		back = back:GetNormalized()
		state.origin = pivot - back * START_DISTANCE + UP * (START_DISTANCE * 0.3)
		state.rotation = Quat():SetLookDirection((pivot - state.origin):GetNormalized())
		state.fov = FREE_FOV
		state.roll = 0
		state.look_center = nil
		state.initialized = true
		state.prev_enabled = true
		state.mouse_x, state.mouse_y = 0, 0
	end

	local mouse_x, mouse_y = state.mouse_x, state.mouse_y
	state.mouse_x, state.mouse_y = 0, 0
	targeting.Validate(owner, pivot, dt)

	if pending_target then
		if pending_target == "toggle" then
			targeting.Toggle(owner, pivot, state.rotation)
		elseif pending_target == "enemy" then
			targeting.Toggle(owner, pivot, state.rotation, targeting.IsEnemy)
		else
			targeting.Scroll(owner, pivot, state.rotation, pending_target)
		end

		pending_target = nil
		state.cam_away = nil
		state.target_pitch = 0
	end

	-- a dead player is what the camera looks at, whatever it was locked on to
	local target = not dead and targeting.Get() or nil
	local desired = Vec3()
	local look_at = Vec3()
	local target_fov = FREE_FOV
	local origin = state.origin
	local orbiting = false

	if target then
		target_point:CopyFrom(targeting.GetPosition())
		local to_target = target_point - pivot
		local distance = to_target:GetLength()
		local flat = math.sqrt(to_target.x * to_target.x + to_target.z * to_target.z)
		local ideal = flat > 1e-4 and
			Vec3(-to_target.x / flat, 0, -to_target.z / flat) or
			aim:VecMul(FORWARD) * -1
		local away = state.cam_away

		if not away then
			away = ideal:Copy()
			state.cam_away = away
			state.orbit_yaw = 0
		end

		if mouse_x ~= 0 then
			local previous_yaw = math.atan2(away.x, away.z)
			local yaw = Quat():Identity()
			yaw:RotateYaw(-mouse_x)
			away = yaw:VecMul(away)
			state.orbit_yaw = state.orbit_yaw + math.atan2(away.x, away.z) - previous_yaw
		end

		local t = math.clamp((flat - FOLLOW_NEAR) / (FOLLOW_FAR - FOLLOW_NEAR), 0, 1)
		local follow = t * t * (3 - 2 * t) * math.min(dt * CAM_SPEED, 1)
		local away_yaw = math.atan2(away.x, away.z)
		-- follows the pair as it turns, but from the angle the player orbited to rather than from behind the player
		local diff = (
				math.atan2(ideal.x, ideal.z) + state.orbit_yaw - away_yaw + math.pi
			) % (
				math.pi * 2
			) - math.pi
		away_yaw = away_yaw + (diff - math.clamp(diff, -TARGET_DEADZONE, TARGET_DEADZONE)) * follow
		away = Vec3(math.sin(away_yaw), 0, math.cos(away_yaw))
		state.cam_away = away
		state.target_pitch = math.clamp(state.target_pitch + mouse_y, -TARGET_PITCH_LIMIT, TARGET_PITCH_LIMIT)
		local pitch = TARGET_BASE_PITCH + state.target_pitch
		look_at = pivot + to_target * 0.5
		desired = look_at + away * (
				math.cos(pitch) * (
					TARGET_SIZE + distance * 0.6
				)
			) + UP * (
				math.sin(pitch) * (
					TARGET_SIZE + distance * 0.6
				)
			)
		orbiting = mouse_x ~= 0 or mouse_y ~= 0
		target_fov = TARGET_FOV
		state.look_center = nil
	else
		state.cam_away = nil
		local look_offset = state.look_center and state.look_center - pivot or Vec3()
		local offset = origin - pivot

		if mouse_x ~= 0 or mouse_y ~= 0 then
			local current_pitch = math.asin(math.clamp(offset.y / math.max(offset:GetLength(), 1e-4), -1, 1))
			local pitch = math.clamp(current_pitch + mouse_y, -MAX_ORBIT_PITCH, MAX_ORBIT_PITCH) - current_pitch
			local yaw = Quat():Identity()
			yaw:RotateYaw(-mouse_x)
			local right = yaw:VecMul(state.rotation:VecMul(RIGHT))
			local orbit = Quat():Identity()
			orbit:Rotate(-pitch, right.x, right.y, right.z)
			orbit = orbit * yaw
			offset = orbit:VecMul(offset)
			look_offset = orbit:VecMul(look_offset)
			state.rotation = (orbit * state.rotation):GetNormalized()

			if offset:GetLength() < MIN_DISTANCE then
				offset = offset:GetNormalized() * MIN_DISTANCE
			end

			origin:CopyFrom(pivot + offset)
		else
			local flat = math.sqrt(offset.x * offset.x + offset.z * offset.z)

			if flat > 1e-4 then
				local length = offset:GetLength()
				local pitch = math.atan2(offset.y, flat)
				pitch = pitch + (FREE_PITCH - pitch) * math.min(dt * FREE_PITCH_SPEED, 1)
				local scale = math.cos(pitch) * length / flat
				offset:Set(offset.x * scale, math.sin(pitch) * length, offset.z * scale)
				origin:CopyFrom(pivot + offset)
			end
		end

		local distance = offset:GetLength()
		local near = dead and
			0 or
			math.clamp((HEAD_FAR - distance) / (HEAD_FAR - HEAD_NEAR), 0, 1)
		near = near * near * (3 - 2 * near)
		local walk_radius = dead and 0 or distance * WALK_AREA * (1 - near)
		local walked = look_offset:GetLength()

		if walked > walk_radius then
			look_offset = look_offset * (walk_radius / walked)
		end

		state.look_center = pivot + look_offset
		look_at:CopyFrom(state.look_center)
		look_at.y = look_at.y + (eye.y - pivot.y) * near
		local far = math.clamp((distance - ZOOM_NEAR) / (ZOOM_FAR - ZOOM_NEAR), 0, 1)
		target_fov = math.lerp(far * far * (3 - 2 * far), FREE_FOV, ZOOM_FOV)
		local outside = math.max(math.clamp(distance / ROOM_SIZE, 0, 1) ^ 10 - 0.05, 0)
		desired = origin + (pivot - origin) * outside
	end

	local k = math.min(dt * CAM_SPEED, 1)

	if orbiting then
		origin:CopyFrom(desired)
		state.rotation = Quat():SetLookDirection((look_at - origin):GetNormalized())
	end

	origin:Set(
		origin.x + (desired.x - origin.x) * k,
		origin.y + (desired.y - origin.y) * k,
		origin.z + (desired.z - origin.z) * k
	)
	local to_origin = origin - pivot
	local length = to_origin:GetLength()

	if length > 1e-4 then
		local hit = raycast.CastClosestSolid(pivot, to_origin / length, length, blocks_camera, owner, target and target.Owner)

		if hit then
			origin:CopyFrom(pivot + to_origin / length * math.max(hit.distance - TRACE_MARGIN, 0))
		end
	end

	local look = look_at - origin
	look = look:GetLength() > 1e-4 and look:GetNormalized() or aim:VecMul(FORWARD)
	state.rotation = state.rotation:Interpolate(Quat():SetLookDirection(look), k)
	state.fov = state.fov + (target_fov - state.fov) * k
	local sideways = velocity:Dot(state.rotation:VecMul(RIGHT)) / (U * scale)
	local roll = target and math.rad(-5) or math.rad(math.clamp(-sideways * 0.01, -10, 10))
	state.roll = state.roll + (roll - state.roll) * k
	local blend_time, shot_origin, shot_look, shot_fov, shot_roll = update_shot(owner, dt)
	local blending

	if shot_origin then
		blending = update_blend(shot_origin, shot_look, shot_fov, shot_roll, blend_time, dt)
	else
		local ahead = state.rotation:VecMul(FORWARD) * (origin - pivot):GetLength()
		blending = update_blend(origin, origin + ahead, state.fov, state.roll, blend_time, dt)
	end

	if not blending and not shot_origin then
		local rotation = state.rotation:Copy()
		rotation:RotateRoll(state.roll)
		return origin, rotation, state.fov, 0.1
	end

	local view_origin, view_look, view_fov, view_roll = read_view(blend.view)
	view_origin = trace_camera(view_origin, view_look, owner, target and target.Owner)
	local rotation = Quat():SetLookDirection((view_look - view_origin):GetNormalized())
	rotation:RotateRoll(view_roll)
	return view_origin, rotation, view_fov, BLEND_NEAR
end

-- the yaw a walk input points at as seen on screen, which another view than this one may be showing. Its up axis is
-- mixed in so that a view looking straight down still has a heading
local function get_screen_yaw(move_x, move_z)
	local rotation = render3d.GetMainCamera():GetRotation()
	local forward = rotation:VecMul(FORWARD)
	local heading = forward - rotation:VecMul(UP) * forward.y
	return math.atan2(
		-(heading.x * move_z - heading.z * move_x),
		-(heading.z * move_z + heading.x * move_x)
	)
end

function battlecam.ApplyMovement(player_input, dt, attacking)
	state.walking = false

	if not enabled then return end

	local current = player_input:GetRotation()
	local forward = current:VecMul(FORWARD)
	local yaw = math.atan2(-forward.x, -forward.z)
	local pitch = math.asin(math.clamp(forward.y, -1, 1))
	local target_yaw
	local target_pitch = 0
	local target = targeting.Get()
	local move = player_input.move_local
	local moving = move.z ~= 0 or move.x ~= 0

	if target then
		local to_target = targeting.GetPosition() - pivot
		local flat = math.sqrt(to_target.x * to_target.x + to_target.z * to_target.z)
		target_yaw = math.atan2(-to_target.x, -to_target.z)
		target_pitch = math.atan2(to_target.y, math.max(flat, 1e-3))

		-- this view keeps the target ahead, so walking relative to the body is walking relative to the screen
		if moving and not state.owner.camera:IsRendered() then
			state.walking = true
			state.walk_yaw = get_screen_yaw(move.x, move.z)
		end
	elseif moving then
		state.walking = true
		target_yaw = get_screen_yaw(move.x, move.z)
		state.walk_yaw = target_yaw
	elseif attacking then
		target_yaw = get_screen_yaw(0, 1)
		local camera_forward = state.rotation:VecMul(FORWARD)
		target_pitch = math.asin(math.clamp(camera_forward.y, -1, 1)) + AIM_LIFT
	else
		target_yaw = yaw
	end

	local k = math.min(dt * TURN_SPEED, 1)
	local difference = (target_yaw - yaw + math.pi) % (math.pi * 2) - math.pi
	pitch = pitch + (target_pitch - pitch) * k
	local result = Quat():Identity()
	result:RotateYaw(yaw + difference * k)
	result:RotatePitch(pitch)
	player_input:SetRotation(result)
	player_input:SetPitch(pitch)
end

function battlecam.AdjustCommand(cmd)
	if not enabled then return end

	if state.use_captured then
		cmd.buttons = bit.band(cmd.buttons, bit.bnot(usercmd.BUTTON.USE))
	end

	if not state.walking then return end

	-- the body turns over a moment but the walk goes the new way at once, so the movement sees how sharp a turn is
	local forward = cmd.view:VecMul(FORWARD)
	local turn = state.walk_yaw - math.atan2(-forward.x, -forward.z)
	local amount = math.min(math.sqrt(cmd.forward * cmd.forward + cmd.side * cmd.side), 1)
	cmd.forward = math.cos(turn) * amount
	cmd.side = -math.sin(turn) * amount
end

camera_modes.Register(battlecam)
return battlecam
