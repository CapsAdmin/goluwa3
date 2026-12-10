local ffi = require("ffi")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local convex_hull = import("goluwa/physics/convex_hull.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local CapsuleShape = import("goluwa/physics/shapes/capsule.lua")
local ConvexShape = import("goluwa/physics/shapes/convex.lua")
local CompoundShape = import("goluwa/physics/shapes/compound.lua")
local HeightmapShape = import("goluwa/physics/shapes/heightmap.lua")
local MeshShape = import("goluwa/physics/shapes/mesh.lua")
local wire = {}
local FloatPointer = ffi.typeof("float *")
wire.Channel = ffi.typeof([[
	struct {
		const char *input;
		uint32_t input_length;
		const char *output;
		uint32_t output_length;
		int32_t failed;
	}
]])
wire.DispatchCallback = ffi.typeof("int (*)(void *)")
wire.BodyState = ffi.typeof(
	[[
	struct {
		int32_t handle;
		int32_t ground_handle;
		int32_t ground_owner;
		uint8_t awake;
		uint8_t grounded;
		float submerged_fraction;
		float sleep_timer;
		$ position;
		$ rotation;
		$ velocity;
		$ angular_velocity;
		$ previous_position;
		$ previous_rotation;
		$ step_start_position;
		$ step_start_rotation;
		$ ground_normal;
	}
]],
	Vec3,
	Quat,
	Vec3,
	Vec3,
	Vec3,
	Quat,
	Vec3,
	Quat,
	Vec3
)
wire.BodyStateArray = ffi.typeof("$[?]", wire.BodyState)
wire.COLLISION_EVENTS = {"OnCollisionEnter", "OnCollisionStay", "OnCollisionExit"}
wire.CollisionRecord = ffi.typeof(
	[[
	struct {
		uint8_t what;
		uint8_t has_hit;
		uint8_t hit_front_face;
		int32_t owner;
		int32_t other_entity;
		int32_t self_body;
		int32_t other_body;
		float overlap;
		$ normal;
		int32_t hit_entity;
		int32_t hit_body;
		int32_t hit_collider;
		int32_t hit_mesh_entry;
		int32_t hit_triangle_index;
		float hit_distance;
		float hit_fraction;
		$ hit_position;
		$ hit_normal;
		$ hit_face_normal;
	}
]],
	Vec3,
	Vec3,
	Vec3,
	Vec3
)
wire.CollisionRecordArray = ffi.typeof("$[?]", wire.CollisionRecord)
wire.CollisionRecordPointer = ffi.typeof("$ *", wire.CollisionRecord)
wire.BodyStatePointer = ffi.typeof("$ *", wire.BodyState)

function wire.PackVec3(v)
	return {_w = "vec3", v.x, v.y, v.z}
end

function wire.PackQuat(q)
	return {_w = "quat", q.x, q.y, q.z, q.w}
end

local pack_shape

local function pack(value)
	local t = type(value)

	if t == "cdata" then
		if ffi.istype(Vec3, value) then return wire.PackVec3(value) end

		if ffi.istype(Quat, value) then return wire.PackQuat(value) end

		if ffi.istype(Vec2, value) then return {_w = "vec2", value.x, value.y} end

		error("cannot send cdata " .. tostring(ffi.typeof(value)) .. " to the physics state", 3)
	end

	if t ~= "table" then
		if t == "function" or t == "userdata" or t == "thread" then
			error("cannot send a " .. t .. " to the physics state", 3)
		end

		return value
	end

	local type_name = value.Type

	if type_name == "physics_body" or type_name == "rigid_body" then
		return {_w = "body", value.Handle}
	end

	if value.ConstraintHandle then
		return {_w = "constraint", value.ConstraintHandle}
	end

	if value.GetTypeName and type_name and type_name:starts_with("physics_shape_") then
		return pack_shape(value)
	end

	local out = {}

	for k, v in pairs(value) do
		out[k] = pack(v)
	end

	return out
end

function pack_shape(shape)
	local name = shape.Type

	if name == "physics_shape_box" then
		return {_w = "box", size = wire.PackVec3(shape:GetSize())}
	elseif name == "physics_shape_sphere" then
		return {_w = "sphere", radius = shape:GetRadius()}
	elseif name == "physics_shape_capsule" then
		return {_w = "capsule", radius = shape:GetRadius(), height = shape:GetHeight()}
	elseif name == "physics_shape_convex" then
		return {_w = "convex", hull = convex_hull.ToPlain(shape:GetResolvedHull())}
	elseif name == "physics_shape_compound" then
		local children = {}

		for i, child in ipairs(shape:GetChildren()) do
			children[i] = pack(child)
		end

		return {_w = "compound", children = children}
	elseif name == "physics_shape_heightmap" then
		-- the samples are shared, not copied: the main state keeps the array alive through its own shape
		return {
			_w = "heightmap",
			samples = tonumber(ffi.cast("uintptr_t", shape.Samples)),
			samples_x = shape.SamplesX,
			samples_z = shape.SamplesZ,
			size = pack(shape.Size),
		}
	elseif name == "physics_shape_mesh" then
		return {_w = "mesh", polygons = shape:GetWirePolygons()}
	end

	error("physics shape " .. name .. " cannot be sent to the physics state", 2)
end

wire.Pack = pack
local unpack_value

local function unpack_shape(t, kind)
	if kind == "box" then return BoxShape.New(unpack_value(t.size)) end

	if kind == "sphere" then return SphereShape.New(t.radius) end

	if kind == "capsule" then return CapsuleShape.New(t.radius, t.height) end

	if kind == "convex" then
		return ConvexShape.New(convex_hull.FromPlain(t.hull))
	end

	if kind == "compound" then
		local children = {}

		for i, child in ipairs(t.children) do
			children[i] = unpack_value(child)
		end

		return CompoundShape.New(children)
	end

	if kind == "heightmap" then
		return HeightmapShape.New{
			Samples = ffi.cast(FloatPointer, t.samples),
			SamplesX = t.samples_x,
			SamplesZ = t.samples_z,
			Size = unpack_value(t.size),
		}
	end

	if kind == "mesh" then return MeshShape.FromWirePolygons(t.polygons) end
end

function unpack_value(value)
	if type(value) ~= "table" then return value end

	local kind = value._w

	if kind == "vec3" then return Vec3(value[1], value[2], value[3]) end

	if kind == "vec2" then return Vec2(value[1], value[2]) end

	if kind == "body" then return wire.ResolveBody(value[1]) end

	if kind == "constraint" then return wire.ResolveConstraint(value[1]) end

	if kind == "quat" then return Quat(value[1], value[2], value[3], value[4]) end

	if kind then return assert(unpack_shape(value, kind), kind) end

	local out = {}

	for k, v in pairs(value) do
		out[k] = unpack_value(v)
	end

	return out
end

wire.Unpack = unpack_value
return wire
