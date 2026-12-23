local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local objects = import("goluwa/objects/objects.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local ConvexShape = import("goluwa/physics/shapes/convex.lua")
local HeightmapShape = import("goluwa/physics/shapes/heightmap.lua")
local MeshShape = import("goluwa/physics/shapes/mesh.lua")
local META = objects.CreateTemplate("physics_collider")
META.UnorderedInstances = true

local function copy_position(position)
	if position and position.Copy then return position:Copy() end

	return Vec3()
end

local function copy_rotation(rotation)
	if rotation and rotation.Copy then return rotation:Copy() end

	return Quat():Identity()
end

local function is_shape_definition(value)
	return type(value) == "table" and
		(
			value.Shape ~= nil or
			value.shape ~= nil or
			value.Heightmap ~= nil or
			value.Position ~= nil or
			value.position ~= nil or
			value.Rotation ~= nil or
			value.rotation ~= nil or
			value.ConvexHull ~= nil or
			value.TriangleMesh ~= nil or
			value.Mesh ~= nil or
			value.Polygon3D ~= nil or
			value.Primitive ~= nil or
			value.Model ~= nil or
			value.Polygons ~= nil
		)
end

local function get_shape_from_definition(data)
	local shape = data.Shape or data.shape

	if not shape and data.ConvexHull then
		shape = ConvexShape.New(data.ConvexHull)
	end

	if not shape and data.Heightmap then
		shape = HeightmapShape.New(data.Heightmap)
	end

	if
		not shape and
		(
			data.TriangleMesh or
			data.Mesh or
			data.Polygon3D or
			data.Primitive or
			data.Model or
			data.Polygons
		)
	then
		shape = MeshShape.New{
			Source = data.TriangleMesh or data.Mesh,
			Polygon3D = data.Polygon3D,
			Primitive = data.Primitive,
			Model = data.Model,
			Polygons = data.Polygons,
		}
	end

	return shape
end

META.IsShapeDefinition = is_shape_definition
META.GetShapeFromDefinition = get_shape_from_definition

local function append_shape_entry(entries, entry, scale, parent_position, parent_rotation)
	parent_position = parent_position or Vec3()
	parent_rotation = parent_rotation or Quat():Identity()
	local data = is_shape_definition(entry) and entry or {Shape = entry}
	local shape = get_shape_from_definition(data)
	local local_position = copy_position(data.Position or data.position)

	if scale then
		local_position.x = local_position.x * scale.x
		local_position.y = local_position.y * scale.y
		local_position.z = local_position.z * scale.z
	end

	local local_rotation = copy_rotation(data.Rotation or data.rotation)
	local combined_position = parent_position + parent_rotation:VecMul(local_position)
	local combined_rotation = (parent_rotation * local_rotation):GetNormalized()

	if shape:GetTypeName() == "compound" then
		for _, child in ipairs(shape:GetChildren()) do
			append_shape_entry(entries, child, scale, combined_position, combined_rotation)
		end

		return
	end

	if scale then shape = shape:GetScaled(scale) end

	entries[#entries + 1] = {
		Shape = shape,
		Position = combined_position,
		Rotation = combined_rotation,
		Density = data.Density,
		Mass = data.Mass,
		AutomaticMass = data.AutomaticMass,
		CollisionGroup = data.CollisionGroup,
		CollisionMask = data.CollisionMask,
		CollisionMargin = data.CollisionMargin,
		CollisionProbeDistance = data.CollisionProbeDistance,
		Friction = data.Friction,
		StaticFriction = data.StaticFriction,
		RollingFriction = data.RollingFriction,
		Restitution = data.Restitution,
		FrictionCombineMode = data.FrictionCombineMode,
		StaticFrictionCombineMode = data.StaticFrictionCombineMode,
		RollingFrictionCombineMode = data.RollingFrictionCombineMode,
		RestitutionCombineMode = data.RestitutionCombineMode,
		MinGroundNormalY = data.MinGroundNormalY,
	}
end

function META.BuildEntries(body)
	local entries = {}
	local shapes = body.Shapes
	local scale = body:GetColliderScale()

	if scale and scale.x == 1 and scale.y == 1 and scale.z == 1 then scale = nil end

	if shapes and shapes[1] then
		for _, entry in ipairs(shapes) do
			append_shape_entry(entries, entry, scale)
		end
	elseif body.Shape then
		append_shape_entry(entries, body.Shape, scale)
	end

	if not entries[1] then
		entries[1] = {
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			Position = Vec3(),
			Rotation = Quat():Identity(),
		}
	end

	return entries
end

local DATA_KEYS = {
	"Density",
	"Mass",
	"AutomaticMass",
	"CollisionGroup",
	"CollisionMask",
	"CollisionMargin",
	"CollisionProbeDistance",
	"Friction",
	"StaticFriction",
	"RollingFriction",
	"Restitution",
	"FrictionCombineMode",
	"StaticFrictionCombineMode",
	"RollingFrictionCombineMode",
	"RestitutionCombineMode",
	"MinGroundNormalY",
}
META.FieldLayout = {
	"TransformCache",
	"IndexBounds",
	"CollisionLocalPoints",
	"SupportLocalPoints",
	"point_polyhedron_contact_scratch",
	"polyhedron_body_sweep_scratch",
	"polyhedron_sweep_proxy",
	"sweep_candidate_aabb_cache",
	"sweep_hit_local_vertices",
	"sweep_local_vertices",
}

function META.GetDataKeys()
	return DATA_KEYS
end

for i = 1, #DATA_KEYS do
	META.FieldLayout[#META.FieldLayout + 1] = DATA_KEYS[i]
end

function META.New(body, data, index)
	local self = META:CreateObject{
		Body = body,
		ColliderIndex = index or 1,
		Shape = assert(data.Shape or data.shape, "collider requires Shape"),
		LocalPosition = data.Position:Copy(),
		LocalRotation = data.Rotation:Copy(),
	}

	for i = 1, #DATA_KEYS do
		local key = DATA_KEYS[i]

		if data[key] ~= nil then self[key] = data[key] end
	end

	return self
end

-- what the objects system keeps on every object is the collider's own: read from its body, removing a collider would
-- run the body's remove callbacks, drop its events and listeners, and leave the collider in Instances
local OWN_FIELDS = {
	call_on_remove = true,
	added_events = true,
	local_events = true,
	local_event_removers = true,
	property_change_listeners = true,
	property_version = true,
	sub_objects = true,
	__removed = true,
	__removed_from_instances = true,
	__instance_index = true,
}

function META:__index2(key)
	local method = META[key]

	if method ~= nil then return method end

	if OWN_FIELDS[key] then return nil end

	if key == "Position" then return self:GetPosition() end

	if key == "PreviousPosition" then return self:GetPreviousPosition() end

	if key == "Rotation" then return self:GetRotation() end

	if key == "PreviousRotation" then return self:GetPreviousRotation() end

	if key == "InverseMass" or key == "Owner" then return self.Body[key] end

	return self.Body[key]
end

-- the body's pose lives in its row and is written in place, so moving a collider moves its body by the same amount
do
	local function write3(dst, src)
		dst.x, dst.y, dst.z = src.x, src.y, src.z
	end

	local function write4(dst, src)
		dst.x, dst.y, dst.z, dst.w = src.x, src.y, src.z, src.w
	end

	function META:MovePosition(value)
		local body_position = self.Body.Position
		write3(body_position, body_position + (value - self:GetPosition()))
	end

	function META:MovePreviousPosition(value)
		local body_position = self.Body.PreviousPosition
		write3(body_position, body_position + (value - self:GetPreviousPosition()))
	end

	function META:MoveRotation(value)
		write4(self.Body.Rotation, (value * self.LocalRotation:GetConjugated()):GetNormalized())
	end

	function META:MovePreviousRotation(value)
		write4(self.Body.PreviousRotation, (value * self.LocalRotation:GetConjugated()):GetNormalized())
	end
end

function META:__newindex(key, value)
	if key == "Position" then
		self:MovePosition(value)
		return
	end

	if key == "PreviousPosition" then
		self:MovePreviousPosition(value)
		return
	end

	if key == "Rotation" then
		self:MoveRotation(value)
		return
	end

	if key == "PreviousRotation" then
		self:MovePreviousRotation(value)
		return
	end

	if key == "PositionCorrection" or key:sub(1, 6) == "Ground" then
		self.Body[key] = value
	else
		rawset(self, key, value)
	end
end

-- colliders delegate missing keys to their body; without these a new collider would run the body's OnCreate and a collected one its OnRemove
function META:OnCreate() end

function META:OnRemove() end

function META:InvalidateGeometry()
	self.CollisionLocalPoints = nil
	self.SupportLocalPoints = nil
	self.Shape:OnBodyGeometryChanged(self)
	return self
end

function META:GetBody()
	return self.Body
end

function META:GetPhysics()
	return self.Body:GetPhysics()
end

function META:GetOwner()
	return self.Body:GetOwner()
end

function META:GetLocalPosition()
	return self.LocalPosition
end

function META:GetLocalRotation()
	return self.LocalRotation
end

function META:GetPhysicsShape()
	return self.Shape
end

function META:GetShapeType()
	return self.Shape:GetTypeName()
end

function META:GetBodyPolyhedron()
	local shape = self.Shape

	if not shape.GetPolyhedron then return nil end

	return shape:GetPolyhedron(self)
end

function META:GetResolvedConvexHull()
	return self.Shape:GetResolvedHull(self)
end

for _, name in ipairs{
	"Density",
	"Mass",
	"AutomaticMass",
	"CollisionGroup",
	"CollisionMask",
	"CollisionMargin",
	"CollisionProbeDistance",
	"Friction",
	"StaticFriction",
	"RollingFriction",
	"Restitution",
	"FrictionCombineMode",
	"StaticFrictionCombineMode",
	"RollingFrictionCombineMode",
	"RestitutionCombineMode",
	"MinGroundNormalY",
} do
	local body_getter_name = "Get" .. name
	META[body_getter_name] = function(self)
		local value = rawget(self, body_getter_name)

		if value ~= nil then return value end

		return self.Body[body_getter_name](self.Body)
	end
end

for _, name in ipairs{
	"GetOwner",
	"GetGroundRollingFriction",
	"SetGroundRollingFriction",
	"GetGrounded",
	"SetGrounded",
	"GetGroundNormal",
	"SetGroundNormal",
	"GetVelocity",
	"SetVelocity",
	"GetAngularVelocity",
	"SetAngularVelocity",
	"IsStatic",
	"IsKinematic",
	"IsDynamic",
	"HasSolverMass",
	"IsSolverImmovable",
	"Wake",
	"Sleep",
	"GetAngularVelocityDelta",
	"GetInverseMassAlong",
	"ApplyImpulse",
	"ApplyAngularImpulse",
	"ApplyForce",
	"ApplyTorque",
	"GetSphereRadius",
	"BodyHasSignificantRotation",
} do
	objects.Delegate(META, "Body", name)
end

local function get_cached_world_transform(collider)
	local body = collider.Body
	local body_position = body.Position
	local body_rotation = body.Rotation
	local cache = collider.TransformCache

	if cache then
		if
			cache.BodyX == body_position.x and
			cache.BodyY == body_position.y and
			cache.BodyZ == body_position.z and
			cache.BodyRX == body_rotation.x and
			cache.BodyRY == body_rotation.y and
			cache.BodyRZ == body_rotation.z and
			cache.BodyRW == body_rotation.w
		then
			return cache.Position, cache.Rotation
		end
	else
		cache = {Position = Vec3(), Rotation = Quat()}
		collider.TransformCache = cache
	end

	local position = Quat.SetVecMul(cache.Position, body_rotation, collider.LocalPosition)
	position.x = position.x + body_position.x
	position.y = position.y + body_position.y
	position.z = position.z + body_position.z
	local rotation = Quat.SetMul(cache.Rotation, body_rotation, collider.LocalRotation):Normalize()
	cache.BodyX = body_position.x
	cache.BodyY = body_position.y
	cache.BodyZ = body_position.z
	cache.BodyRX = body_rotation.x
	cache.BodyRY = body_rotation.y
	cache.BodyRZ = body_rotation.z
	cache.BodyRW = body_rotation.w
	return position, rotation
end

function META:GetPosition()
	return get_cached_world_transform(self)
end

function META:GetPreviousPosition()
	return self.Body:GetPreviousPosition() + self.Body:GetPreviousRotation():VecMul(self.LocalPosition)
end

function META:GetRotation()
	local _, rotation = get_cached_world_transform(self)
	return rotation
end

function META:GetPreviousRotation()
	return (self.Body:GetPreviousRotation() * self.LocalRotation):GetNormalized()
end

function META:LocalToWorld(local_pos, position, rotation, out)
	position = position or self:GetPosition()
	rotation = rotation or self:GetRotation()
	out = rotation.SetVecMul(out or Vec3(), rotation, local_pos)
	out.x = out.x + position.x
	out.y = out.y + position.y
	out.z = out.z + position.z
	return out
end

function META:GeometryLocalToWorld(local_pos, position, rotation, out)
	return self.Shape:GeometryLocalToWorld(self, local_pos, position, rotation, out)
end

function META:WorldToLocal(world_pos, position, rotation, out)
	position = position or self:GetPosition()
	rotation = rotation or self:GetRotation()
	local dx = world_pos.x - position.x
	local dy = world_pos.y - position.y
	local dz = world_pos.z - position.z
	local qx = -rotation.x
	local qy = -rotation.y
	local qz = -rotation.z
	local qw = rotation.w
	local tx = 2 * (qy * dz - qz * dy)
	local ty = 2 * (qz * dx - qx * dz)
	local tz = 2 * (qx * dy - qy * dx)
	out = out or Vec3()
	out.x = dx + qw * tx + (qy * tz - qz * ty)
	out.y = dy + qw * ty + (qz * tx - qx * tz)
	out.z = dz + qw * tz + (qx * ty - qy * tx)
	return out
end

function META:GetBroadphaseAABB(position, rotation, out)
	return self.Shape:GetBroadphaseAABB(self, position, rotation, out)
end

function META:BuildCollisionLocalPoints()
	return self.Shape:BuildCollisionLocalPoints(self)
end

function META:GetCollisionLocalPoints()
	if not self.CollisionLocalPoints then
		self.CollisionLocalPoints = self:BuildCollisionLocalPoints()
	end

	return self.CollisionLocalPoints
end

function META:BuildSupportLocalPoints()
	return self.Shape:BuildSupportLocalPoints(self)
end

function META:GetSupportLocalPoints()
	if not self.SupportLocalPoints then
		self.SupportLocalPoints = self:BuildSupportLocalPoints()
	end

	return self.SupportLocalPoints
end

function META:GetHalfExtents()
	return self.Shape:GetHalfExtents(self)
end

function META:GetSphereRadius()
	local shape = self.Shape
	return shape and shape.GetRadius and shape:GetRadius() or 0
end

function META:ApplyCorrection(compliance, correction, pos, other_body, other_pos, dt)
	return self.Body:ApplyCorrection(compliance, correction, pos, other_body, other_pos, dt)
end

return META:Register()
