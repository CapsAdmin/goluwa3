local Vec3 = import("goluwa/structs/vec3.lua")
local Rect = import("goluwa/structs/rect.lua")
local Quat = import("goluwa/structs/quat.lua")
local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Gizmo = import("lua/gizmo.lua")
local drag_tool = import("lua/drag_tool.lua")
local camera = {}
camera.position = Vec3()
camera.rotation = Quat():Identity()
camera.pitch = 0
camera.velocity = Vec3()
camera.mouse_sensitivity = 0.0075
camera.min_pitch = -math.pi / 2 + 0.01
camera.max_pitch = math.pi / 2 - 0.01
camera.speed = 18
camera.sprint_multiplier = 2.25
camera.acceleration = 220
camera.slow_multiplier = 0.2
camera.gizmo_speed_per_distance = 1
camera.min_gizmo_speed = 0.25
camera.block_movement = false
camera.block_dragging = false
camera.orbit_button = "button_3"
-- with nothing selected, the camera orbits and steps around a point this far in front of it
camera.free_distance = 5
-- a scroll notch moves this fraction of the way to the selected entity, and never less than the minimum
camera.dolly_fraction = 0.15
camera.min_dolly_step = 0.1
camera.dolly_smoothing = 14
camera.dolly = 0
camera.view_dragged_fov, camera.view_dragged_radius = math.rad(26), 0.17
-- holding this button and moving the mouse up and down zooms by narrowing the field of view. The camera stays
-- where it is, so it gets close to a part without going into it
camera.zoom_button = "button_2"
camera.zoom_per_pixel = 0.006
-- when this is a number, moving the mouse sideways with the zoom button held rolls the view instead. A drag does the
-- one it started with. It is not in the rotation, whoever sets it has to add it to the view
camera.roll = nil
camera.roll_per_pixel = 0.004
camera.roll_threshold = 3
camera.min_fov = math.rad(2)
camera.max_fov = math.rad(120)
-- the near plane is this fraction of the distance to what the camera is focused on, within these limits: close
-- to a part it does not cut into it, and from further away it is the usual one
camera.near_fraction = 0.01
camera.min_near = 0.005
camera.max_near = 0.1
camera.near = camera.max_near
camera.focus_distance = camera.free_distance
camera.key_up = "space"
camera.key_down = "q"

function camera.SetBlockMovement(b)
	camera.block_movement = b
end

function camera.SetBlockDragging(b)
	camera.block_dragging = b
end

function camera.SetPosition(pos)
	camera.position = pos
end

function camera.GetPosition()
	return camera.position
end

function camera.SetRotation(r)
	camera.rotation = r
end

function camera.GetRotation()
	return camera.rotation
end

-- the field of view the camera has when it is not zoomed, taken from the view it takes over
function camera.SetBaseFOV(fov)
	camera.base_fov = fov
	camera.fov = fov
end

function camera.GetFOV()
	return camera.fov
end

function camera.ResetZoom()
	camera.fov = camera.base_fov
end

function camera.IsZoomed()
	return camera.fov ~= camera.base_fov
end

function camera.GetNearZ()
	return camera.near
end

-- how far away something of this radius fills the view at the field of view the camera has now
function camera.GetFramingDistance(radius)
	if radius <= 0 then return 1 end

	local fov = camera.fov or math.rad(90)
	return math.max(radius / math.sin(fov * 0.5) * 1.15, camera.min_near * 4)
end

function camera.ViewFromFront(center, distance, entity_rotation)
	local turn = Quat():Identity()
	turn:RotateYaw(math.pi)
	camera.rotation = (entity_rotation * turn):GetNormalized()
	camera.pitch = 0
	camera.position = center + entity_rotation:GetForward() * distance
	camera.velocity = Vec3()
end

-- goes in front of what is dragged with drag_tool.lua and zooms in, so that view_dragged_radius around it is seen without the stretched look it
-- has from close up. Not if it is large enough already
function camera.ViewDragged()
	local place, target = drag_tool.GetFocus(), drag_tool.GetTarget()
	local radius = target and target.Radius or camera.view_dragged_radius

	if
		not place or
		(
			place - camera.position
		):GetLength() * math.tan(camera.fov / 2) < radius * (
			target.Radius and
			1.3 or
			2
		)
	then
		return
	end

	if not target.Radius then camera.fov = camera.view_dragged_fov end

	camera.ViewFromFront(
		place,
		camera.GetFramingDistance(radius),
		target.component.Owner.transform:GetWorldMatrix():GetRotation()
	)
end

-- without the zoom of that, if it is still there
function camera.LeaveDragged()
	if camera.fov == camera.view_dragged_fov then camera.ResetZoom() end
end

-- the point the camera orbits and steps toward: what is dragged with drag_tool.lua, the selected entity's gizmo, or a point straight ahead
function camera.GetFocusPoint()
	local place = drag_tool.GetFocus()

	if place then return place, true end

	local entity = Gizmo.GetStatus().gizmo_entity

	if entity then return Gizmo.GetPivotWorldPosition(entity), true end

	return camera.position + camera.rotation:GetForward() * camera.free_distance,
	false
end

-- steps the camera along its view direction, one scroll notch per unit. The move is eased in over a few frames
function camera.Dolly(notches)
	local focus, selected = camera.GetFocusPoint()
	local distance = selected and (focus - camera.position):GetLength() or camera.free_distance
	camera.dolly = camera.dolly + notches * math.max(distance * camera.dolly_fraction, camera.min_dolly_step)
end

-- turns the camera where it stands so the point is in the middle of the view
function camera.LookAt(point)
	local direction = point - camera.position

	if direction:GetLength() < 1e-5 then return end

	direction = direction:GetNormalized()
	-- pitch counts downward, as the mouse does, and is kept within the same limits as a mouse turn
	local pitch = math.clamp(-math.asin(math.clamp(direction.y, -1, 1)), camera.min_pitch, camera.max_pitch)
	local yaw = math.atan2(-direction.x, -direction.z)
	local rotation = Quat():Identity()
	rotation:RotateYaw(yaw)
	rotation:RotatePitch(-pitch)
	camera.rotation = rotation:GetNormalized()
	camera.pitch = pitch
end

local function turn(mouse_delta)
	local scaled_delta = mouse_delta * camera.mouse_sensitivity

	-- zoomed in, the same mouse move turns the view by the same amount on screen
	if camera.fov and camera.base_fov then
		scaled_delta = scaled_delta * math.min(camera.fov / camera.base_fov, 1)
	end

	local new_pitch = math.clamp(camera.pitch + scaled_delta.y, camera.min_pitch, camera.max_pitch)
	local pitch_delta = new_pitch - camera.pitch
	local yaw_quat = Quat():Identity()
	yaw_quat:RotateYaw(-scaled_delta.x)
	camera.rotation = (yaw_quat * camera.rotation):GetNormalized()
	camera.rotation:RotatePitch(-pitch_delta)
	camera.pitch = new_pitch
end

function camera.Update(dt)
	local held = input.IsMouseDown(camera.orbit_button) and
		camera.orbit_button or
		input.IsMouseDown("button_1") and
		"button_1" or
		nil

	-- a drag begins when nothing else wants the mouse, and then lasts until the button is let go: the cursor
	-- passing over a gizmo handle or a panel on the way does not interrupt it
	if not held then
		camera.drag_button = nil
	elseif camera.drag_button ~= held and not camera.block_dragging then
		camera.drag_button = held
	end

	if camera.drag_button and camera.drag_button == held then
		local mouse_delta = system.GetWindow():GetMouseDelta() / 2
		local moved = mouse_delta.x ~= 0 or mouse_delta.y ~= 0

		if held == camera.orbit_button then
			if moved then
				-- the focus point keeps its place in the view: the camera turns and is carried around it
				local focus = camera.GetFocusPoint()
				local offset = camera.rotation:GetConjugated():VecMul(camera.position - focus)
				turn(mouse_delta)
				camera.position = focus + camera.rotation:VecMul(offset)
				camera.velocity = Vec3()
			end
		elseif moved then
			turn(mouse_delta)
		end
	end

	if not input.IsMouseDown(camera.zoom_button) then
		camera.zooming = false
	elseif not camera.zooming and not camera.block_dragging and not held then
		camera.zooming = true
		camera.zoom_axis = nil
		camera.zoom_x, camera.zoom_y = 0, 0
	elseif camera.zooming and camera.fov then
		local delta = system.GetWindow():GetMouseDelta() / 2
		local dx, dy = delta.x, delta.y

		if camera.roll then
			if not camera.zoom_axis then
				camera.zoom_x, camera.zoom_y = camera.zoom_x + dx, camera.zoom_y + dy
				local x, y = math.abs(camera.zoom_x), math.abs(camera.zoom_y)

				if math.max(x, y) >= camera.roll_threshold then
					camera.zoom_axis = x > y and "roll" or "zoom"
				end
			end

			if camera.zoom_axis == "roll" then
				camera.roll = math.normalizeangle(camera.roll - dx * camera.roll_per_pixel)
			end

			if camera.zoom_axis ~= "zoom" then dy = 0 end
		end

		if dy ~= 0 then
			camera.fov = math.clamp(camera.fov * math.exp(dy * camera.zoom_per_pixel), camera.min_fov, camera.max_fov)
		end
	end

	if camera.dolly ~= 0 then
		local step = camera.dolly * math.min(dt * camera.dolly_smoothing, 1)

		if math.abs(camera.dolly) < 1e-4 then step = camera.dolly end

		camera.dolly = camera.dolly - step
		camera.position = camera.position + camera.rotation:GetForward() * step
	end

	if not camera.block_movement then
		local move_local = Vec3()

		if input.IsKeyDown("w") then move_local.z = move_local.z + 1 end

		if input.IsKeyDown("s") then move_local.z = move_local.z - 1 end

		if input.IsKeyDown("a") then move_local.x = move_local.x - 1 end

		if input.IsKeyDown("d") then move_local.x = move_local.x + 1 end

		if input.IsKeyDown(camera.key_up) then move_local.y = move_local.y + 1 end

		if input.IsKeyDown(camera.key_down) then move_local.y = move_local.y - 1 end

		local move = Vec3()

		if move_local:GetLength() > 0.0001 then
			move_local = move_local:GetNormalized()
			move = camera.rotation:GetForward() * move_local.z + camera.rotation:GetRight() * move_local.x + camera.rotation:GetUp() * move_local.y

			if move:GetLength() > 0.0001 then move = move:GetNormalized() end
		end

		local speed = camera.speed

		if input.IsControlDown() then speed = speed * camera.slow_multiplier end

		if input.IsShiftDown() then speed = speed * camera.sprint_multiplier end

		local acceleration = camera.acceleration
		local gizmo_entity = Gizmo.GetStatus().gizmo_entity

		if gizmo_entity then
			local distance = (gizmo_entity.transform:GetWorldPosition() - camera.position):GetLength()
			local scaled_speed = math.max(distance * camera.gizmo_speed_per_distance, camera.min_gizmo_speed)
			acceleration = acceleration * math.max(scaled_speed / camera.speed, 0.05)
			speed = scaled_speed * (speed / camera.speed)
		end

		camera.velocity = camera.velocity:Approach(move * speed, acceleration * dt)
	else
		camera.velocity = camera.velocity:Approach(Vec3(), camera.acceleration * dt)
	end

	camera.position = camera.position + camera.velocity * dt
	local focus, selected = camera.GetFocusPoint()

	-- with nothing selected it is what was last focused on that counts
	if selected then
		camera.focus_distance = (focus - camera.position):GetLength()
	end

	camera.near = math.clamp(camera.focus_distance * camera.near_fraction, camera.min_near, camera.max_near)
end

return camera
