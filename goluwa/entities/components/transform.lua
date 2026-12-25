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
local physics
local MATRIX_SIZE = ffi.sizeof(Matrix44)
local attachment_matrix = Matrix44()
local rotation_matrix = Matrix44()
local scratch_local = Matrix44()
local scratch_world = Matrix44()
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
			local temp_scale = update_temp_scale(self)
			m:SetRotation(rot)

			if temp_scale.x ~= 1 or temp_scale.y ~= 1 or temp_scale.z ~= 1 then
				m:Scale(temp_scale.x, temp_scale.y, temp_scale.z)
			end

			m:SetTranslation(pos.x, pos.y, pos.z)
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

function META:GetParentWorldMatrix()
	local parent = self.Owner:GetParent()

	if not (parent:IsValid() and parent.transform) then return nil end

	local parent_world = parent.transform:GetWorldMatrix()
	local bone, bone_space = self:GetAttachedBone()

	if bone_space then parent_world = bone_space:GetWorldMatrix() end

	if bone then parent_world = bone:GetMultiplied(parent_world, Matrix44()) end

	-- without the parent's scale a node on a bone is still where the bone is drawn
	if not self.InheritScale then
		parent_world = without_scale(parent_world, Matrix44())
	end

	return parent_world
end

function META:GetParentOffset()
	local parent = self.Owner:GetParent()

	if not (parent:IsValid() and parent.transform) then return 0, 0, 0 end

	return parent.transform:GetWorldMatrix():GetTranslation()
end

function META:WorldToLocalPosition(world_position)
	local parent = self.Owner:GetParent()

	if not (parent:IsValid() and parent.transform) then
		return world_position:Copy()
	end

	if self.Attachment == "root" and self.InheritScale then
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

function META:FitWorldMatrix(world)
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
		matrix_version = matrix_version + 1
		self.FrozenWorldMatrixVersion = matrix_version
		return
	end

	self.FrozenWorldMatrix = nil
	self:ResetRenderHistory()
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
		self.WorldMatrixBone == bone
	then
		return self.WorldMatrix
	end

	self.WorldMatrixDirty = false
	self.WorldMatrixBone = bone
	self.WorldMatrixFrame = dynamic and frame or nil
	local computed = self:GetLocalMatrix()

	if self.Owner and self.Owner:HasParent() then
		local parent = self.Owner:GetParent()

		if parent.transform then
			local parent_world = (bone_space or parent.transform):GetWorldMatrix()

			if not self.InheritScale and not bone then
				parent_world = without_scale(parent_world, scratch_unscaled)
			end

			if bone then
				-- without the parent's scale a node on a bone is still where the bone is drawn, at its own size
				if not self.InheritScale then
					bone:GetMultiplied(parent_world, scratch_bone)
					parent_world = without_scale(scratch_bone, scratch_unscaled)
					computed:GetMultiplied(parent_world, scratch_world)
				else
					computed:GetMultiplied(bone, attachment_matrix)
					attachment_matrix:GetMultiplied(parent_world, scratch_world)
				end
			else
				computed:GetMultiplied(parent_world, scratch_world)
			end

			computed = scratch_world
		end
	end

	return store_matrix(self, "WorldMatrix", "WorldMatrixVersion", computed)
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
	return Vec3(self:GetWorldMatrix():GetTranslation())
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
	"WorldMatrixBone",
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
