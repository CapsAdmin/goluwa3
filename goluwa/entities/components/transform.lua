local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Ang3 = import("goluwa/structs/ang3.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local AABB = import("goluwa/structs/aabb.lua")
local system = import("goluwa/system.lua")
local memcmp = import("goluwa/bindings/memory.lua").memcmp
local spatial = import("goluwa/entities/spatial.lua")
local pose_version = import("goluwa/entities/pose_version.lua")
local physics
local model_loader
local MATRIX_SIZE = ffi.sizeof(Matrix44)
local attachment_matrix = Matrix44()
local rotation_matrix = Matrix44()
local scratch_local = Matrix44()
local scratch_world = Matrix44()
local scratch_offset = Matrix44()
local scratch_offset_local = Matrix44()
local scratch_scaled = Matrix44()
local scratch_scaled_local = Matrix44()
local scratch_frame = Matrix44()
local scratch_frame_world = Matrix44()
local scratch_scale_matrix = Matrix44()
local scratch_to_bone = Matrix44()
local scratch_from_bone = Matrix44()
local scratch_scale = Vec3()
local matrix_version = 0

-- matrices are owned and updated in place: consumers detect change by version, never by identity
local function store_matrix(self, field, version_field, computed)
	local stored = self[field]

	if not stored then
		stored = Matrix44()
		self[field] = stored
	elseif memcmp(stored, computed, MATRIX_SIZE) == 0 then
		return stored
	end

	ffi.copy(stored, computed, MATRIX_SIZE)
	matrix_version = matrix_version + 1
	self[version_field] = matrix_version
	return stored
end

local function find_armature(entity)
	local parent = entity:GetParent()

	while parent:IsValid() do
		if parent.armature then return parent.armature end

		parent = parent:GetParent()
	end
end

local META = objects.CreateTemplate("transform_3d")
META.Is3D = true
META.Is2D = false
META.Network = {
	Position = {"vec3", 1 / 60, "sequenced", true},
	Rotation = {"quat", 1 / 60, "sequenced", true},
	Scale = {"vec3", 1, "reliable"},
	PositionOffset = {"vec3", 1, "reliable"},
	RotationOffset = {"quat", 1, "reliable"},
}

local function find_ancestor_visual(entity)
	local current = entity

	while current and current.IsValid and current:IsValid() do
		if current.visual then return current.visual end

		current = current:GetParent()
	end

	return nil
end

local function update_temp_scale(self)
	local scale = self.Scale or Vec3(1, 1, 1)
	local size = self.Size or 1
	local previous = self.temp_scale
	scratch_scale:Set(scale.x * size, scale.y * size, scale.z * size)

	if previous == scratch_scale then return previous end

	self.temp_scale = scratch_scale:Copy()

	if previous then
		local body = self.Owner and self.Owner.rigid_body

		if body then body:OnGeometryChanged() end
	end

	return self.temp_scale
end

META:StartStorable()
META:GetSet("Matrix", nil, {type = "table", Advanced = true})
META:GetSet("Position", Vec3(0, 0, 0), {callback = "InvalidateMatrices"})
META:GetSet("Rotation", Quat(0, 0, 0, 1), {callback = "InvalidateMatrices"})
META:GetSet("Scale", Vec3(1, 1, 1), {callback = "InvalidateMatrices"})
META:GetSet("Size", 1, {callback = "InvalidateMatrices"})
-- moves and turns it from where Position and Rotation put it, in the frame those make: the same as a child
-- node would, so what is under it follows. Code that writes Position and Rotation leaves these alone
META:GetSet("PositionOffset", Vec3(0, 0, 0), {callback = "InvalidateMatrices"})
META:GetSet("RotationOffset", Quat(0, 0, 0, 1), {callback = "InvalidateMatrices"})
-- off, Scale and Size size this entity only: what is under it is placed as if they were 1
META:GetSet("ScaleChildren", true, {callback = "InvalidateMatrices", Advanced = true})
-- Scale is along the axes of the bone of a model that has only one, about that bone, and not along the model's
META:GetSet("ScaleAlongBone", false, {callback = "InvalidateMatrices", Advanced = true})
META:GetSet("SkipRebuild", false, {Advanced = true})
META:GetSet(
	"Attachment",
	"root",
	{
		callback = "InvalidateMatrices",
		pick = "bone",
		get_enums = function(self)
			local armature = find_armature(self.Owner)
			local names = {"root"}

			if armature then
				for _, name in ipairs(armature:GetBoneNames()) do
					if name ~= "root" then names[#names + 1] = name end
				end

				for _, name in ipairs(armature:GetSocketNames()) do
					names[#names + 1] = name
				end
			end

			return names
		end,
	}
)
-- off, the entity is placed in its parent's frame without the parent's scale: it follows the parent as it moves
-- and turns but keeps its own size and shape. An entity turned against an unevenly scaled parent is sheared
-- otherwise, which is how a reparent that keeps it in place in the world ends up turning this off
META:GetSet("InheritScale", true, {callback = "InvalidateMatrices", Advanced = true})
META:EndStorable()
META:GetSet("OverridePosition", nil, {callback = "InvalidateMatrices"})
META:GetSet("OverrideRotation", nil, {callback = "InvalidateMatrices"})
META:GetSet("AABB", AABB(-1, -1, -1, 1, 1, 1), {callback = "InvalidateMatrices"})

function META:Initialize()
	update_temp_scale(self)
end

local MATRIX_FIELDS = {}

for row = 0, 3 do
	for column = 0, 3 do
		MATRIX_FIELDS[#MATRIX_FIELDS + 1] = "m" .. row .. column
	end
end

function META:GetMatrix()
	local matrix = self.FromMatrix

	if not matrix then return nil end

	local values = {}

	for i, field in ipairs(MATRIX_FIELDS) do
		values[i] = matrix[field]
	end

	return values
end

function META:SetMatrix(values)
	if values == nil then
		self.FromMatrix = nil
	else
		local matrix = Matrix44()

		for i, field in ipairs(MATRIX_FIELDS) do
			matrix[field] = values[i]
		end

		self.FromMatrix = matrix
	end

	self:InvalidateMatrices()
end

function META:SetFromMatrix(matrix)
	self.FromMatrix = matrix:Copy()
	self:InvalidateMatrices()
end

function META:GetAngles()
	return self.Rotation:GetAngles()
end

function META:SetAngles(ang)
	self.Rotation:SetAngles(ang)
	self:InvalidateMatrices()
end

function META:SetScale(vec3)
	objects.CommitProperty(self, "Scale", vec3)
	update_temp_scale(self)
end

function META:SetSize(num)
	objects.CommitProperty(self, "Size", num)
	update_temp_scale(self)
end

function META:InvalidateMatrices()
	if self.DeferInvalidation then
		self.InvalidationDeferred = true
		return
	end

	local owner = self.Owner
	local body = owner and owner.rigid_body

	if body then body:MarkTransformDirty() end

	if owner and owner.spatial_indexed then spatial.NoteMoved(owner) end

	-- a world matrix still dirty has had everything under it marked dirty and woken since it was last computed,
	-- as anything under it computing its own computes this one first
	local walked = self.WorldMatrixDirty
	self.LocalMatrixDirty = true
	self.WorldMatrixDirty = true
	self.ShouldUseInterpolatedPhysicsTransformFrame = nil
	self.ShouldUseInterpolatedPhysicsTransformCached = nil
	self.IsFrameDynamicFrame = nil
	self.IsFrameDynamicCached = nil
	self.InterpolatedFrame = nil
	event.Call("OnTransformChanged", self)

	if self.Owner and self.Owner.visual then
		self.Owner.visual.WorldAABBCache = nil
		self.Owner.visual.WorldAABBCacheVersion = nil
		self.Owner.visual.WorldAABBCacheSource = nil
		local visual_library = self.Owner.visual.Library

		if visual_library and visual_library.InvalidateSceneAcceleration then
			visual_library.InvalidateSceneAcceleration(self.Owner.visual)
		end

		if visual_library and visual_library.TouchShadowChange then
			visual_library.TouchShadowChange(self.Owner.visual)
		end
	end

	if self.Owner and self.Owner.visual_primitive then
		local visual = find_ancestor_visual(self.Owner)

		if visual then visual:InvalidatePrimitivePlacement() end
	end

	if not walked then self:InvalidateChildWorldMatrices() end
end

-- changes made in between invalidate the matrices once, at the end
function META:BeginChanges()
	self.DeferInvalidation = true
end

function META:EndChanges()
	self.DeferInvalidation = false

	if self.InvalidationDeferred then
		self.InvalidationDeferred = false
		self:InvalidateMatrices()
	end
end

function META:SetPlacement(position, rotation, scale)
	self.DeferInvalidation = true
	self:SetPosition(position)
	self:SetRotation(rotation)

	if scale then self:SetScale(scale) end

	self:EndChanges()
end

function META:InvalidateChildWorldMatrices()
	local owner = self.Owner

	if not owner or not owner.Children[1] then return end

	local descendants = owner:GetChildrenList()

	for i = 1, #descendants do
		local child = descendants[i]
		local transform = child.transform

		if transform then
			transform.WorldMatrixDirty = true

			if child.visual then child.visual.Library.NoteMoved(child.visual) end

			if child.rigid_body then child.rigid_body:MarkTransformDirty() end

			if child.spatial_indexed then spatial.NoteMoved(child) end
		end
	end
end

-- a new parent moves it without any of its own properties changing
function META:OnReparented()
	if self.WorldMatrixDirty then return end

	self.WorldMatrixDirty = true

	if self.Owner.spatial_indexed then spatial.NoteMoved(self.Owner) end

	if self.Owner.visual then self.Owner.visual.Library.Loosen(self.Owner.visual) end

	self:InvalidateChildWorldMatrices()
end

function META:ShouldUseInterpolatedPhysicsTransform()
	local frame = system.GetFrameNumber()

	if self.ShouldUseInterpolatedPhysicsTransformFrame == frame then
		return self.ShouldUseInterpolatedPhysicsTransformCached
	end

	local owner = self.Owner
	local body = owner and owner.rigid_body
	local should_interpolate = body and
		body.ShouldInterpolateTransform and
		body:ShouldInterpolateTransform() or
		false
	self.ShouldUseInterpolatedPhysicsTransformFrame = frame
	self.ShouldUseInterpolatedPhysicsTransformCached = should_interpolate
	return should_interpolate
end

function META:IsRenderSettled()
	local transform = self

	while transform do
		local owner = transform.Owner
		local body = owner.rigid_body

		if
			transform.Attachment ~= "root" or
			transform.FrozenWorldMatrix or
			(
				body and
				body.MotionType ~= "static" and
				body.Awake
			)
		then
			return false
		end

		local parent = owner:GetParent()
		transform = parent and parent.transform
	end

	return true
end

function META:IsFrameDynamic()
	local frame = system.GetFrameNumber()

	if self.IsFrameDynamicFrame == frame then return self.IsFrameDynamicCached end

	local dynamic = self.Attachment ~= "root" or self:ShouldUseInterpolatedPhysicsTransform()

	if not dynamic then
		local parent = self.Owner and self.Owner:GetParent()
		dynamic = parent and parent.transform and parent.transform:IsFrameDynamic() or false
	end

	self.IsFrameDynamicFrame = frame
	self.IsFrameDynamicCached = dynamic
	return dynamic
end

function META:GetRenderPositionRotation()
	if not self:ShouldUseInterpolatedPhysicsTransform() then return nil end

	local frame = system.GetFrameNumber()

	if self.InterpolatedFrame ~= frame then
		local body = self.Owner.rigid_body
		physics = physics or import("goluwa/physics.lua")
		local alpha = physics.GetInterpolationAlpha()
		local origin = body:GetInterpolatedOrigin(alpha)
		local parent_x, parent_y, parent_z = self:GetParentOffset()

		if parent_x ~= 0 or parent_y ~= 0 or parent_z ~= 0 then
			origin = Vec3(origin.x - parent_x, origin.y - parent_y, origin.z - parent_z)
		end

		self.InterpolatedPosition = origin
		self.InterpolatedRotation = body:GetInterpolatedRotation(alpha)
		local offset = self.RenderOffset

		if offset then
			local position = self.InterpolatedPosition
			position.x, position.y, position.z = position.x + offset.x, position.y + offset.y, position.z + offset.z
		end

		self.InterpolatedFrame = frame
	end

	return self.InterpolatedPosition, self.InterpolatedRotation
end

-- the matrix of PositionOffset and RotationOffset, nil when they move nothing. Shared, use it at once
function META:GetOffsetMatrix()
	local position, rotation = self.PositionOffset, self.RotationOffset

	if
		position.x == 0 and
		position.y == 0 and
		position.z == 0 and
		rotation.x == 0 and
		rotation.y == 0 and
		rotation.z == 0
	then
		return nil
	end

	local m = scratch_offset
	m:Identity()
	m:SetRotation(rotation)
	m:SetTranslation(position.x, position.y, position.z)
	return m
end

-- the bone ScaleAlongBone scales along: its rotation and position in the model
function META:GetScaleBone()
	local owner = self.Owner
	local model = owner.visual or owner.model

	if not model or model.ModelPath == "" then return nil end

	model_loader = model_loader or import("goluwa/render3d/model/loader.lua")
	return model_loader.GetSingleBone(model.ModelPath)
end

-- what Scale and Size do to the entity by itself. Shared, use it at once
function META:GetScaleMatrix()
	local scale = update_temp_scale(self)
	local rotation, position

	if self.ScaleAlongBone then rotation, position = self:GetScaleBone() end

	local m = scratch_scale_matrix
	m:Identity()

	if not rotation then
		m:Scale(scale.x, scale.y, scale.z)
		return m
	end

	-- into the bone's frame, sized there, and back
	local into = rotation:GetConjugated()
	local back = into:VecMul(position) * -1
	scratch_to_bone:Identity()
	scratch_to_bone:SetRotation(into)
	scratch_to_bone:SetTranslation(back.x, back.y, back.z)
	scratch_from_bone:Identity()
	scratch_from_bone:SetRotation(rotation)
	scratch_from_bone:Scale(scale.x, scale.y, scale.z)
	scratch_from_bone:SetTranslation(position.x, position.y, position.z)
	return scratch_to_bone:GetMultiplied(scratch_from_bone, m)
end

-- the local matrix of one with ScaleChildren off or ScaleAlongBone on, where the scale is a step of its own
local function get_scaled_local_matrix(self, position, rotation)
	local frame = scratch_frame
	frame:Identity()
	frame:SetRotation(rotation)
	frame:SetTranslation(position.x, position.y, position.z)
	local offset = self:GetOffsetMatrix()
	local scale = self:GetScaleMatrix()

	if self.ScaleChildren then
		local scaled = scale:GetMultiplied(frame, scratch_scaled)

		if offset then return offset:GetMultiplied(scaled, scratch_scaled_local) end

		return scaled
	end

	if offset then frame = offset:GetMultiplied(frame, scratch_offset_local) end

	if not self.LocalFrameMatrix then self.LocalFrameMatrix = Matrix44() end

	ffi.copy(self.LocalFrameMatrix, frame, MATRIX_SIZE)
	return scale:GetMultiplied(frame, scratch_scaled_local)
end

function META:GetLocalMatrix()
	local frame = system.GetFrameNumber()
	local dynamic = self:IsFrameDynamic()

	if
		self.LocalMatrix and
		not self.LocalMatrixDirty and
		(
			not dynamic or
			self.LocalMatrixFrame == frame
		)
	then
		return self.LocalMatrix
	end

	self.LocalMatrixDirty = false
	self.LocalMatrixFrame = dynamic and frame or nil
	local m = scratch_local

	if self.FromMatrix then
		ffi.copy(m, self.FromMatrix, MATRIX_SIZE)
	else
		m:Identity()

		if not self.SkipRebuild then
			local interpolated_pos, interpolated_rot = self:GetRenderPositionRotation()
			local pos = self.OverridePosition or interpolated_pos or self.Position
			local rot = self.OverrideRotation or interpolated_rot or self.Rotation

			if self.ScaleChildren and not self.ScaleAlongBone then
				local temp_scale = update_temp_scale(self)
				m:SetRotation(rot)

				if temp_scale.x ~= 1 or temp_scale.y ~= 1 or temp_scale.z ~= 1 then
					m:Scale(temp_scale.x, temp_scale.y, temp_scale.z)
				end

				m:SetTranslation(pos.x, pos.y, pos.z)
				local offset = self:GetOffsetMatrix()

				if offset then m = offset:GetMultiplied(m, scratch_offset_local) end
			else
				m = get_scaled_local_matrix(self, pos, rot)
			end
		end
	end

	return store_matrix(self, "LocalMatrix", "LocalMatrixVersion", m)
end

function META:GetAttachedBone()
	if self.Attachment == "root" then return nil end

	-- a bone or attachment of the parent's own animated model comes first: the armature above it has the
	-- character's bones under other names
	local animator = self.Owner:GetParent().animator

	if animator then
		self.attached_bone_matrix = self.attached_bone_matrix or Matrix44()
		local bone = animator:GetBoneMatrix(self.Attachment, self.attached_bone_matrix)

		if bone then return bone end
	end

	local armature = find_armature(self.Owner)
	local bone = armature and armature:GetBoneMatrix(self.Attachment)

	if bone then return bone end

	-- and last a bone of the nearest animated model further up: a node can be under plain entities that group
	-- it and still be on a bone of the model they are all under. The second value is that model's transform,
	-- which the bone is in the space of instead of the parent's
	local above = self.Owner:GetParent()

	if not above:IsValid() then return nil end

	above = above:GetParent()

	while above:IsValid() do
		local animator = above.animator

		if animator and above.transform then
			self.attached_bone_matrix = self.attached_bone_matrix or Matrix44()
			local bone = animator:GetBoneMatrix(self.Attachment, self.attached_bone_matrix)

			if bone then return bone, above.transform end
		end

		above = above:GetParent()
	end

	return nil
end

function META:GetAttachedBoneRotation()
	local bone = self:GetAttachedBone()

	if not bone then return nil end

	local m = rotation_matrix
	local l0 = math.sqrt(bone.m00 * bone.m00 + bone.m01 * bone.m01 + bone.m02 * bone.m02)
	local l1 = math.sqrt(bone.m10 * bone.m10 + bone.m11 * bone.m11 + bone.m12 * bone.m12)
	local l2 = math.sqrt(bone.m20 * bone.m20 + bone.m21 * bone.m21 + bone.m22 * bone.m22)
	m:Identity()
	m.m00, m.m01, m.m02 = bone.m00 / l0, bone.m01 / l0, bone.m02 / l0
	m.m10, m.m11, m.m12 = bone.m10 / l1, bone.m11 / l1, bone.m12 / l1
	m.m20, m.m21, m.m22 = bone.m20 / l2, bone.m21 / l2, bone.m22 / l2
	return m:GetRotation()
end

-- the matrix with its three axes at unit length, into out
local function without_scale(m, out)
	ffi.copy(out, m, MATRIX_SIZE)
	local x = math.sqrt(m.m00 * m.m00 + m.m01 * m.m01 + m.m02 * m.m02)
	local y = math.sqrt(m.m10 * m.m10 + m.m11 * m.m11 + m.m12 * m.m12)
	local z = math.sqrt(m.m20 * m.m20 + m.m21 * m.m21 + m.m22 * m.m22)

	if x > 1e-12 then
		out.m00, out.m01, out.m02 = m.m00 / x, m.m01 / x, m.m02 / x
	end

	if y > 1e-12 then
		out.m10, out.m11, out.m12 = m.m10 / y, m.m11 / y, m.m12 / y
	end

	if z > 1e-12 then
		out.m20, out.m21, out.m22 = m.m20 / z, m.m21 / z, m.m22 / z
	end

	return out
end

local scratch_unscaled = Matrix44()
local scratch_bone = Matrix44()

-- what a node under space is placed in, and the bone of space it is on if that is still to be applied
local function get_parent_space(space, owner, bone)
	-- the primitives of a visual are what is scaled, not something under it
	if space.ScaleChildren or owner.VisualOwner or owner.visual_primitive then
		return space:GetWorldMatrix(), bone
	end

	local frame = space:GetChildWorldMatrix()

	if not bone then return frame, nil end

	-- turned as the unscaled frame has the bone, where the scaled model has it
	local full = bone:GetMultiplied(space:GetWorldMatrix(), scratch_scaled)
	local x, y, z = full.m30, full.m31, full.m32
	local matrix = bone:GetMultiplied(frame, scratch_frame_world)
	matrix.m30, matrix.m31, matrix.m32 = x, y, z
	return matrix, nil
end

function META:GetParentWorldMatrix()
	local parent = self.Owner:GetParent()

	if not (parent:IsValid() and parent.transform) then return nil end

	local bone, bone_space = self:GetAttachedBone()
	local parent_world
	parent_world, bone = get_parent_space(bone_space or parent.transform, self.Owner, bone)

	if bone then
		parent_world = bone:GetMultiplied(parent_world, Matrix44())
	else
		parent_world = parent_world:Copy()
	end

	-- without the parent's scale a node on a bone is still where the bone is drawn
	if not self.InheritScale then
		parent_world = without_scale(parent_world, Matrix44())
	end

	return parent_world
end

function META:GetParentOffset()
	local parent = self.Owner:GetParent()

	if not (parent:IsValid() and parent.transform) then return 0, 0, 0 end

	return parent.transform:GetChildWorldMatrix():GetTranslation()
end

function META:WorldToLocalPosition(world_position)
	local parent = self.Owner:GetParent()

	if not (parent:IsValid() and parent.transform) then
		return world_position:Copy()
	end

	if
		self.Attachment == "root" and
		self.InheritScale and
		parent.transform.ScaleChildren
	then
		return parent.transform:GetWorldMatrixInverse():TransformVector(world_position)
	end

	return self:GetParentWorldMatrix():GetInverse():TransformVector(world_position)
end

local function get_rows(m)
	return Vec3(m.m00, m.m01, m.m02),
	Vec3(m.m10, m.m11, m.m12),
	Vec3(m.m20, m.m21, m.m22)
end

-- the rotation of a matrix whose axes are scaled, nil when one of them has no length or they are far from square
local function get_matrix_rotation(m)
	local x, y, z = get_rows(m)

	if x:GetLength() < 1e-9 or y:GetLength() < 1e-9 or z:GetLength() < 1e-9 then
		return nil
	end

	x = x:GetNormalized()
	y = (y - x * y:GetDot(x)):GetNormalized()
	local square_z = x:GetCross(y)
	local rotation = Matrix44():Identity()
	rotation.m00, rotation.m01, rotation.m02 = x.x, x.y, x.z
	rotation.m10, rotation.m11, rotation.m12 = y.x, y.y, y.z
	rotation.m20, rotation.m21, rotation.m22 = square_z.x, square_z.y, square_z.z
	-- a mirrored frame is no rotation: the mirror is left to the scale
	return rotation:GetRotation():GetNormalized(), square_z:GetDot(z) < 0
end

-- puts the transform where the matrix says in the world. Under a parent that is scaled unevenly and turned
-- against it, a position, a rotation and a scale cannot do that (the result would be sheared), so there the
-- entity stops inheriting its parent's scale
function META:SetWorldMatrix(world)
	-- with the parent's scale where that is exact, without it where it would shear the entity
	self:SetInheritScale(true)

	if self:FitWorldMatrix(world) then
		local fitted = self:GetWorldMatrix()
		local off = math.max(
			math.abs(fitted.m00 - world.m00),
			math.abs(fitted.m01 - world.m01),
			math.abs(fitted.m02 - world.m02),
			math.abs(fitted.m10 - world.m10),
			math.abs(fitted.m11 - world.m11),
			math.abs(fitted.m12 - world.m12),
			math.abs(fitted.m20 - world.m20),
			math.abs(fitted.m21 - world.m21),
			math.abs(fitted.m22 - world.m22)
		)
		local size = math.max(
			math.abs(world.m00),
			math.abs(world.m01),
			math.abs(world.m02),
			math.abs(world.m10),
			math.abs(world.m11),
			math.abs(world.m12),
			math.abs(world.m20),
			math.abs(world.m21),
			math.abs(world.m22)
		)

		if off <= size * 1e-4 then return true end
	end

	self:SetInheritScale(false)
	return self:FitWorldMatrix(world)
end

-- the world matrix without PositionOffset and RotationOffset: where Position and Rotation put it
function META:GetUnoffsetWorldMatrix()
	local offset = self:GetOffsetMatrix()

	if not offset then return self:GetChildWorldMatrix() end

	return offset:GetInverse():GetMultiplied(self:GetChildWorldMatrix(), Matrix44())
end

-- SetWorldMatrix for what says where Position and Rotation are to put it, with the offsets on top
function META:SetUnoffsetWorldMatrix(world)
	local offset = self:GetOffsetMatrix()

	if offset then world = offset:GetMultiplied(world, Matrix44()) end

	return self:SetWorldMatrix(world)
end

function META:FitWorldMatrix(world)
	local offset = self:GetOffsetMatrix()
	-- with the scale a step of its own it is taken off first, and what is left of it goes on top of Scale
	local stepped = not self.ScaleChildren or self.ScaleAlongBone
	local scale_matrix

	if stepped then
		local scale = update_temp_scale(self)

		if scale.x == 0 or scale.y == 0 or scale.z == 0 then return false end

		scale_matrix = self:GetScaleMatrix():GetInverse()
	end

	-- the offsets are over the scale, unless what is under the entity does not have it
	if scale_matrix and not self.ScaleChildren then
		world = scale_matrix:GetMultiplied(world, Matrix44())
	end

	if offset then world = offset:GetInverse():GetMultiplied(world, Matrix44()) end

	if scale_matrix and self.ScaleChildren then
		world = scale_matrix:GetMultiplied(world, Matrix44())
	end

	local parent = self.Owner:GetParent()
	local parent_world = parent:IsValid() and parent.transform and self:GetParentWorldMatrix() or nil
	local world_rotation, mirrored = get_matrix_rotation(world)

	if not world_rotation then return false end

	local rotation = world_rotation
	local position = Vec3(world.m30, world.m31, world.m32)

	if parent_world then
		local parent_rotation = get_matrix_rotation(parent_world)

		if not parent_rotation then return false end

		rotation = (parent_rotation:GetConjugated() * world_rotation):GetNormalized()
		position = parent_world:GetInverse():TransformVector(position)
	end

	-- where the local axes end up in the world with this rotation, to give each the length it had
	local probe = Matrix44():Identity()
	probe:SetRotation(rotation)

	if parent_world then probe = probe:GetMultiplied(parent_world, Matrix44()) end

	local wanted_x, wanted_y, wanted_z = get_rows(world)
	local got_x, got_y, got_z = get_rows(probe)
	local size = self.Size ~= 0 and self.Size or 1
	local scale = Vec3(
			wanted_x:GetLength() / math.max(got_x:GetLength(), 1e-9),
			wanted_y:GetLength() / math.max(got_y:GetLength(), 1e-9),
			wanted_z:GetLength() / math.max(got_z:GetLength(), 1e-9)
		) / size

	if mirrored then scale.z = -scale.z end

	if stepped then
		local old = self.Scale
		scale = Vec3(scale.x * old.x, scale.y * old.y, scale.z * old.z)
	end

	self.FromMatrix = nil
	self:SetPosition(position)
	self:SetRotation(rotation)
	self:SetScale(scale)
	return true
end

-- a new parent is a new place in the world
function META:OnParent()
	self:InvalidateMatrices()
end

function META:OnUnParent()
	self:InvalidateMatrices()
end

function META:SetFrozen(frozen)
	if frozen then
		self.FrozenWorldMatrix = self:GetWorldMatrix():Copy()
		self.FrozenChildWorldMatrix = not self.ScaleChildren and self.ChildWorldMatrix:Copy() or nil
		self.FrozenShift = Vec3()
		matrix_version = matrix_version + 1
		self.FrozenWorldMatrixVersion = matrix_version
		return
	end

	self.FrozenWorldMatrix = nil
	self:ResetRenderHistory()
end

-- moves what is frozen away from where it froze
function META:ShiftFrozen(x, y, z)
	local world, children = self.FrozenWorldMatrix, self.FrozenChildWorldMatrix
	local shift = self.FrozenShift
	matrix_version = matrix_version + 1
	self.FrozenWorldMatrixVersion = matrix_version

	for _, matrix in ipairs{world, children} do
		matrix.m30 = matrix.m30 - shift.x + x
		matrix.m31 = matrix.m31 - shift.y + y
		matrix.m32 = matrix.m32 - shift.z + z
	end

	shift:Set(x, y, z)
end

function META:ResetRenderHistory()
	self.RenderWorldMatrixFrame = nil
	self.PreviousRenderWorldMatrix = nil

	for _, child in ipairs(self.Owner:GetChildrenList()) do
		local transform = child.transform

		if transform then
			transform.RenderWorldMatrixFrame = nil
			transform.PreviousRenderWorldMatrix = nil
		end
	end
end

-- the matrix of local_matrix under the entity's parent, shared
local function compose(self, local_matrix, bone, bone_space)
	local owner = self.Owner

	if not (owner and owner:HasParent()) then return local_matrix end

	local parent = owner:GetParent()

	if not parent.transform then return local_matrix end

	local parent_world, bone = get_parent_space(bone_space or parent.transform, owner, bone)

	if not self.InheritScale and not bone then
		parent_world = without_scale(parent_world, scratch_unscaled)
	end

	if not bone then
		local_matrix:GetMultiplied(parent_world, scratch_world)
	elseif not self.InheritScale then
		-- without the parent's scale a node on a bone is still where the bone is drawn, at its own size
		bone:GetMultiplied(parent_world, scratch_bone)
		parent_world = without_scale(scratch_bone, scratch_unscaled)
		local_matrix:GetMultiplied(parent_world, scratch_world)
	else
		local_matrix:GetMultiplied(bone, attachment_matrix)
		attachment_matrix:GetMultiplied(parent_world, scratch_world)
	end

	return scratch_world
end

function META:GetWorldMatrix()
	if self.FrozenWorldMatrix then return self.FrozenWorldMatrix end

	local dynamic = self:IsFrameDynamic()

	if self.WorldMatrix and not self.WorldMatrixDirty and not dynamic then
		return self.WorldMatrix
	end

	local frame = system.GetFrameNumber()
	local bone, bone_space = self:GetAttachedBone()

	if
		self.WorldMatrix and
		not self.WorldMatrixDirty and
		self.WorldMatrixFrame == frame and
		self.WorldMatrixPose == pose_version.value and
		self.WorldMatrixBone == bone
	then
		return self.WorldMatrix
	end

	self.WorldMatrixDirty = false
	self.WorldMatrixBone = bone
	self.WorldMatrixFrame = dynamic and frame or nil
	self.WorldMatrixPose = pose_version.value
	local local_matrix = self:GetLocalMatrix()

	if not self.ScaleChildren then
		-- what is under it is placed without the scale. A matrix given as it is has none to leave out
		local frame = not self.FromMatrix and self.LocalFrameMatrix or local_matrix
		store_matrix(
			self,
			"ChildWorldMatrix",
			"ChildWorldMatrixVersion",
			compose(self, frame, bone, bone_space)
		)
	end

	local computed = compose(self, local_matrix, bone, bone_space)
	return store_matrix(self, "WorldMatrix", "WorldMatrixVersion", computed)
end

-- the matrix what is under the entity is placed in: the world matrix, without the scale when ScaleChildren is off
function META:GetChildWorldMatrix()
	local world = self:GetWorldMatrix()

	if self.ScaleChildren then return world end

	if self.FrozenWorldMatrix then return self.FrozenChildWorldMatrix or world end

	return self.ChildWorldMatrix or world
end

function META:GetWorldMatrixVersion()
	if self.FrozenWorldMatrix then return self.FrozenWorldMatrixVersion end

	self:GetWorldMatrix()
	return self.WorldMatrixVersion
end

function META:GetPreviousWorldMatrix()
	local world = self:GetWorldMatrix()

	if self.FrozenWorldMatrix then return world end

	local frame = system.GetFrameNumber()

	if self.RenderWorldMatrixFrame ~= frame then
		local current = self.RenderWorldMatrix
		local spare = self.SpareRenderWorldMatrix

		if self.RenderWorldMatrixFrame == frame - 1 then
			self.PreviousRenderWorldMatrix = current
		else
			self.PreviousRenderWorldMatrix = nil
		end

		if not spare then spare = Matrix44() end

		ffi.copy(spare, world, MATRIX_SIZE)
		self.RenderWorldMatrix = spare
		self.SpareRenderWorldMatrix = current
		self.RenderWorldMatrixFrame = frame
	end

	return self.PreviousRenderWorldMatrix or world
end

function META:GetWorldMatrixInverse()
	local world = self:GetWorldMatrix()
	local version = self:GetWorldMatrixVersion()
	local inverse = self.WorldMatrixInverse

	if inverse and self.WorldMatrixInverseVersion == version then return inverse end

	if not inverse then
		inverse = Matrix44()
		self.WorldMatrixInverse = inverse
	end

	world:GetInverse(inverse)
	self.WorldMatrixInverseVersion = version
	return inverse
end

function META:GetWorldPosition()
	-- where the entity is, which scaling about a bone does not move
	return Vec3(self:GetChildWorldMatrix():GetTranslation())
end

function META:GetWorldRotation()
	return self:GetWorldMatrix():GetRotation()
end

do
	local FOLLOW_RATE = 12
	local MAX_GAP = 0.25

	-- shared vector, do not modify
	function META:GetRenderVelocity()
		local frame = system.GetFrameNumber()
		local velocity = self.RenderVelocity

		if self.RenderVelocityFrame == frame then return velocity end

		local m = self:GetWorldMatrix()
		local now = system.GetElapsedTime()
		self.RenderVelocityFrame = frame

		if not velocity then
			velocity = Vec3(0, 0, 0)
			self.RenderVelocity = velocity
		end

		local dt = now - (self.RenderVelocityTime or -math.huge)

		if dt > MAX_GAP then
			velocity:Set(0, 0, 0)
		elseif dt > 0 then
			local follow = math.min(dt * FOLLOW_RATE, 1)
			velocity:Set(
				velocity.x + ((m.m30 - self.RenderVelocityX) / dt - velocity.x) * follow,
				velocity.y + ((m.m31 - self.RenderVelocityY) / dt - velocity.y) * follow,
				velocity.z + ((m.m32 - self.RenderVelocityZ) / dt - velocity.z) * follow
			)
		end

		self.RenderVelocityTime = now
		self.RenderVelocityX, self.RenderVelocityY, self.RenderVelocityZ = m.m30, m.m31, m.m32
		return velocity
	end
end

META.FieldLayout = {
	"__gc_proxy",
	"Owner",
	"temp_scale",
	"AABB",
	"LocalMatrix",
	"LocalMatrixDirty",
	"LocalMatrixVersion",
	"LocalMatrixFrame",
	"WorldMatrix",
	"WorldMatrixDirty",
	"WorldMatrixVersion",
	"WorldMatrixFrame",
	"WorldMatrixPose",
	"WorldMatrixBone",
	"LocalFrameMatrix",
	"ChildWorldMatrix",
	"ChildWorldMatrixVersion",
	"IsFrameDynamicFrame",
	"IsFrameDynamicCached",
	"ShouldUseInterpolatedPhysicsTransformFrame",
	"ShouldUseInterpolatedPhysicsTransformCached",
	"RenderWorldMatrix",
	"RenderWorldMatrixFrame",
	"SpareRenderWorldMatrix",
	"PreviousRenderWorldMatrix",
	"DeferInvalidation",
	"InvalidationDeferred",
}
return META:Register()
