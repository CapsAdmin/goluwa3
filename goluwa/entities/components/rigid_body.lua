local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local pvars = import("goluwa/cli/pvars.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Collider = import("goluwa/physics/collider.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local body_rows = import("goluwa/physics/body_rows.lua")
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

-- the pose and velocities of the mirror are views into the row the physics state simulates, the rest of its fields are its own
function META:OnCreate()
	local handle = remote.NewHandle(self)
	local row = body_rows.Reset(remote.GetRow(handle))
	self.RowHandle = handle
	self.Row = row
	body_rows.Bind(self, row, body_rows.SHARED_FIELDS)
	RigidBody.OnCreate(self)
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
	self.Handle = self.RowHandle
	remote.Send("create", self.Handle, remote.GetOwnerId(self.Owner), props)
end

function META:OnRemove()
	if self.Handle then remote.Send("remove", self.Handle) end

	remote.FreeHandle(self.RowHandle)
	self.Handle = nil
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

-- writes to the pose and velocities land in the shared row directly; only what the physics state keeps in Lua (activity, accumulated forces, impulses through its own mass) is sent
function META:SynchronizeFromTransform()
	self:ApplyPose(self:GetTransformPose())
end

function META:SetTraceOwner(owner)
	self.TraceOwner = owner

	if self.Handle then
		remote.Send("set", self.Handle, "TraceOwner", remote.GetOwnerId(owner))
	end
end

function META:ApplyImpulse(impulse, world_pos)
	if not self:HasSolverMass() then return self end

	if not self.Awake then RigidBody.Wake(self) end

	if world_pos then
		remote.Request(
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
		remote.Request("impulse", self.Handle, impulse.x, impulse.y, impulse.z, false)
	end

	return self
end

function META:ApplyAngularImpulse(world_impulse)
	if not self:HasSolverMass() then return self end

	if not self.Awake then RigidBody.Wake(self) end

	remote.Request("angular_impulse", self.Handle, world_impulse.x, world_impulse.y, world_impulse.z)
	return self
end

function META:ApplyForce(force, world_pos)
	if world_pos then
		return self:ApplyForceAt(force.x, force.y, force.z, world_pos.x, world_pos.y, world_pos.z)
	end

	if not self:HasSolverMass() then return self end

	if not self.Awake then self:Wake() end

	remote.Send("force", self.Handle, force.x, force.y, force.z, false)
	return self
end

function META:ApplyForceAt(fx, fy, fz, px, py, pz)
	if not self:HasSolverMass() then return self end

	if not self.Awake then self:Wake() end

	remote.Send("force", self.Handle, fx, fy, fz, true, px, py, pz)
	return self
end

function META:ApplyTorque(torque)
	if not self:HasSolverMass() then return self end

	if not self.Awake then self:Wake() end

	remote.Send("torque", self.Handle, torque.x, torque.y, torque.z)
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

-- called for the bodies the last step moved or changed: the vectors are already in the row, the flags the physics state keeps in Lua are copied here
function META:ApplyState()
	local row = self.Row
	local was_awake = self.Awake
	self.Awake = row.awake ~= 0
	self.Grounded = row.grounded ~= 0
	self.GroundEntity = remote.GetOwner(row.ground_owner)
	self.GroundBody = remote.bodies[row.ground_handle]
	self.SubmergedFraction = row.submerged_fraction
	self.SleepTimer = row.sleep_timer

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
