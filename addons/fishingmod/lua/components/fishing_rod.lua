local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local Entity = import("goluwa/entities/entity.lua")
local constraints = import("goluwa/physics/constraints.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local players = import("goluwa/network/players.lua")
local sounds = import("lua/sounds.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local BUTTON = usercmd.BUTTON
local META = objects.CreateTemplate("fishing_rod")
META.Network = {
	Hook = {"string", 0.1, "reliable"},
	Length = {"number", 0.05},
	Snapped = {"boolean", 0.1, "reliable"},
	Tension = {"number", 0.1},
	Stats = {"table", 0.5, "reliable"},
	Selected = {"string", 0.1, "reliable"},
}
META:GetSet("Hook", "")
META:GetSet("Length", 0)
META:IsSet("Snapped", false)
META:GetSet("Tension", 0)
META:GetSet("Stats", {})
META:GetSet("Selected", "")
-- shortest line, where the hook hangs just below the tip and items go on and off it
META.MinLength = 0.3
-- reel speed in m/s, doubled with sprint and halved with walk
META.ReelSpeed = fishing.Units(200)
META.CastSpeed = 9
-- the hook is this close to a bait or fish to take it
META.AttachRadius = 0.4
-- N/m of one metre of line; a longer line stretches more. Without stretch every sway of the rod tip jerks a taut line
META.LineStiffness = 2000
-- a line shorter than this has no tension and never snaps, as in the original: the hook hangs right under the tip on a
-- line stiff enough to hold it there, so a quick turn whips it about with forces far past the line strength
META.MinSnapLength = 0.75

function META:Initialize()
	self.casting = false

	if RENDER_3D then self:AddGlobalEvent("Update") end
end

function META:GetStat(key)
	local value = self.Stats[key]

	if value == nil then return fishing.DefaultStats[key] end

	return value
end

function META:GetPlayer()
	local holder = self.Owner.weapon:GetHolder()
	return holder and holder.Owner
end

function META:IsFishing()
	return self.Owner.weapon:IsEquipped() and self.Hook ~= "" and not self.Snapped
end

function META:IsReeledIn()
	return self.Length <= self.MinLength + 0.01
end

function META:GetHook()
	if self.Hook == "" then return end

	local hook = objects.GetObjectByGUID(self.Hook)
	return hook:IsValid() and hook.fishing_hook or nil
end

-- a part of the rod, its pivot or its model
function META:GetNode(name)
	return self.Owner.prefab:GetNode("rod_" .. name)
end

function META:GetModelNode(name)
	return self.Owner.prefab:GetNode("rod_" .. name .. "_model")
end

-- where the line leaves the rod; the drawn rod has a node there, without one it is estimated from the aim
function META:GetTipPosition(aim)
	if RENDER_3D then
		local node = self:GetNode("second_attach_point")

		if node then return node.transform:GetWorldPosition() end
	end

	local player = self:GetPlayer()
	local forward = (aim or player.transform:GetRotation()):GetForward()
	return bullets.GetEye(player) + forward * (
			2.2 * self:GetStat("rod_length")
		) + Vec3(0, 1, 0)
end

function META:OnWeaponEquip()
	if not network.HasAuthority() then return end

	local player = self:GetPlayer()
	self:SetStats(fishing.GetStats(player))
	self:SetSnapped(false)
	self:SetTension(0)
	self:SetLength(self.MinLength)
	self:CreateHook()
end

function META:OnWeaponHolster()
	if network.HasAuthority() then self:RemoveHook() end
end

function META:OnRemove()
	if network.HasAuthority() then self:RemoveHook() end

	self:RemoveEffects()

	if self.screen then
		self.screen_ui:Unmount()
		self.screen:Remove()
	end
end

function META:CreateHook()
	self:RemoveHook()
	local hook = Entity.New{
		Name = "fishing_hook",
		transform = {
			Position = self:GetTipPosition() - Vec3(0, self.MinLength, 0),
			Scale = Vec3(1, 1, 1) * 0.3,
		},
		prefab = {Path = "fishing_hook"},
		network = SERVER and {} or nil,
	}
	hook.fishing_hook:SetRod(self.Owner:GetGUID())
	local client = players.GetClient(self:GetPlayer())

	if client then hook:SetOwnedBy(client) end

	self:SetHook(hook:GetGUID())
	-- a fresh hook pulls on the line while it settles, give it a second before the line can snap
	self.snap_grace = 1
	return hook
end

function META:RemoveHook()
	if self.rope then
		self.rope:Remove()
		self.rope = nil
	end

	local hook = self:GetHook()

	if hook then
		hook:DetachAll()
		hook.Owner:Remove()
	end

	self:SetHook("")
end

function META:Snap()
	local hook = self:GetHook()
	local catch = hook:GetCatch()
	sounds.EmitAt(hook:GetPosition(), "npc/ichthyosaur/snap.wav", 100, 1.5)
	fishing.Event("LineSnapped", self:GetPlayer(), catch and catch.Owner)
	self:RemoveHook()
	self:SetSnapped(true)
end

function META:Attach(component)
	local hook = self:GetHook()
	component:Attach(hook)

	if component:GetKind() == "fish" then
		-- the catch took the bait, as in the original
		local bait = hook:GetAttached("bait")

		if bait then
			bait:Detach()
			bait.Owner:Remove()
		end

		fishing.RewardCatch(self:GetPlayer(), component)
		fishing.Event("FishBite", self:GetPlayer(), component.Owner)
	else
		fishing.Event("BaitHooked", self:GetPlayer(), component.Owner)
	end

	return true
end

-- what the hook can take by touching it: a fish if it holds bait, else a bait
function META:FindAttachable(hook)
	if hook:GetAttached("fish") then return end

	local kind = hook:GetAttached("bait") and "fish" or "bait"

	for _, component in ipairs(FishingItem.FindInRadius(hook:GetPosition(), self.AttachRadius, kind)) do
		if component:CanAttach() then return component end
	end
end

-- the inventory of the holder as the authority last sent it with the stats; empty on a rod never held
function META:GetInventory()
	return self:GetStat("inventory")
end

-- the selected inventory item, or the first one when the selection ran out
function META:GetSelectedClass()
	local inventory = self:GetInventory()

	if inventory[self.Selected] then return self.Selected end

	local first = fishing.GetInventorySorted(inventory)[1]
	return first and first.class
end

function META:UpdateInventory(cmd, hook)
	local player = self:GetPlayer()

	if cmd.scroll ~= 0 then
		local items = fishing.GetInventorySorted(self:GetInventory())
		local selected = self:GetSelectedClass()
		local index = 1

		for i, item in ipairs(items) do
			if item.class == selected then index = i end
		end

		local item = items[math.clamp(index + (cmd.scroll > 0 and -1 or 1), 1, #items)]

		if item then
			self:SetSelected(item.class)
			sounds.Emit(player, "buttons/blip1.wav", 50, 2.5)
		end
	end

	if usercmd.WasPressed(cmd, BUTTON.RELOAD) and hook:GetCatch() then
		hook:DetachAll()
		sounds.Emit(hook.Owner, "weapons/slam/mine_mode.wav", 100, math.randomf(0.9, 1.1))
	end

	if not usercmd.WasPressed(cmd, BUTTON.USE) then return end

	local catch = hook:GetCatch()

	if catch then
		if not self:IsReeledIn() then return end

		fishing.AddItem(player, catch:GetClass())
		catch.Owner:Remove()
		sounds.Emit(player, "ambient/levels/citadel/pod_open1.wav", 60, math.randomf(2, 2.2))
		return
	end

	local class = self:GetSelectedClass()

	if not class or not fishing.GetInfo(class) or not fishing.RemoveItem(player, class) then
		return
	end

	if self:IsReeledIn() then
		local component = fishing.Create(class, hook:GetPosition()).fishing_item
		self:Attach(component)
		sounds.Emit(player, "ambient/levels/citadel/pod_close1.wav", 60, math.randomf(2, 2.2))
	else
		local forward = cmd.aim:GetForward()
		fishing.Create(class, bullets.GetEye(player) + forward * 1.5)
	end
end

function META:OnWeaponThink(dt, cmd)
	if not network.HasAuthority() or self.Snapped then return end

	local hook = self:GetHook()
	local body = hook and hook:GetBody()

	if not body then return end

	local player = self:GetPlayer()

	if fishing.GetWaterDepth(bullets.GetEye(player)) then
		player.weapon_holder:Unequip(self.Owner)
		return
	end

	local weapon = self.Owner.weapon
	local tip = self:GetTipPosition(cmd.aim)
	-- the line pulls on the hook's eye, so the hook hangs and swings from it
	local hook_position = hook:GetAttachPosition()
	local max_length = self:GetStat("string_length")
	local speed = self.ReelSpeed * self:GetStat("reel_speed")

	if usercmd.HasButton(cmd, BUTTON.SPRINT) then speed = speed * 2 end

	if usercmd.HasButton(cmd, BUTTON.WALK) then speed = speed * 0.5 end

	local length = self.Length
	self.reeling = weapon:IsSecondaryDown(cmd)

	if weapon:IsPrimaryDown(cmd) then
		-- the velocity the throw gives arrives with the next step, so on its tick the line runs at the throw's speed
		local speed_away

		if self:IsReeledIn() and weapon:WasPrimaryPressed(cmd) then
			self.casting = true
			body:ApplyImpulse((cmd.aim:GetForward() * self.CastSpeed + Vec3(0, 2, 0)) * body:GetMass())
			speed_away = self.CastSpeed
		end

		if self.casting then
			-- free spool: the line stays a tick of flight ahead of the hook so the rope never stops it
			speed_away = speed_away or
				math.max(body:GetVelocity():GetDot((hook_position - tip):GetNormalized()), 0)
			length = math.max(length, tip:Distance(hook_position) + speed_away * dt * 2)
		else
			length = length + speed * dt
		end
	else
		self.casting = false

		if weapon:IsSecondaryDown(cmd) then length = length - speed * dt end
	end

	length = math.clamp(length, self.MinLength, max_length)
	self:SetLength(length)
	local stiffness = self.LineStiffness / length
	local damping = 2 * math.sqrt(stiffness * body:GetMass())

	if not self.rope then
		self.rope = constraints.Rope(
			nil,
			body,
			tip,
			hook_position,
			{Length = length, Stiffness = stiffness, Damping = damping}
		)
	else
		self.rope.WorldAnchor0 = tip
		self.rope.Length = length
		self.rope.Stiffness = stiffness
		self.rope.Damping = damping
	end

	-- a short line holds the hook still under the tip instead of letting it swing
	if length < 1 and not self.casting then
		body:ApplyImpulse(body:GetVelocity() * (-math.min(dt * 4, 1) * body:GetMass()))
	end

	local attachable = self:FindAttachable(hook)

	if attachable then self:Attach(attachable) end

	if weapon:IsEquipped() and usercmd.HasButton(cmd, BUTTON.ACTIVE) then
		self:UpdateInventory(cmd, hook)
	end

	self:UpdateTension(dt)
end

-- the tension follows the rope's force over about two thirds of a second, so the quarter second jerk of a quick turn
-- stays well under the line strength while a fish pulling for longer snaps it
function META:UpdateTension(dt)
	local force = self.Length < self.MinSnapLength and 0 or self.rope.Force
	local tension = self.Tension + (force - self.Tension) * math.min(dt * 1.5, 1)
	self:SetTension(tension)
	self.snap_grace = self.snap_grace - dt

	if tension > self:GetStat("line_strength") and self.snap_grace <= 0 then
		self:Snap()
	end
end

-- the wheel picks bait while there is a line; once it snaps it switches weapons again
function META:UpdateScrollInput()
	self.Owner.weapon:SetScrollInput(not self.Snapped)
end

function META:UpdateRodLength()
	local length = self:GetStat("rod_length")

	if length == self.shown_rod_length then return end

	if fishing.StretchRod(self.Owner.prefab, length) then
		self.shown_rod_length = length
	end
end

function META:OnUpdate(dt)
	self:UpdateScrollInput()
	self:UpdateRodLength()
	self:UpdateEffects(dt)
end

do -- the held rod's camera (weapon_camera): over the left shoulder, showing the upper body, the rod and the bait at
	-- its tip. Reeled in, it leans towards the rod's screen to read the menu; cast, it turns towards the bait and closes
	-- in on it the further out it is
	local physics = import("goluwa/physics.lua")
	local Quat = import("goluwa/structs/quat.lua")
	local UP = Vec3(0, 1, 0)
	local BLOCK_OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = true}
	-- right, up and back of the eye, in meters for a player of scale 1
	META.CameraOffset = Vec3(-0.75, 0.05, 1.1)
	-- how much of the turn towards the bait the camera makes (a hint: the mouse still aims), and how much narrower the
	-- view gets at FocusDistance
	META.CameraFocus = 0.25
	META.CameraZoom = 0.4
	META.CameraFocusDistance = 25
	-- the same towards the screen while the hook is reeled in
	META.CameraScreenFocus = 0.6
	META.CameraScreenZoom = 0.4
	-- the holder's chest stays inside this share of the view's half angle, whatever is looked at
	META.CameraKeepInView = 0.7
	META.CameraChest = 0.35
	META.CameraFocusSpeed = 2.5
	META.CameraTurnSpeed = 8

	local function is_static_geometry(entity)
		return entity.rigid_body ~= nil and entity.rigid_body:IsStatic()
	end

	function META:HasWeaponCamera()
		return self.Owner.weapon:IsEquipped()
	end

	function META:OnWeaponCameraDisabled()
		self.camera_turn = nil
		self.camera_zoom = nil
		self.camera_look = nil
	end

	-- what the camera leans towards, how far it turns there and how much it zooms
	function META:GetCameraFocus(from)
		local hook = self:GetHook()

		if not hook or self.Snapped then return end

		if self:IsReeledIn() then
			if not (self.screen and self.screen:IsValid()) then return end

			return self.screen.transform:GetWorldPosition(),
			self.CameraScreenFocus,
			self.CameraScreenZoom
		end

		local point = hook:GetPosition()
		local distance = (point - from):GetLength()
		return point,
		self.CameraFocus,
		self.CameraZoom * math.min(distance / self.CameraFocusDistance, 1)
	end

	-- turns the view back towards the chest when looking away would leave the holder out of the frame
	function META:KeepHolderInView(rotation, position, chest, fov)
		local to_chest = chest - position
		local distance = to_chest:GetLength()

		if distance < 0.01 then return rotation end

		to_chest = to_chest / distance
		local angle = math.acos(math.clamp(rotation:GetForward():Dot(to_chest), -1, 1))
		local limit = fov / 2 * self.CameraKeepInView

		if angle <= limit then return rotation end

		local forward = rotation:GetForward()
		local side = (to_chest - forward * math.cos(angle)):GetNormalized()
		local turn = angle - limit
		return Quat():SetLookDirection(forward * math.cos(turn) + side * math.sin(turn), UP)
	end

	function META:OnWeaponCamera(view, holder, dt)
		local aim = view.Rotation
		local eye = view.Position
		local scale = holder.character_movement and holder.character_movement.Scale or 1
		local offset = aim:GetRight() * self.CameraOffset.x + aim:GetUp() * self.CameraOffset.y + aim:GetBackward() * self.CameraOffset.z
		local hit = physics.Sweep(eye, offset * scale, 0.15, holder, is_static_geometry, BLOCK_OPTIONS)
		local position = hit and
			eye + offset:GetNormalized() * math.max(hit.distance - 0.1, 0.2)
			or
			eye + offset * scale
		local point, turn, zoom = self:GetCameraFocus(position)
		local to_point = point and point - position
		local distance = to_point and to_point:GetLength() or 0

		if distance < 0.3 then turn, zoom = 0, 0 end

		local ease = math.min(dt * self.CameraFocusSpeed, 1)
		self.camera_turn = (self.camera_turn or 0) + ((turn or 0) - (self.camera_turn or 0)) * ease
		self.camera_zoom = (self.camera_zoom or 0) + ((zoom or 0) - (self.camera_zoom or 0)) * ease

		if distance >= 0.3 then
			local look = Quat():SetLookDirection(to_point / distance, UP)
			-- the bait bobs on the waves, so the camera follows it a little behind
			self.camera_look = self.camera_look and
				self.camera_look:Interpolate(look, math.min(dt * self.CameraTurnSpeed, 1)) or
				look
		end

		local rotation = aim

		if self.camera_look and self.camera_turn > 0.001 then
			rotation = aim:Interpolate(self.camera_look, self.camera_turn)
		elseif self.camera_turn <= 0.001 then
			self.camera_look = nil
		end

		local fov = view.FOV * (1 - self.camera_zoom)
		rotation = self:KeepHolderInView(rotation, position, eye - UP * (self.CameraChest * scale), fov)
		view.Position = position
		view.Rotation = rotation:Copy()
		view.FOV = fov
		view.FirstPerson = false
		return true
	end
end

do -- drawn on clients: the line, the glow of a reeled in hook, the reel sounds and the rod's screen
	local Beam = RENDER_3D and import("goluwa/render3d/vfx/beam.lua")
	local sprites = RENDER_3D and import("goluwa/render3d/vfx/sprites.lua")
	local rod_screen = RENDER_3D and import("lua/fishing/rod_screen.lua")
	local react = RENDER_3D and import("goluwa/render2d/ui/react.lua")
	local SCREEN_SIZE = 0.23
	local LINE_POINTS = 32
	local GLOW_COLOR = Color(70 / 255, 180 / 255, 1, 1)

	local function get_line_color(player)
		local client = players.GetClient(player)
		local id = client and client:GetUniqueID() or "local"
		local hash = 0

		for i = 1, #id do
			hash = (hash * 31 + id:byte(i)) % 997
		end

		return Color.FromHSV(hash / 997, 0.6, 1)
	end

	local function create_loop(path)
		local source = sounds.CreateSource(path)

		if not source then return end

		source:SetLooping(true)
		source:SetGain(0)
		source:Play()
		return source
	end

	function META:CreateEffects()
		self.line_points = Beam.NewPoints(LINE_POINTS)
		self.line = Beam.New{
			Points = LINE_POINTS,
			Ribbon = true,
			Radius = 0.002,
			Material = Beam.CreateRibbonMaterial(Color(1, 1, 1, 1), 2, nil, {EmitsLight = false}),
		}
		self.line:SetTint(get_line_color(self:GetPlayer()):Unpack())

		if AUDIO then
			self.loops = {
				rope = create_loop("ambient/machines/combine_shield_touch_loop1.wav"),
				reel = create_loop("buttons/combine_button_locked.wav"),
				distance = create_loop("ambient/energy/electric_loop.wav"),
			}
		end

		self.last_length = self.Length
		self.effects = true
	end

	function META:CreateScreen()
		self.screen = Entity.New{
			Name = "screen surface",
			Parent = self.Owner.prefab:GetNode("screen"),
			Transient = true,
			transform = {Position = Vec3(0, 0, 0.002)},
			ui_surface = {
				Width = rod_screen.Width,
				Height = rod_screen.Height,
				PixelSize = SCREEN_SIZE / rod_screen.Width,
				Resolution = 2,
				Brightness = 300,
				Theme = rod_screen.Theme,
			},
		}
		self.screen_ui = react.Mount(rod_screen.View{Rod = self}, self.screen.ui_surface:GetRoot())
	end

	function META:RemoveEffects()
		if not self.effects then return end

		self.line:Remove()

		for _, source in pairs(self.loops or {}) do
			source:Stop()
		end

		self.loops = nil
		self.effects = false
	end

	function META:UpdateRodLength()
		local length = self:GetStat("rod_length")

		if self.rod_length == length then return end

		local tip = self:GetNode("reel_tip")
		local pole = self:GetModelNode("signpole001")

		if not (tip and pole) then return end

		self.tip_position = self.tip_position or tip.transform:GetPosition():Copy()
		self.pole_scale = self.pole_scale or pole.transform:GetScale():Copy()
		tip.transform:SetPosition(self.tip_position * length)
		pole.transform:SetScale(Vec3(self.pole_scale.x, self.pole_scale.y * length, self.pole_scale.z))
		self.rod_length = length
	end

	function META:UpdateLine(hook)
		local first = self:GetNode("first_attach_point")
		local second = self:GetNode("second_attach_point")

		if not (first and second) then return end

		local a = first.transform:GetWorldPosition()
		local b = second.transform:GetWorldPosition()
		local c = hook:GetAttachPosition()
		local points = self.line_points
		local sag = math.max(self.Length - b:Distance(c), 0) * 0.5
		local reel = 4

		-- the line runs along the rod to the reel tip, then hangs to the hook with the slack sagging under gravity
		for i = 1, reel do
			points[i]:Set((a + (b - a) * ((i - 1) / (reel - 1))):Unpack())
		end

		for i = reel + 1, LINE_POINTS do
			local t = (i - reel) / (LINE_POINTS - reel)
			local p = b + (c - b) * t
			p.y = p.y - math.sin(t * math.pi) * sag
			points[i]:Set(p:Unpack())
		end

		self.line:SetRadius(0.002 * self:GetStat("rod_width"))
		self.line:SetRibbonPoints(points, 0, 1)
	end

	function META:UpdateSounds(hook, dt)
		local loops = self.loops

		if not loops then return end

		local position = hook.Owner.transform:GetWorldPosition()
		local velocity = hook:GetVelocity()
		local speed = velocity and velocity:GetLength() or 0
		local delta = dt > 0 and (self.Length - self.last_length) / dt or 0
		self.last_length = self.Length
		local reeling = math.abs(delta) > 0.01 and 1 or 0
		local far = math.clamp(1 - self.Length / self:GetStat("string_length"), 0, 1)

		for _, source in pairs(loops) do
			source:SetPosition(position)
		end

		loops.rope:SetPitch(math.clamp(0.5 + speed / 10, 0.5, 2.5))
		loops.rope:SetGain(math.clamp(speed / 50 - 0.05, 0, 1))
		loops.reel:SetPitch(math.clamp(math.abs(0.5 + delta / 4), 0.8, 2))
		loops.reel:SetGain(reeling)
		loops.distance:SetPitch(math.max(far * 2.5, 0.1))
		loops.distance:SetGain(reeling * 0.6 * far)
	end

	function META:UpdateEffects(dt)
		local hook = self:GetHook()
		local active = self.Owner.weapon:IsEquipped() and hook ~= nil and not self.Snapped
		self:UpdateRodLength()

		if not self.screen then self:CreateScreen() end

		if not active then
			self:RemoveEffects()
			return
		end

		if not self.effects then self:CreateEffects() end

		self:UpdateLine(hook)
		self:UpdateSounds(hook, dt)

		if self.Length < fishing.Units(30) then
			local p = hook:GetAttachPosition()
			local batch = sprites.GetBatch()

			-- about 4 cm around the point the line is tied to
			for _, radius in ipairs{0.01, 0.02, 0.04} do
				batch:Add(p.x, p.y, p.z, radius, GLOW_COLOR.r, GLOW_COLOR.g, GLOW_COLOR.b, 0.5)
			end
		end
	end
end

return META:Register()
