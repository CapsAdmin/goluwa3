local ffi = require("ffi")
local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local pvars = import("goluwa/cli/pvars.lua")
local Entity = import("goluwa/entities/entity.lua")
local spatial = import("goluwa/entities/spatial.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Collider = import("goluwa/physics/collider.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local body_rows = import("goluwa/physics/body_rows.lua")
local remote = import("goluwa/physics/remote.lua")
local constraints = import("goluwa/physics/constraints.lua")
local wire = import("goluwa/physics/wire.lua")
local META = objects.CreateTemplate("rigid_body")
-- found by where it is through goluwa/entities/spatial.lua
META.SpatialIndexed = true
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
-- goes up when a static body is added, removed, moved or changes shape, for what keeps answers about them (navigation)
RigidBody.StaticVersion = 0

local function mark_static_changed()
	RigidBody.StaticVersion = RigidBody.StaticVersion + 1
end

-- fields the mirror wrote that the physics state has not received yet; a job that finishes before it does must not overwrite them
local WRITTEN_POSITION = 1
local WRITTEN_ROTATION = 2
local WRITTEN_VELOCITY = 4
local WRITTEN_ANGULAR_VELOCITY = 8
local WRITTEN_PREVIOUS_POSITION = 16
local WRITTEN_PREVIOUS_ROTATION = 32
local WRITTEN_ACTIVITY = 64
local WRITTEN_GROUNDED = 128
local WRITTEN_POSE = WRITTEN_POSITION + WRITTEN_ROTATION + WRITTEN_PREVIOUS_POSITION + WRITTEN_PREVIOUS_ROTATION
local WRITTEN_MOTION = WRITTEN_VELOCITY + WRITTEN_ANGULAR_VELOCITY

local function mark_written(self, fields)
	if self.WrittenFields == 0 then
		local written = remote.written_bodies
		written[#written + 1] = self
	end

	self.WrittenFields = bit.bor(self.WrittenFields, fields)
end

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
		local is_sent_by_callback = (key == "Shape" or key == "Shapes") and value ~= self[key]
		base_set(self, value)

		if self.Handle and not is_sent_by_callback then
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

function META:OnCreate()
	local handle = remote.NewHandle(self)
	self.RowHandle = handle
	self.SimRow = body_rows.Reset(remote.GetRow(handle))
	self.WrittenFields = 0
	RigidBody.OnCreate(self)
end

function META:Initialize()
	RigidBody.Initialize(self)
	self.TransformDirty = false
	self.WasStatic = self.MotionType == "static"

	if self.Owner.transform then self:ApplyPose(self:GetTransformPose()) end

	self.StepStartPosition:CopyFrom(self.Position)
	self.StepStartRotation:CopyFrom(self.Rotation)
	-- the physics state has no body on this row yet, so it can be written while a job runs
	ffi.copy(self.SimRow, self.PrivateRow, body_rows.SHARED_SIZE)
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

	constraints.OnBodyRemoved(self)
	remote.FreeHandle(self.RowHandle)
	self.Handle = nil
	self:UpdateMovable(true)

	if self.MotionType == "static" then
		mark_static_changed()
	else
		RigidBody.OnActivityChanged(self)
	end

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
	local static = self.MotionType == "static"

	if static ~= self.WasStatic then
		self.WasStatic = static
		mark_static_changed()
	end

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
	if self.MotionType == "static" then mark_static_changed() end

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

	if self.Handle then
		mark_written(self, WRITTEN_POSE)
		remote.Send("apply_pose", self.Handle, x, y, z, qx, qy, qz, qw)
	end
end

function META:SetPosition(vec)
	RigidBody.SetPosition(self, vec)

	if self.Handle then
		mark_written(self, WRITTEN_POSITION)
		remote.Send("position", self.Handle, vec.x, vec.y, vec.z)
	end
end

function META:SetRotation(quat)
	RigidBody.SetRotation(self, quat)

	if self.Handle then
		mark_written(self, WRITTEN_ROTATION)
		remote.Send("rotation", self.Handle, quat.x, quat.y, quat.z, quat.w)
	end
end

function META:SetVelocity(vec)
	RigidBody.SetVelocity(self, vec)

	if self.Handle then
		mark_written(self, WRITTEN_VELOCITY)
		remote.Send("velocity", self.Handle, vec.x, vec.y, vec.z)
	end
end

function META:SetAngularVelocity(vec)
	RigidBody.SetAngularVelocity(self, vec)

	if self.Handle then
		mark_written(self, WRITTEN_ANGULAR_VELOCITY)
		remote.Send("angular_velocity", self.Handle, vec.x, vec.y, vec.z)
	end
end

function META:SetPreviousPosition(vec)
	RigidBody.SetPreviousPosition(self, vec)

	if self.Handle then
		mark_written(self, WRITTEN_PREVIOUS_POSITION)
		remote.Send("previous_position", self.Handle, vec.x, vec.y, vec.z)
	end
end

function META:SetPreviousRotation(quat)
	RigidBody.SetPreviousRotation(self, quat)

	if self.Handle then
		mark_written(self, WRITTEN_PREVIOUS_ROTATION)
		remote.Send("previous_rotation", self.Handle, quat.x, quat.y, quat.z, quat.w)
	end
end

-- where a dynamic body is drawn from until the next step is taken
function META:SetStepStart(position, rotation)
	self.StepStartPosition:CopyFrom(position)
	self.StepStartRotation:CopyFrom(rotation)
end

function META:Teleport(position, rotation)
	RigidBody.Teleport(self, position, rotation)
	self:SetStepStart(position, rotation)

	if self.Handle then
		mark_written(self, WRITTEN_POSE + WRITTEN_MOTION)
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
end

function META:SetTraceOwner(owner)
	self.TraceOwner = owner

	if self.Handle then
		remote.Send("set", self.Handle, "TraceOwner", remote.GetOwnerId(owner))
	end
end

-- applied here as well so the mirror moves before the physics state answers; the base angular half is called directly so it is not sent twice.
-- A body removed this frame has no handle and is no longer pushed: code that pushes what it hit after damaging it holds a removed body
function META:ApplyImpulse(impulse, world_pos)
	if not (self.Handle and self:HasSolverMass()) then return self end

	RigidBody.ApplyImpulse(self, impulse)
	mark_written(self, WRITTEN_VELOCITY)

	if world_pos then
		RigidBody.ApplyAngularImpulse(self, (world_pos - self.Position):GetCross(impulse))
		mark_written(self, WRITTEN_ANGULAR_VELOCITY)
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
	if not (self.Handle and self:HasSolverMass()) then return self end

	RigidBody.ApplyAngularImpulse(self, world_impulse)
	mark_written(self, WRITTEN_ANGULAR_VELOCITY)
	remote.Send("angular_impulse", self.Handle, world_impulse.x, world_impulse.y, world_impulse.z)
	return self
end

function META:ApplyForce(force, world_pos)
	if world_pos then
		return self:ApplyForceAt(force.x, force.y, force.z, world_pos.x, world_pos.y, world_pos.z)
	end

	if not (self.Handle and self:HasSolverMass()) then return self end

	if not self.Awake then self:Wake() end

	remote.Send("force", self.Handle, force.x, force.y, force.z, false)
	return self
end

function META:ApplyForceAt(fx, fy, fz, px, py, pz)
	if not (self.Handle and self:HasSolverMass()) then return self end

	if not self.Awake then self:Wake() end

	remote.Send("force", self.Handle, fx, fy, fz, true, px, py, pz)
	return self
end

function META:ApplyTorque(torque)
	if not (self.Handle and self:HasSolverMass()) then return self end

	if not self.Awake then self:Wake() end

	remote.Send("torque", self.Handle, torque.x, torque.y, torque.z)
	return self
end

META.AddForce = META.ApplyForce
META.AddTorque = META.ApplyTorque
META.AddImpulse = META.ApplyImpulse

function META:Wake()
	RigidBody.Wake(self)

	if self.Handle then
		mark_written(self, WRITTEN_ACTIVITY)
		remote.Send("wake", self.Handle)
	end
end

function META:Sleep()
	local was_awake = self.Awake
	RigidBody.Sleep(self)

	if self.Handle then
		mark_written(
			self,
			WRITTEN_ACTIVITY + WRITTEN_MOTION + WRITTEN_PREVIOUS_POSITION + WRITTEN_PREVIOUS_ROTATION
		)
		remote.Send("sleep", self.Handle)
	end

	if was_awake then self:InvalidateTransform() end
end

function META:SetGrounded(grounded)
	RigidBody.SetGrounded(self, grounded)

	if self.Handle then
		mark_written(self, WRITTEN_GROUNDED)
		remote.Send("grounded", self.Handle, grounded)
	end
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
		transform.InterpolatedFrame = nil

		if self.Owner.spatial_indexed then spatial.NoteMoved(self.Owner) end

		local visual = self.Owner.visual

		if visual then visual.Library.Loosen(visual) end

		transform:InvalidateChildWorldMatrices()
	end
end

do
	local band = bit.band

	local function copy_vec3(to, from)
		to.x, to.y, to.z = from.x, from.y, from.z
	end

	local function copy_quat(to, from)
		to.x, to.y, to.z, to.w = from.x, from.y, from.z, from.w
	end

	-- called for the bodies a taken job moved or changed, while the physics thread is idle
	local CONTINUOUS_DISTANCE = 1e-3
	local CONTINUOUS_ROTATION_DOT = 0.99999

	-- a draw_alpha keeps the pose it draws now as the start of the interpolation; not for a body that was moved elsewhere before the step, which starts from there
	local function start_from_drawn_pose(self, row, draw_alpha)
		local start, position = self.StepStartPosition, self.Position
		local row_start = row.step_start_position

		if
			math.abs(row_start.x - position.x) > CONTINUOUS_DISTANCE or
			math.abs(row_start.y - position.y) > CONTINUOUS_DISTANCE or
			math.abs(row_start.z - position.z) > CONTINUOUS_DISTANCE
		then
			return false
		end

		start.x = start.x + (position.x - start.x) * draw_alpha
		start.y = start.y + (position.y - start.y) * draw_alpha
		start.z = start.z + (position.z - start.z) * draw_alpha
		local start_rotation, rotation = self.StepStartRotation, self.Rotation
		local row_rotation = row.step_start_rotation

		if
			math.abs(
				row_rotation.x * rotation.x + row_rotation.y * rotation.y + row_rotation.z * rotation.z + row_rotation.w * rotation.w
			) < CONTINUOUS_ROTATION_DOT
		then
			copy_quat(start_rotation, row_rotation)
		else
			copy_quat(start_rotation, start_rotation:Interpolate(rotation, draw_alpha))
		end

		return true
	end

	function META:ApplyState(draw_alpha)
		local row = self.SimRow
		local written = self.WrittenFields

		if
			not draw_alpha or
			not self.Awake or
			written ~= 0 or
			not start_from_drawn_pose(self, row, draw_alpha)
		then
			copy_vec3(self.StepStartPosition, row.step_start_position)
			copy_quat(self.StepStartRotation, row.step_start_rotation)
		end

		if band(written, WRITTEN_POSITION) == 0 then
			copy_vec3(self.Position, row.position)
		end

		if band(written, WRITTEN_ROTATION) == 0 then
			copy_quat(self.Rotation, row.rotation)
		end

		if band(written, WRITTEN_VELOCITY) == 0 then
			copy_vec3(self.Velocity, row.velocity)
		end

		if band(written, WRITTEN_ANGULAR_VELOCITY) == 0 then
			copy_vec3(self.AngularVelocity, row.angular_velocity)
		end

		if band(written, WRITTEN_PREVIOUS_POSITION) == 0 then
			copy_vec3(self.PreviousPosition, row.previous_position)
		end

		if band(written, WRITTEN_PREVIOUS_ROTATION) == 0 then
			copy_quat(self.PreviousRotation, row.previous_rotation)
		end

		copy_vec3(self.GroundNormal, row.ground_normal)
		self.SubmergedFraction = row.submerged_fraction
		local was_awake = self.Awake

		if band(written, WRITTEN_ACTIVITY) == 0 then
			self.Awake = row.awake ~= 0
			self.SleepTimer = row.sleep_timer
		end

		if band(written, WRITTEN_GROUNDED) == 0 then
			self.Grounded = row.grounded ~= 0
			self.GroundEntity = remote.GetOwner(row.ground_owner)
			self.GroundBody = remote.bodies[row.ground_handle]
		end

		if was_awake ~= self.Awake then
			RigidBody.OnActivityChanged(self)

			if not self.Awake then self:InvalidateTransform() end
		end

		self:WriteToTransform()
	end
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
		transform:BeginChanges()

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

		transform:EndChanges()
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
	self.shape_model_loading = true
	local load_id = self.shape_load_id

	local function finish()
		self.shape_model_loading = nil
		self.Owner:CallLocalEvent("OnShapeModelLoaded", self)
	end

	import("goluwa/render3d/model/loader.lua").LoadModel(
		path,
		function(model)
			if not self:IsValid() or self.shape_load_id ~= load_id then return end

			if not model.physics or not model.physics.children[1] then
				self.shape_model_missing = true
				wlog("rigid_body: %s has no collision data", path)

				if self.RequireShapeModel then self:SkipMissingShapeModel() end

				finish()
				return
			end

			self.shape_model_missing = nil
			local children = model.physics.children
			self.shape_model_static = self.MotionType == "static"

			for key, value in pairs(model.physics.body or {}) do
				self["Set" .. key](self, value)
			end

			-- hulls come around the model's center of mass when it has one; the body keeps them where the model draws
			local center_of_mass = model.physics.center_of_mass or Vec3(0, 0, 0)
			local scale = self.Owner.transform and self.Owner.transform.temp_scale

			local function scaled(offset)
				return scale and
					Vec3(offset.x * scale.x, offset.y * scale.y, offset.z * scale.z) or
					offset
			end

			if self.shape_model_static then
				self:SetCenterOffset(model.physics.center_of_mass and scaled(center_of_mass) or nil)
			else
				local center
				children, center = RigidBody.CenterChildren(model.physics.children)

				if not children[1] then
					self.shape_model_missing = true
					wlog("rigid_body: %s has no usable collision hulls", path)

					if self.RequireShapeModel then self:SkipMissingShapeModel() end

					finish()
					return
				end

				self:SetCenterOffset(scaled(center + center_of_mass))
			end

			self:SetShapes(children)

			if self.Owner.transform then self:SynchronizeFromTransform() end

			if self.sleep_after_shapes then
				self.sleep_after_shapes = nil
				self:Sleep()
			end

			finish()
		end,
		nil,
		function(err)
			if not self:IsValid() or self.shape_load_id ~= load_id then return end

			wlog("rigid_body: failed to load collision model %s: %s", path, tostring(err))
			finish()
		end,
		self.ShapeModelConfig
	)
end

function META:IsLoadingShapeModel()
	return self.shape_model_loading == true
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
