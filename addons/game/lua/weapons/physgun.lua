local nodes = import("lua/weapon_nodes.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local model_replacements = import("lua/model_replacements.lua")
local PLACEHOLDER = {Color = Color(0.3, 0.32, 0.36, 1), Roughness = 0.35, Metallic = 0.8}
model_replacements.Register(
	"physgun",
	{
		Game = "crysis",
		Path = "Objects/Weapons/US/MOAR/MOAR_tp.cgf",
		Position = Vec3(0, 0.09, 0),
		Rotation = Quat(0, 0, 0, 1),
		Scale = Vec3(0.7, 0.7, 0.7),
	}
)
return {
	Components = {tool_beam = {}},
	Values = {
		WorldSize = Vec3(0.07, 0.19, 0.62),
		WorldCenter = Vec3(0, 0.035, -0.26),
		Stance = "physgun",
		Slot = 1,
		DisplayName = "Physgun",
		TwoHanded = true,
		AlwaysPose = true,
		SupportGrip = Vec3(0, 0, -0.3),
		HoldOffset = Vec3(0.09, -0.21, 0.25),
		Replacement = "physgun",
	},
	Nodes = {
		nodes.Replacement(Vec3(0.2, 0.2, 0.62), Vec3(0, 0.09, -0.28), PLACEHOLDER),
		nodes.Marker("muzzle", Vec3(0, 0.095, -0.57)),
	},
	Source = [=====[local objects = import("goluwa/objects/objects.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local network = import("goluwa/network/network.lua")
local trace_debug = import("lua/trace_debug.lua")
local physics = import("goluwa/physics.lua")
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local event = import("goluwa/event.lua")
local Beam = RENDER_3D and import("goluwa/render3d/vfx/beam.lua")
local vfx = RENDER_3D and import("goluwa/render3d/vfx/vfx.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local META = objects.CreateTemplate("weapon_physgun")
META:GetSet("GrabReach", 10000)
META:GetSet("ScrollStep", 0.15)
META:GetSet("ScrollMinDistance", 0.05)
META:GetSet("PositionStrength", 22)
META:GetSet("VelocityResponse", 18)
META:GetSet("MaxHoldLinearSpeed", 45)
META:GetSet("RotationStrength", 24)
META:GetSet("AngularResponse", 32)
META:GetSet("RotateSensitivity", 1)
META:GetSet("SnapAngle", math.rad(45))

local function clamp01(x)
	return math.min(math.max(x or 0, 0), 1)
end

local BUTTON = usercmd.BUTTON
local BEAM_POINTS = 24
local BEAM_COLOR = Color(0.25, 0.55, 1, 1)
local BEAM_STRENGTH = 10
local BEAM_RADIUS = 0.015
local BEAM_START_BACK = 0.2
local BEAM_MIN_PIXEL = 0.0015
local beam_owners = table.weak("k")
local AIM_OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}

local function get_origin(owner)
	return owner.transform:GetPosition() + owner.character_movement:GetViewOffset()
end

local function sync_body_rotation_to_transform(body)
	local owner = body and body.Owner
	local transform = owner and owner.transform

	if not transform then return end

	transform:SetRotation(body:GetRotation():Copy())
end

local function get_beam_entity(body)
	local ragdoll = body.BoxRagdoll
	local proxy = ragdoll and ragdoll.box_proxy
	return proxy and proxy.entity or body.Owner
end

local function rotate_offset_relative_to_camera(offset, camera_rotation, mouse_delta)
	local target_rotation = (camera_rotation * offset):GetNormalized()
	local delta_rotation = Quat():Identity()

	if mouse_delta.x ~= 0 then
		local up = camera_rotation:GetUp()
		delta_rotation:Rotate(mouse_delta.x, up.x, up.y, up.z)
	end

	if mouse_delta.y ~= 0 then
		local right = camera_rotation:GetRight()
		delta_rotation:Rotate(mouse_delta.y, right.x, right.y, right.z)
	end

	target_rotation = (delta_rotation * target_rotation):GetNormalized()
	return (camera_rotation:GetConjugated() * target_rotation):GetNormalized()
end

local function get_angular_target(current, target, strength)
	local delta = (target * current:GetConjugated()):GetNormalized()

	if delta.w < 0 then delta = delta * -1 end

	local w = math.clamp(delta.w, -1, 1)
	local angle = 2 * math.acos(w)
	local axis_scale = math.sqrt(math.max(0, 1 - w * w))

	if angle <= 0.0001 or axis_scale <= 0.0001 then return Vec3() end

	local axis = Vec3(delta.x / axis_scale, delta.y / axis_scale, delta.z / axis_scale)
	return axis * angle * strength
end

function META:Initialize()
	self.held_body = nil
	self.held_local_point = Vec3()
	self.held_distance = 0
	self.held_rotation_offset = Quat():Identity()
	self.block_grab_until_primary_release = false
	self.frozen_bodies = table.weak("k")
	self.beam_on = false
	self.beam_aim = Vec3()
	self.beam_forward = Vec3()

	if RENDER_3D then
		self.beam_points = Beam.NewPoints(BEAM_POINTS)
		self.beam_left = Beam.NewPoints(BEAM_POINTS)
		self.beam_right = Beam.NewPoints(BEAM_POINTS)
		self.beam_control = Vec3()
		self.beam_start = Vec3()
		self.beam_end = Vec3()
		beam_owners[self] = true
	end
end

function META:UpdateBeamAim(origin, forward)
	local hit = physics.SweepAsync(self, origin, forward * self.GrabReach, 0, self.Owner:GetParent(), nil, AIM_OPTIONS)
	local point = hit and hit.point or origin + forward * self.GrabReach
	self.beam_aim:Set(point.x, point.y, point.z)
	self.beam_forward:Set(forward.x, forward.y, forward.z)
end

function META:SyncBeam()
	if not network.HasAuthority() then return end

	local tool = self.Owner.tool_beam
	local body = self.held_body
	tool:SetActive(self.beam_on)
	tool:SetTarget(body and body:IsValid() and get_beam_entity(body):GetGUID() or "")
	tool:SetTargetPoint(self.held_local_point:Copy())
end

function META:UpdateBeam()
	local beam = self.beam
	local tool = self.Owner.tool_beam
	local body

	if tool.Target ~= "" then
		local target = objects.GetObjectByGUID(tool.Target)
		body = target:IsValid() and target.rigid_body or nil
	end

	if not (tool.Active and self.Owner.weapon:IsEquipped()) then
		if beam then beam:SetVisible(false) end

		return
	end

	local character = self.Owner:GetParent()
	local forward = character.character_pose.aim_rotation:GetForward()

	if body then
		self.beam_forward:Set(forward:Unpack())
	else
		local camera = character.camera
		self:UpdateBeamAim(camera and camera:GetViewPosition() or get_origin(character), forward)
	end

	local muzzle_transform = self.Owner.weapon:GetMuzzle().transform
	local muzzle = muzzle_transform:GetWorldPosition()
	local barrel = muzzle_transform:GetWorldRotation():GetForward()
	local start = self.beam_start
	start:Set(
		muzzle.x - barrel.x * BEAM_START_BACK,
		muzzle.y - barrel.y * BEAM_START_BACK,
		muzzle.z - barrel.z * BEAM_START_BACK
	)
	local finish = self.beam_end

	if body and body:IsValid() then
		local alpha = physics.GetInterpolationAlpha()
		local grab = body:GetInterpolatedOrigin(alpha) + body:GetInterpolatedRotation(alpha):VecMul(tool.TargetPoint)
		finish:Set(grab.x, grab.y, grab.z)
		local forward = self.beam_forward
		local reach = start:Distance(finish) * 0.5
		local control = self.beam_control
		control:Set(start.x + forward.x * reach, start.y + forward.y * reach, start.z + forward.z * reach)
		Beam.Quadratic(start, control, finish, self.beam_points)
	else
		finish:Set(self.beam_aim.x, self.beam_aim.y, self.beam_aim.z)
		Beam.Line(start, finish, self.beam_points)
	end

	if not beam then
		beam = Beam.New{
			Parent = muzzle_transform.Owner,
			Points = BEAM_POINTS,
			Ribbon = true,
			Material = Beam.CreateRibbonMaterial(BEAM_COLOR, BEAM_STRENGTH, vfx.GetTexture("trail"), {EmitsLight = false}),
		}
		self.beam = beam
	end

	local inverse = muzzle_transform:GetWorldMatrixInverse()
	local world_camera = render3d.GetCamera():GetPosition()
	local camera_x, camera_y, camera_z = inverse:TransformVectorUnpacked(world_camera.x, world_camera.y, world_camera.z)
	local points = self.beam_points

	for i = 1, BEAM_POINTS do
		local point = points[i]
		point:Set(inverse:TransformVectorUnpacked(point.x, point.y, point.z))
	end

	for i = 1, BEAM_POINTS do
		local point = points[i]
		local before = points[i > 1 and i - 1 or i]
		local after = points[i < BEAM_POINTS and i + 1 or i]
		local tx, ty, tz = after.x - before.x, after.y - before.y, after.z - before.z
		local vx, vy, vz = camera_x - point.x, camera_y - point.y, camera_z - point.z
		local sx, sy, sz = ty * vz - tz * vy, tz * vx - tx * vz, tx * vy - ty * vx
		local length = math.sqrt(sx * sx + sy * sy + sz * sz)

		if length < 1e-6 then sx, sy, sz, length = 1, 0, 0, 1 end

		local scale = math.max(BEAM_RADIUS, math.sqrt(vx * vx + vy * vy + vz * vz) * BEAM_MIN_PIXEL) / length
		sx, sy, sz = sx * scale, sy * scale, sz * scale
		self.beam_left[i]:Set(point.x - sx, point.y - sy, point.z - sz)
		self.beam_right[i]:Set(point.x + sx, point.y + sy, point.z + sz)
	end

	beam:SetStripPoints(self.beam_left, self.beam_right, 1, -0.2)
	beam:SetVisible(true)
end

function META:Release()
	if self.held_body then
		if self.held_body:IsValid() then
			self.held_body:SetCollisionGroup(self.held_original_group)
		end

		local character = self.held_character

		if character and character:IsValid() then character.ragdoll:Ungrab(self.held_body) end

		self.held_character = nil

		if self:CanHoldBody(self.held_body) then
			sync_body_rotation_to_transform(self.held_body)
		end
	end

	self.held_body = nil
	self.held_local_point = Vec3()
	self.held_distance = 0
	self.held_rotation_offset = Quat():Identity()
end

function META:AdjustHoldDistance(delta)
	self.held_distance = math.max(self.held_distance + delta * math.max(self.held_distance, self.ScrollMinDistance), 0)
end

function META:CanHoldBody(body)
	return body and
		body.IsValid and
		body:IsValid() and
		body.IsDynamic and
		body:IsDynamic()
end

function META:CanGrabBody(body)
	return body and
		body.IsValid and
		body:IsValid() and
		body.WorldGeometry ~= true and
		(
			not body:IsStatic() or
			body.BoxRagdoll or
			body.Owner.ragdoll_part or
			not body.Owner:GetTransient()
		)
end

function META:FreezeHeldBody()
	local body = self.held_body

	if not (body and body.IsValid and body:IsValid()) then
		self:Release()
		return
	end

	if body.Owner.ragdoll_part then
		local ragdoll = self.held_character.ragdoll
		self.block_grab_until_primary_release = true
		self:Release()
		ragdoll:Freeze(body)
		self.frozen_bodies[body] = true
		return
	end

	if body.SetVelocity then body:SetVelocity(Vec3()) end

	if body.SetAngularVelocity then body:SetAngularVelocity(Vec3()) end

	if body.SetMotionType then body:SetMotionType("static") end

	if body.Sleep then body:Sleep() end

	sync_body_rotation_to_transform(body)
	self.frozen_bodies[body] = true
	self.block_grab_until_primary_release = true
	self:Release()
end

function META:UnfreezeAll()
	for body in pairs(self.frozen_bodies) do
		if body:IsValid() then
			local part = body.Owner.ragdoll_part

			if part then
				part.Character.ragdoll:Unfreeze(body)
			else
				body:SetMotionType("dynamic")
				body:Wake()
			end
		end
	end

	self.frozen_bodies = table.weak("k")
end

function META:FindBody(cmd)
	local player = self.Owner:GetParent()
	local origin = get_origin(player)
	local movement = cmd.aim:GetForward() * self.GrabReach
	local hit = physics.Sweep(
		origin,
		movement,
		0,
		player,
		function(entity)
			local body = entity and entity.rigid_body

			if not self:CanGrabBody(body) then return false end

			if body.BoxRagdoll or entity.ragdoll_part then return true end

			return not entity.ragdoll and (body:IsStatic() or body:GetServerDynamic())
		end,
		AIM_OPTIONS
	)
	local body = hit and
		(
			hit.rigid_body or
			(
				hit.collider and
				hit.collider.GetBody and
				hit.collider:GetBody()
			)
			or
			(
				hit.entity and
				hit.entity.rigid_body
			)
		)
	local grab_point = hit and hit.point or nil
	trace_debug.Record(player, "physgun", origin, grab_point, hit and hit.entity)

	if not self:CanGrabBody(body) or not grab_point then return nil end

	return body, grab_point, hit
end

function META:TryAcquireBody(cmd)
	local body, grab_point, hit = self:FindBody(cmd)

	if not body then return false end

	local part = body.Owner.ragdoll_part
	local box_ragdoll = body.BoxRagdoll or part and part.Character.ragdoll.BoxRagdoll and part.Character.ragdoll

	if box_ragdoll and not box_ragdoll.landed then
		self.held_character = box_ragdoll.Owner
		body = box_ragdoll:GrabBox(body)

		if body:IsStatic() then body:SetMotionType("dynamic") end
	elseif part then
		self.held_character = part.Character
		part.Character.ragdoll:Unfreeze(body)
		part.Character.ragdoll:Grab(body)
	elseif body:IsStatic() then
		body:SetMotionType("dynamic")
	end

	self.held_body = body
	self.held_original_group = body:GetCollisionGroup()
	body:SetCollisionGroup(usercmd.HELD_COLLISION_GROUP)
	self.held_local_point = body:GetRotation():GetConjugated():VecMul(grab_point - body:GetOriginPosition())
	self.held_distance = hit.distance or 0
	self.held_rotation_offset = (cmd.aim:GetConjugated() * body:GetRotation()):GetNormalized()

	if body.SetGrounded then body:SetGrounded(false) end

	if body.Wake then body:Wake() end

	return true
end

function META:UpdateHeldBody(dt, cmd)
	local body = self.held_body

	if not self:CanHoldBody(body) then
		self:Release()
		return
	end

	local origin = get_origin(self.Owner:GetParent())
	local target_position = origin + cmd.aim:GetForward() * self.held_distance
	local grab_position = body:GetOriginPosition() + body:GetRotation():VecMul(self.held_local_point)
	local offset = target_position - grab_position
	local offset_length = offset:GetLength()
	local target_velocity = Vec3()

	if offset_length > 0.0001 then
		target_velocity = offset / offset_length * math.min(self.MaxHoldLinearSpeed, offset_length * self.PositionStrength)
	end

	local linear_response = clamp01(dt * self.VelocityResponse)
	local current_velocity = body:GetVelocity():Copy()
	body:SetVelocity(current_velocity + (target_velocity - current_velocity) * linear_response)

	if not self.held_character then
		local target_rotation = (cmd.aim * self.held_rotation_offset):GetNormalized()

		if usercmd.HasButton(cmd, BUTTON.SPRINT) then
			local angles = target_rotation:GetAngles()
			local step = self.SnapAngle
			angles.x = math.round(angles.x / step) * step
			angles.y = math.round(angles.y / step) * step
			angles.z = math.round(angles.z / step) * step
			target_rotation = Quat():SetAngles(angles)
		end

		local target_angular = get_angular_target(body:GetRotation(), target_rotation, self.RotationStrength)
		local current_angular = body:GetAngularVelocity():Copy()
		body:SetAngularVelocity(current_angular + (target_angular - current_angular) * clamp01(dt * self.AngularResponse))
	end

	if body.SetGrounded then body:SetGrounded(false) end

	if body.Wake then body:Wake() end
end

local rotate_delta = {x = 0, y = 0}

function META:OnWeaponPredictThink(dt, cmd)
	local weapon = self.Owner.weapon
	local tool = self.Owner.tool_beam
	local held = tool.Target ~= ""

	if not weapon:IsPrimaryDown(cmd) then
		if not usercmd.HasButton(cmd, weapon:GetPrimaryButton()) then
			self.block_grab_until_primary_release = false
		end

		tool:SetActive(false)
		tool:SetTarget("")
		return
	end

	if held and weapon:WasSecondaryPressed(cmd) then
		self.block_grab_until_primary_release = true
	end

	if self.block_grab_until_primary_release then
		tool:SetActive(false)
		tool:SetTarget("")
		return
	end

	tool:SetActive(true)

	if held then
		local target = objects.GetObjectByGUID(tool.Target)

		if not target:IsValid() then tool:SetTarget("") end

		return
	end

	local body, grab_point = self:FindBody(cmd)

	if body then
		tool:SetTarget(body.Owner:GetGUID())
		tool:SetTargetPoint(body:GetRotation():GetConjugated():VecMul(grab_point - body:GetOriginPosition()))
	end
end

function META:OnWeaponThink(dt, cmd)
	self:Think(dt, cmd)
	self:SyncBeam()
end

function META:Think(dt, cmd)
	local weapon = self.Owner.weapon
	local pose = self.Owner:GetParent().character_pose

	if usercmd.HasButton(cmd, BUTTON.ACTIVE) and usercmd.WasPressed(cmd, BUTTON.RELOAD) then
		self:UnfreezeAll()
	end

	if not weapon:IsPrimaryDown(cmd) then
		if not usercmd.HasButton(cmd, weapon:GetPrimaryButton()) then
			self.block_grab_until_primary_release = false
		end

		self.beam_on = false
		self:Release()
		pose:SetHolding(false)
		return
	end

	if
		self.held_body and
		(
			cmd.rotate_x ~= 0 or
			cmd.rotate_y ~= 0
		)
		and
		self:CanHoldBody(self.held_body)
	then
		rotate_delta.x = cmd.rotate_x * self.RotateSensitivity
		rotate_delta.y = cmd.rotate_y * self.RotateSensitivity
		self.held_rotation_offset = rotate_offset_relative_to_camera(self.held_rotation_offset, cmd.aim, rotate_delta)
	end

	if self.held_body and weapon:WasSecondaryPressed(cmd) then
		self.beam_on = false
		self:FreezeHeldBody()
		pose:SetHolding(false)
		return
	end

	if self.block_grab_until_primary_release then
		self.beam_on = false
		return
	end

	self.beam_on = true
	self.beam_forward:Set(cmd.aim:GetForward():Unpack())

	if not self.held_body and not self:TryAcquireBody(cmd) then
		self:UpdateBeamAim(get_origin(self.Owner:GetParent()), cmd.aim:GetForward())
		return
	end

	if cmd.scroll ~= 0 then self:AdjustHoldDistance(cmd.scroll * self.ScrollStep) end

	self:UpdateHeldBody(dt, cmd)
	pose:SetHolding(self.held_body ~= nil)
end

function META:OnWeaponHolster()
	self.beam_on = false
	self:Release()
	self:SyncBeam()
	self.Owner:GetParent().character_pose:SetHolding(false)
end

function META:OnWeaponCharacterModeChanged()
	self:Release()
end

function META:OnRemove()
	beam_owners[self] = nil

	if self.beam then self.beam:Remove() end

	self:Release()
end

if RENDER_3D then
	event.AddListener(
		"PreFrame",
		"weapon_physgun_beam",
		function()
			for physgun in pairs(beam_owners) do
				physgun:UpdateBeam()
			end
		end,
		{priority = 50}
	)
end

return META:Register()
]=====],
}
