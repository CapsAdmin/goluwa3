local pvars = import("goluwa/cli/pvars.lua")
local objects = import("goluwa/objects/objects.lua")
local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local event = import("goluwa/event.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local UP = Vec3(0, 1, 0)
local usercmd = import("goluwa/network/usercmd.lua")
local View = import("goluwa/render3d/core/view.lua")
local third_person = import("lua/third_person.lua")
local camera_modes = import("lua/camera_modes.lua")
local inventory_menu = import("lua/inventory_menu.lua")
local action_wheel = import("lua/action_wheel.lua")
local META = objects.CreateTemplate("player_input")
local aim_slack = pvars.Setup2{
	key = "cl_aim_slack",
	category = "Game",
	group = "Player",
	default = "auto",
	enums = {"on", "off", "auto"},
	help = "first person aim is a cursor that moves freely inside a circle around the screen and only turns the view once it leaves the circle, auto leaves it to the weapon in the right hand",
}
local aim_slack_radius = pvars.Setup2{
	key = "cl_aim_slack_radius",
	category = "Game",
	group = "Player",
	default = 12,
	min = 0,
	max = 60,
	help = "radius in degrees of the circle the aim cursor moves in before the view turns",
}
local aim_slack_x = pvars.Setup2{
	key = "cl_aim_slack_center_x",
	category = "Game",
	group = "Player",
	default = 0,
	min = -45,
	max = 45,
	help = "horizontal angle in degrees of the center of the aim circle from the middle of the screen, positive is right",
}
local aim_slack_y = pvars.Setup2{
	key = "cl_aim_slack_center_y",
	category = "Game",
	group = "Player",
	default = 0,
	min = -45,
	max = 45,
	help = "vertical angle in degrees of the center of the aim circle from the middle of the screen, positive is down",
}
META:GetSet("Mode", "fly")
META:GetSet("Rotation", Quat(0, 0, 0, 1))
META:GetSet("Pitch", 0)
META:GetSet("FOV", math.rad(90))
META:GetSet("MouseSensitivity", 1.5)
META:GetSet("ArrowLookSpeed", 1)
META:GetSet("MinPitch", -math.pi / 2 + 0.01)
META:GetSet("MaxPitch", math.pi / 2 - 0.01)
META:GetSet("MinFOV", math.rad(0.1))
META:GetSet("MaxFOV", math.rad(175))
META:GetSet("MouseDivisor", 2)
META:GetSet("KeyboardMovement", false)

function META:SetRotation(rotation)
	self.Rotation = rotation:Copy()
	self.Pitch = -math.asin(math.clamp(self.Rotation:GetForward().y, -1, 1))
end

local SLOT_KEYS = {"1", "2", "3", "4", "5", "6", "7", "8", "9"}

function META:Initialize()
	self:SetRotation(self.Rotation or Quat():Identity())
	self.look_delta = Vec2()
	self.look_nudge = Vec2()
	self.aim_offset = Vec2()
	self.aim_slack = false
	self.aim_rotation = Quat(0, 0, 0, 1)
	self.move_local = Vec3()
	self.mouse_trapped = false
	self.crouching = false
	self.jump_down = false
	self.sprint_down = false
	self.scroll_accum = 0
	self.rotate_accum = Vec2()
	self.select_index = 0
	self.select_left = false
	self.wheel_index = nil
	self.wheel_left = false
	self.wheel_time = 0
	self.select_down = {}
	self.wheel_accum = 0
	self:RefreshKeys()
	self:AddGlobalEvent("PreUpdate")
	self:AddGlobalEvent("MouseInput")
	self:AddGlobalEvent("EditorControlsChanged")
end

function META:OnEditorControlsChanged(playing)
	self.controls_override = playing
end

function META:OnMouseInput(key, press)
	if not press or not (self:IsReceivingInput() and self.mouse_trapped) then
		return
	end

	if key == "mwheel_down" then
		self.wheel_accum = self.wheel_accum + 1
	elseif key == "mwheel_up" then
		self.wheel_accum = self.wheel_accum - 1
	end
end

function META:RefreshKeys()
	local move_local = self.move_local
	move_local.x = (input.IsKeyDown("d") and 1 or 0) - (input.IsKeyDown("a") and 1 or 0)
	move_local.y = input.IsKeyDown("space") and 1 or 0
	move_local.z = (input.IsKeyDown("w") and 1 or 0) - (input.IsKeyDown("s") and 1 or 0)
	self.crouching = input.IsKeyDown("left_control") or input.IsKeyDown("right_control")
	self.sprint_down = input.IsKeyDown("left_shift")
	self.jump_down = input.IsKeyDown("space")
end

function META:KeyInput(key, press)
	self:RefreshKeys()

	if not press or not self:IsReceivingInput() or inventory_menu.IsOpen() then
		return
	end

	if key == "v" then
		self:OnCameraToggleMode()
	elseif key == "r" then
		local weapon = self.Owner.weapon_holder:GetWeapon("right")

		if weapon then weapon:CallLocalEvent("OnWeaponReset", self) end
	end
end

function META:OnFirstCreated()
	event.AddListener(
		"KeyInput",
		"ecs_player_input_system",
		function(key, press)
			for _, player_input in ipairs(META.Instances or {}) do
				if player_input and player_input:IsValid() then
					if player_input:KeyInput(key, press) then return true end
				end
			end
		end,
		{priority = 100}
	)
end

function META:OnLastRemoved()
	event.RemoveListener("KeyInput", "ecs_player_input_system")
end

function META:OnCameraToggleMode()
	if self.Mode == "fly" then
		self:SetMode("walk")
	else
		self:SetMode("fly")
	end
end

function META:SetMode(mode)
	self.Mode = mode
end

function META:ResetFOV()
	self.FOV = math.rad(90)
end

function META:Reset()
	self:SetRotation(Quat():Identity())
	self:ResetFOV()
end

function META:SyncFromCamera(camera)
	if not camera then return end

	self:SetRotation(camera:GetRotation():Copy())
	self:SetFOV(camera:GetFOV())
end

function META:GetAimAngles()
	if not self.aim_slack then return 0, 0 end

	return math.rad(aim_slack_x:Get()) + self.aim_offset.x,
	math.rad(aim_slack_y:Get()) + self.aim_offset.y
end

function META:GetAimRotation()
	local aim = self.aim_rotation
	local x, y = self:GetAimAngles()
	aim:CopyFrom(self.Rotation)
	aim:RotateYaw(-x)
	aim:RotatePitch(-y)
	return aim
end

function META:GetForward()
	return self.Rotation:GetForward()
end

function META:GetRight()
	return self.Rotation:GetRight()
end

function META:GetUp()
	return self.Rotation:GetUp()
end

function META:IsReceivingInput()
	local camera = self.Owner.camera

	if camera == nil then return false end

	local view = View.GetActive()
	return camera:IsRendered() or
		self.controls_override == true or
		(
			view ~= nil and
			view:GetKeepControls()
		)
end

function META:BuildCommand(cmd)
	local menu = inventory_menu.IsOpen()
	local active = self:IsReceivingInput() and self.mouse_trapped and not menu
	local BUTTON = usercmd.BUTTON
	local buttons = 0
	cmd.view:CopyFrom(self.Rotation)
	cmd.aim:CopyFrom(self:GetAimRotation())
	cmd.mode = self.Mode
	cmd.fov = self.FOV

	if self.crouching then buttons = bit.bor(buttons, BUTTON.CROUCH) end

	if self.sprint_down then buttons = bit.bor(buttons, BUTTON.SPRINT) end

	if active or (self.KeyboardMovement and self:IsReceivingInput() and not menu) then
		buttons = bit.bor(buttons, BUTTON.ACTIVE)
		cmd.forward = self.move_local.z
		cmd.side = self.move_local.x
		cmd.up = self.move_local.y

		if self.jump_down then buttons = bit.bor(buttons, BUTTON.JUMP) end

		if input.IsKeyDown("left_alt") then buttons = bit.bor(buttons, BUTTON.WALK) end
	end

	if active and not action_wheel.IsOpen() then
		if input.IsMouseDown("button_1") then
			buttons = bit.bor(buttons, BUTTON.ATTACK1)
		end

		if input.IsMouseDown("button_2") then
			buttons = bit.bor(buttons, BUTTON.ATTACK2)
		end

		if input.IsMouseDown("button_3") and not camera_modes.GetActive() then
			buttons = bit.bor(buttons, BUTTON.TELEPORT)
		end

		if input.IsKeyDown("e") and not self.Owner.character_pose:IsHolding() then
			buttons = bit.bor(buttons, BUTTON.USE)
		end

		if input.IsKeyDown("b") then buttons = bit.bor(buttons, BUTTON.DROP) end

		if input.IsKeyDown("r") then buttons = bit.bor(buttons, BUTTON.RELOAD) end

		if input.IsKeyDown("f") then buttons = bit.bor(buttons, BUTTON.ATTACK3) end
	end

	cmd.buttons = buttons
	third_person.AdjustCommand(cmd)
	camera_modes.AdjustCommand(cmd)
	cmd.scroll = self.scroll_accum
	cmd.rotate_x = self.rotate_accum.x
	cmd.rotate_y = self.rotate_accum.y
	cmd.select = self.select_index
	cmd.select_left = self.select_left
	self.select_index = 0
	self.scroll_accum = 0
	self.rotate_accum.x = 0
	self.rotate_accum.y = 0
end

do
	-- choices are indices into holder:GetWeapons(), which is what a command carries; the left hand can also be emptied
	local function get_choices(weapons, where, slot, skip)
		local choices = {}

		for i, weapon in ipairs(weapons) do
			if
				weapon ~= skip and
				weapon.weapon:CanEquip(where) and
				(
					not slot or
					math.floor(weapon.weapon:GetSlot()) == slot
				)
			then
				choices[#choices + 1] = i
			end
		end

		if where == "left" and choices[1] then
			choices[#choices + 1] = usercmd.SELECT_EMPTY
		end

		return choices
	end

	local function step(choices, current, direction)
		local count = #choices

		for i, index in ipairs(choices) do
			if index == current then return choices[(i - 1 + direction) % count + 1] end
		end

		return direction > 0 and choices[1] or choices[count]
	end

	function META:GetSelectedIndex(weapons, left)
		if self.select_index ~= 0 and self.select_left == left then
			return self.select_index
		end

		if
			self.wheel_index and
			self.wheel_left == left and
			system.GetElapsedTime() - self.wheel_time < 0.5
		then
			return self.wheel_index
		end

		local holder = self.Owner.weapon_holder
		local weapon = holder:GetWeapon(left and "left" or "right")

		if left and weapon == holder:GetWeapon("right") then weapon = nil end

		for i, other in ipairs(weapons) do
			if other == weapon then return i end
		end

		return left and usercmd.SELECT_EMPTY or 0
	end

	function META:Select(index, left)
		self.select_index = index
		self.select_left = left
	end

	function META:SelectSlot(slot, left)
		local weapons = self.Owner.weapon_holder:GetWeapons()
		local choices = get_choices(weapons, left and "left" or "right", slot)

		if not choices[1] then return end

		self:Select(step(choices, self:GetSelectedIndex(weapons, left), 1), left)
		self.wheel_index = nil
	end

	function META:ScrollWeapons(direction, steps, left)
		local holder = self.Owner.weapon_holder
		local weapons = holder:GetWeapons()
		local other = holder:GetWeapon(left and "right" or "left")

		if other and other.weapon:IsTwoHanded() then other = nil end

		local choices = get_choices(weapons, left and "left" or "right", nil, other)

		if not choices[1] then return end

		local index = self:GetSelectedIndex(weapons, left)

		for _ = 1, steps do
			index = step(choices, index, direction)
		end

		self:Select(index, left)
		self.wheel_index = index
		self.wheel_left = left
		self.wheel_time = system.GetElapsedTime()
	end
end

function META:OnPreUpdate(dt)
	if not self:IsReceivingInput() then return end

	self.look_delta = system.GetWindow():GetMouseDelta() / self.MouseDivisor
	self.look_nudge = Vec2()
	local window = system.GetWindow()
	self.mouse_trapped = window:GetMouseTrapped() and not window:HasMouseTrapRequests()
	local ground_yaw = self.Owner.character_movement:GetGroundYawVelocity() * dt

	if ground_yaw ~= 0 then
		self:SetRotation((QuatFromAxis(ground_yaw, UP) * self.Rotation):GetNormalized())
	end

	if input.IsKeyDown("left") then
		self.look_nudge.x = self.look_nudge.x - dt
	elseif input.IsKeyDown("right") then
		self.look_nudge.x = self.look_nudge.x + dt
	end

	if input.IsKeyDown("up") then
		self.look_nudge.y = self.look_nudge.y - dt
	elseif input.IsKeyDown("down") then
		self.look_nudge.y = self.look_nudge.y + dt
	end

	local pose = self.Owner.character_pose
	local left = input.IsKeyDown("left_alt")

	if inventory_menu.IsOpen() then
		action_wheel.Close()
		self.wheel_accum = 0
		self.look_delta = Vec2()
		self.look_nudge = Vec2()
		return
	end

	-- while the action wheel is held open the mouse points at it and turns nothing
	action_wheel.Update(
		self.Owner,
		self.mouse_trapped and input.IsKeyDown("g"),
		window:GetMouseDelta(),
		self.wheel_accum
	)

	if action_wheel.IsOpen() then
		self.wheel_accum = 0
		self.look_delta = Vec2()
		self.look_nudge = Vec2()
	end

	for slot = 1, 9 do
		local down = input.IsKeyDown(SLOT_KEYS[slot])

		if down and not self.select_down[slot] then self:SelectSlot(slot, left) end

		self.select_down[slot] = down
	end

	local wheel = self.wheel_accum
	self.wheel_accum = 0

	if wheel ~= 0 then
		local weapon = self.Owner.weapon_holder:GetWeapon("right")

		if pose:IsHolding() or weapon and weapon.weapon.ScrollInput then
			self.scroll_accum = self.scroll_accum + wheel
		else
			self:ScrollWeapons(wheel > 0 and -1 or 1, math.abs(wheel), left)
		end
	end

	if
		pose:IsHolding() and
		self.mouse_trapped and
		input.IsMouseDown("button_1") and
		input.IsKeyDown("e")
	then
		local mouse_delta = (self.look_delta + self.look_nudge * self.ArrowLookSpeed) * self.MouseSensitivity
		self.rotate_accum = self.rotate_accum + mouse_delta * (self.FOV / 175)
		self.look_delta = Vec2()
		self.look_nudge = Vec2()
	end

	self:OnCameraInputUpdate(dt)

	if self.mouse_trapped and self.Owner.player_controller:GetSource() ~= "ai" then
		third_person.ApplyRelativeMovement(self, dt)
		camera_modes.ApplyMovement(
			self,
			dt,
			input.IsMouseDown("button_1") or
				input.IsMouseDown("button_2") or
				input.IsKeyDown("f") and
				self.Owner.weapon_holder:GetTertiaryWeapon() ~= nil
		)
	end

	local movement = self.Owner.character_movement
	local ragdoll = self.Owner.ragdoll
	movement.frame_body_yaw = not movement.dead and
		not (
			ragdoll and
			ragdoll.Limp
		)
		and
		not movement:IsSeated()

	if movement.frame_body_yaw then movement:SetBodyYaw(self.Rotation) end
end

function META:OnCameraInputUpdate(dt)
	if not self.mouse_trapped or self.Owner.health:IsDead() then return end

	local rotation = self:GetRotation():Copy()
	local mouse_delta = (self.look_delta + self.look_nudge * self.ArrowLookSpeed) * self.MouseSensitivity
	mouse_delta = mouse_delta * (self.FOV / 175)
	local mode = camera_modes.GetActive()
	local offset = self.aim_offset

	-- a mode that only moves the view (weapon_camera) returns false and the mouse aims as usual
	if mode and mode.AddMouse(mouse_delta) ~= false then
		offset:Set(0, 0)
		self.aim_slack = false
		return
	end

	local weapon = self.Owner.weapon_holder:GetWeapon("right")

	if weapon and weapon:CallLocalEvent("OnWeaponMouseLook", self, mouse_delta) then
		offset:Set(0, 0)
		self.aim_slack = false
		return
	end

	local slack = aim_slack:Get()
	self.aim_slack = (
			slack == "on" or
			slack == "auto" and
			weapon ~= nil and
			weapon.weapon:IsAimSlack()
		)
		and
		not third_person.IsEnabled()
		and
		not self.Owner.character_movement:IsSeated()

	if self.aim_slack then
		local radius = math.rad(aim_slack_radius:Get())
		local x, y = offset.x + mouse_delta.x, offset.y + mouse_delta.y
		local length = math.sqrt(x * x + y * y)

		if length > radius then
			local keep = radius / length
			mouse_delta.x, mouse_delta.y = x * (1 - keep), y * (1 - keep)
			x, y = x * keep, y * keep
		else
			mouse_delta.x, mouse_delta.y = 0, 0
		end

		offset:Set(x, y)
	else
		offset:Set(0, 0)
	end

	local new_pitch = math.clamp(self.Pitch + mouse_delta.y, self.MinPitch, self.MaxPitch)
	local pitch_delta = new_pitch - self.Pitch
	local yaw_quat = Quat():Identity()
	yaw_quat:RotateYaw(-mouse_delta.x)
	rotation = (yaw_quat * rotation):GetNormalized()
	rotation:RotatePitch(-pitch_delta)
	self:SetRotation(rotation)
end

return META:Register()
