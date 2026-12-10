local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local pvars = import("goluwa/cli/pvars.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Collider = import("goluwa/physics/collider.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local remote = import("goluwa/physics/remote.lua")
local wire = import("goluwa/physics/wire.lua")
local META = objects.CreateTemplate("rigid_body")
META.Base = RigidBody

local function client_motion_type(motion_type)
	if motion_type == "dynamic" then return "kinematic" end

	return motion_type
end

META.Network = {
	MotionType = {"string", 0.5, "reliable", client = client_motion_type},
	ServerDynamic = {"boolean", 0.5, "reliable"},
	Shape = {"shape", 0.5, "reliable"},
	ShapeModelPath = {"string", 0.5, "reliable"},
	CenterOffset = {"vec3", 0.5, "reliable"},
	Density = {"number", 0.5, "reliable"},
	Mass = {"number", 0.5, "reliable"},
	AutomaticMass = {"boolean", 0.5, "reliable"},
	GravityScale = {"number", 0.5, "reliable"},
	Friction = {"number", 0.5, "reliable"},
	Restitution = {"number", 0.5, "reliable"},
	LockRotation = {"boolean", 0.5, "reliable"},
	CollisionEnabled = {"boolean", 0.5, "reliable"},
	CollisionGroup = {"number", 0.5, "reliable"},
	CollisionMask = {"number", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("ShapeModelPath", "", {callback = "LoadShapeModel", asset = "models"})
META:GetSet("ShapeModelConfig", nil, {type = "table", callback = "LoadShapeModel"})
-- map placed props whose model has no collision get none instead of the default box, which would start them stuck in what they were placed on
META:GetSet("RequireShapeModel", false, {callback = "OnRequireShapeModelChanged"})
META:EndStorable()
local LOCAL_PROPERTIES = {
	Grounded = true,
	GroundEntity = true,
	GroundBody = true,
	GroundRollingFriction = true,
}

local function pack_shape_entry(entry)
	if not Collider.IsShapeDefinition(entry) then return wire.Pack(entry) end

	local packed = {
		Shape = wire.Pack(Collider.GetShapeFromDefinition(entry)),
		Position = wire.Pack(entry.Position or entry.position),
		Rotation = wire.Pack(entry.Rotation or entry.rotation),
	}

	for _, key in ipairs(Collider.GetDataKeys()) do
		if entry[key] ~= nil then packed[key] = wire.Pack(entry[key]) end
	end

	return packed
end

local function pack_property(key, value)
	if value == nil then return nil end

	if key == "Shapes" then
		local out = {}

		for i, entry in ipairs(value) do
			out[i] = pack_shape_entry(entry)
		end

		return out
	end

	if key == "Shape" then return pack_shape_entry(value) end

	return wire.Pack(value)
end

local function get_forwarded_properties()
	local out = {}

	for name, info in pairs(RigidBody.objects_variables) do
		if not LOCAL_PROPERTIES[name] then out[#out + 1] = info end
	end

	table.sort(out, function(a, b)
		return a.order < b.order
	end)

	return out
end

local FORWARDED = get_forwarded_properties()

for _, info in ipairs(FORWARDED) do
	local base_set = RigidBody[info.set_name]
	local key = info.var_name
	META[info.set_name] = function(self, value)
		base_set(self, value)

		if self.Handle then
			remote.Send("set", self.Handle, key, pack_property(key, self[key]))
		end

		return self
	end
end

function META:GetTransformPose()
	local transform = self.Owner.transform
	local position = transform:GetPosition()
	local rotation = transform:GetRotation()
	local parent_x, parent_y, parent_z = transform:GetParentOffset()
	return position.x + parent_x,
	position.y + parent_y,
	position.z + parent_z,
	rotation.x,
	rotation.y,
	rotation.z,
	rotation.w
end

function META:Initialize()
	RigidBody.Initialize(self)
	self.TransformDirty = false

	if self.Owner.transform then self:ApplyPose(self:GetTransformPose()) end

	self.StepStartPosition:CopyFrom(self.Position)
	self.StepStartRotation:CopyFrom(self.Rotation)
	local props = {}

	for _, info in ipairs(FORWARDED) do
		local key = info.var_name
		props[key] = pack_property(key, self[key])
	end

	props.ColliderScale = wire.Pack(self:GetColliderScale())
	props.TraceOwner = remote.GetOwnerId(self.TraceOwner)
	self.Handle = remote.NewHandle(self)
	local x, y, z, qx, qy, qz, qw = 0, 0, 0, 0, 0, 0, 1

	if self.Owner.transform then
		x, y, z, qx, qy, qz, qw = self:GetTransformPose()
	end

	remote.Send(
		"create",
		self.Handle,
		remote.GetOwnerId(self.Owner),
		props,
		x,
		y,
		z,
		qx,
		qy,
		qz,
		qw
	)
end

function META:OnRemove()
	if self.Handle then
		remote.Send("remove", self.Handle)
		remote.FreeHandle(self.Handle)
		self.Handle = nil
	end

	self:UpdateMovable(true)

	if self.MotionType ~= "static" then RigidBody.OnActivityChanged(self) end

	if self.WorldGeometry then
		self.WorldGeometry = false
		RigidBody.OnWorldGeometryChanged(self)
	end
end

function META:OnMotionTypeChanged()
	if
		self.ShapeModelPath ~= "" and
		self.shape_model_static ~= nil and
		self.shape_model_static ~= (
			self.MotionType == "static"
		)
	then
		self:LoadShapeModel()
	end

	RigidBody.OnMotionTypeChanged(self)
	event.Call("RigidBodyMotionTypeChanged", self)
end

function META:GetColliderScale()
	local transform = self.Owner and self.Owner.transform
	local scale = transform and transform.temp_scale

	if scale and scale.x == 1 and scale.y == 1 and scale.z == 1 then return nil end

	return scale
end

-- shapes are edited in place (crouching resizes the capsule), so a geometry change sends them again
function META:OnGeometryChanged()
	RigidBody.OnGeometryChanged(self)

	if self.Handle then
		remote.Send(
			"geometry",
			self.Handle,
			pack_property("Shape", self.Shape),
			pack_property("Shapes", self.Shapes),
			wire.Pack(self:GetColliderScale())
		)
	end
end

function META:MarkTransformDirty()
	if self.TransformDirty or self.WritingTransform or not self.Handle then
		return
	end

	self.TransformDirty = true
	local dirty = remote.dirty_bodies
	dirty[#dirty + 1] = self
end

function META:SendPose()
	self.TransformDirty = false

	if not self.Handle or not self.Owner.transform then return end

	remote.Send("pose", self.Handle, self:GetTransformPose())
end

function META:SynchronizeFromTransform()
	local x, y, z, qx, qy, qz, qw = self:GetTransformPose()
	self:ApplyPose(x, y, z, qx, qy, qz, qw)
	remote.Send("apply_pose", self.Handle, x, y, z, qx, qy, qz, qw)
end

function META:SetPreviousPosition(vec)
	RigidBody.SetPreviousPosition(self, vec)
	remote.SendVec3("previous_position", self.Handle, vec)
end

function META:SetPreviousRotation(quat)
	RigidBody.SetPreviousRotation(self, quat)
	remote.Send("previous_rotation", self.Handle, quat.x, quat.y, quat.z, quat.w)
end

function META:Teleport(position, rotation)
	RigidBody.Teleport(self, position, rotation)
	remote.Send(
		"teleport",
		self.Handle,
		position.x,
		position.y,
		position.z,
		rotation.x,
		rotation.y,
		rotation.z,
		rotation.w
	)
end

function META:SetTraceOwner(owner)
	self.TraceOwner = owner

	if self.Handle then
		remote.Send("set", self.Handle, "TraceOwner", remote.GetOwnerId(owner))
	end
end

function META:SetVelocity(vec)
	RigidBody.SetVelocity(self, vec)
	remote.SendVec3("velocity", self.Handle, vec)
end

function META:SetAngularVelocity(vec)
	RigidBody.SetAngularVelocity(self, vec)
	remote.SendVec3("angular_velocity", self.Handle, vec)
end

function META:SetPosition(vec)
	RigidBody.SetPosition(self, vec)
	remote.SendVec3("position", self.Handle, vec)
end

function META:SetRotation(quat)
	RigidBody.SetRotation(self, quat)
	remote.Send("rotation", self.Handle, quat.x, quat.y, quat.z, quat.w)
end

function META:ApplyImpulse(impulse, world_pos)
	RigidBody.ApplyImpulse(self, impulse, world_pos)

	if world_pos then
		remote.Send(
			"impulse",
			self.Handle,
			impulse.x,
			impulse.y,
			impulse.z,
			true,
			world_pos.x,
			world_pos.y,
			world_pos.z
		)
	else
		remote.Send("impulse", self.Handle, impulse.x, impulse.y, impulse.z, false)
	end

	return self
end

function META:ApplyAngularImpulse(world_impulse)
	RigidBody.ApplyAngularImpulse(self, world_impulse)
	remote.SendVec3("angular_impulse", self.Handle, world_impulse)
	return self
end

function META:ApplyForce(force, world_pos)
	if world_pos then
		return self:ApplyForceAt(force.x, force.y, force.z, world_pos.x, world_pos.y, world_pos.z)
	end

	RigidBody.ApplyForce(self, force)
	remote.Send("force", self.Handle, force.x, force.y, force.z, false)
	return self
end

function META:ApplyForceAt(fx, fy, fz, px, py, pz)
	RigidBody.ApplyForceAt(self, fx, fy, fz, px, py, pz)
	remote.Send("force", self.Handle, fx, fy, fz, true, px, py, pz)
	return self
end

function META:ApplyTorque(torque)
	RigidBody.ApplyTorque(self, torque)
	remote.SendVec3("torque", self.Handle, torque)
	return self
end

META.AddForce = META.ApplyForce
META.AddTorque = META.ApplyTorque
META.AddImpulse = META.ApplyImpulse

function META:Wake()
	RigidBody.Wake(self)

	if self.Handle then remote.Send("wake", self.Handle) end
end

function META:Sleep()
	local was_awake = self.Awake
	RigidBody.Sleep(self)

	if self.Handle then remote.Send("sleep", self.Handle) end

	if was_awake then self:InvalidateTransform() end
end

function META:SetGrounded(grounded)
	RigidBody.SetGrounded(self, grounded)

	if self.Handle then remote.Send("grounded", self.Handle, grounded) end
end

function META:IgnoreCollisionWith(body)
	RigidBody.IgnoreCollisionWith(self, body)
	remote.Send("ignore", self.Handle, body.Handle)
end

function META:RestoreCollisionWith(body)
	RigidBody.RestoreCollisionWith(self, body)
	remote.Send("restore", self.Handle, body.Handle)
end

function META:RefreshMassProperties()
	RigidBody.RefreshMassProperties(self)

	if self.Handle then remote.Send("refresh_mass", self.Handle) end
end

function META:InvalidateTransform()
	local transform = self.Owner.transform

	if transform then
		transform.LocalMatrixDirty = true
		transform.WorldMatrixDirty = true
		transform:InvalidateChildWorldMatrices()
	end
end

function META:ApplyState(state)
	local was_awake = self.Awake
	self.Position:CopyFrom(state.position)
	self.Rotation:CopyFrom(state.rotation)
	self.Velocity:CopyFrom(state.velocity)
	self.AngularVelocity:CopyFrom(state.angular_velocity)
	self.PreviousPosition:CopyFrom(state.previous_position)
	self.PreviousRotation:CopyFrom(state.previous_rotation)
	self.StepStartPosition:CopyFrom(state.step_start_position)
	self.StepStartRotation:CopyFrom(state.step_start_rotation)
	self.GroundNormal:CopyFrom(state.ground_normal)
	self.Awake = state.awake ~= 0
	self.Grounded = state.grounded ~= 0
	self.GroundEntity = remote.GetOwner(state.ground_owner)
	self.GroundBody = remote.bodies[state.ground_handle]
	self.SubmergedFraction = state.submerged_fraction
	self.SleepTimer = state.sleep_timer

	if was_awake ~= self.Awake then
		RigidBody.OnActivityChanged(self)

		if not self.Awake then self:InvalidateTransform() end
	end

	self:WriteToTransform()
end

do
	local center = Vec3()

	function META:WriteToTransform()
		local transform = self.Owner.transform

		if not transform then return end

		local position, rotation, offset = self.Position, self.Rotation, self.CenterOffset
		local parent_x, parent_y, parent_z = transform:GetParentOffset()
		local x, y, z = position.x - parent_x, position.y - parent_y, position.z - parent_z

		if offset then
			Quat.SetVecMul(center, rotation, offset)
			x, y, z = x - center.x, y - center.y, z - center.z
		end

		local transform_position = transform:GetPosition()
		local transform_rotation = transform:GetRotation()
		self.WritingTransform = true

		if
			transform_position.x ~= x or
			transform_position.y ~= y or
			transform_position.z ~= z
		then
			transform:SetPosition(Vec3(x, y, z))
		end

		if
			transform_rotation.x ~= rotation.x or
			transform_rotation.y ~= rotation.y or
			transform_rotation.z ~= rotation.z or
			transform_rotation.w ~= rotation.w
		then
			transform:SetRotation(rotation:Copy())
		end

		self.WritingTransform = false
	end
end

local interpolation = pvars.Setup2{
	key = "phys_interpolation",
	category = "Debug",
	group = "Physics",
	store = false,
	default = true,
	help = "draw dynamic bodies between their last two fixed steps. off draws them at the last step, which shows what the interpolation contributes (the player's step smoothing needs it too)",
}

function META:ShouldInterpolateTransform()
	return interpolation:Get() and self:IsDynamic() and self.Awake
end

function META:GetInterpolatedPosition(alpha)
	if not self:ShouldInterpolateTransform() then return self.Position end

	return self.StepStartPosition:GetLerped(math.clamp(alpha or 0, 0, 1), self.Position)
end

function META:GetInterpolatedOrigin(alpha)
	local position = self:GetInterpolatedPosition(alpha)
	local offset = self.CenterOffset

	if not offset then return position end

	return position - self:GetInterpolatedRotation(alpha):VecMul(offset)
end

function META:GetInterpolatedRotation(alpha)
	if not self:ShouldInterpolateTransform() then return self.Rotation end

	return self.StepStartRotation:Interpolate(self.Rotation, math.clamp(alpha or 0, 0, 1))
end

function META:SkipMissingShapeModel()
	self:SetMotionType("static")
	self:SetCollisionEnabled(false)
end

function META:OnRequireShapeModelChanged()
	if self.RequireShapeModel and self.shape_model_missing then
		self:SkipMissingShapeModel()
	end
end

function META:LoadShapeModel()
	local path = self.ShapeModelPath

	if path == "" then return end

	self.shape_load_id = (self.shape_load_id or 0) + 1
	local load_id = self.shape_load_id

	import("goluwa/render3d/model/loader.lua").LoadModel(
		path,
		function(model)
			if not self:IsValid() or self.shape_load_id ~= load_id then return end

			if not model.physics or not model.physics.children[1] then
				self.shape_model_missing = true
				wlog("rigid_body: %s has no collision data", path)

				if self.RequireShapeModel then self:SkipMissingShapeModel() end

				return
			end

			self.shape_model_missing = nil
			local children = model.physics.children
			self.shape_model_static = self.MotionType == "static"

			for key, value in pairs(model.physics.body or {}) do
				self["Set" .. key](self, value)
			end

			if self.shape_model_static then
				self:SetCenterOffset(nil)
			else
				local center
				children, center = RigidBody.CenterChildren(model.physics.children)

				if not children[1] then
					self.shape_model_missing = true
					wlog("rigid_body: %s has no usable collision hulls", path)

					if self.RequireShapeModel then self:SkipMissingShapeModel() end

					return
				end

				local scale = self.Owner.transform and self.Owner.transform.temp_scale
				self:SetCenterOffset(
					scale and
						Vec3(center.x * scale.x, center.y * scale.y, center.z * scale.z) or
						center
				)
			end

			self:SetShapes(children)

			if self.Owner.transform then self:SynchronizeFromTransform() end

			if self.sleep_after_shapes then
				self.sleep_after_shapes = nil
				self:Sleep()
			end
		end,
		nil,
		function(err)
			wlog("rigid_body: failed to load collision model %s: %s", path, tostring(err))
		end,
		self.ShapeModelConfig
	)
end

-- shapes set from code are objects a scene can not store; a body without one builds its colliders from data
function META:ShouldSerialize()
	return self.ShapeModelPath ~= "" or self.Shape == nil and self.Shapes == nil
end

function META:OnDeserialized()
	self.sleep_after_shapes = true
	self:SetAwake(false)
	self:Sleep()
end

META:Register()
Entity.RegisterComponent("rigid_body", META)
return META
