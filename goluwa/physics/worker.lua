local ffi = require("ffi")
local buffer = require("string.buffer")
local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local get_time = import("goluwa/bindings/time.lua")
local Physics = import("goluwa/physics/physics.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local world_step = import("goluwa/physics/world_step.lua")
local slow_step = import("goluwa/physics/slow_step.lua")
local sweep_candidates = import("goluwa/physics/sweep_candidates.lua")
local stats = import("goluwa/physics/stats.lua")
local fluid = import("goluwa/physics/fluid.lua")
local triangle_scalar = import("goluwa/physics/triangle_scalar.lua")
local wire = import("goluwa/physics/wire.lua")
local constraint = import("goluwa/physics/constraint.lua")
local constraint_kinds = import("goluwa/physics/constraints/kinds.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local worker = {}
local physics
local bodies = {}
local constraints = {}
local handlers = {}

function wire.ResolveBody(handle)
	return bodies[handle]
end

function wire.ResolveConstraint(handle)
	return constraints[handle]
end

local input = buffer.new()
local output = buffer.new()
local ChannelPointer = ffi.typeof("$ *", wire.Channel)
local ARG_A = Vec3()
local ARG_B = Vec3()
local ARG_QUAT = Quat()

local function read_vec3(out)
	out.x, out.y, out.z = input:decode(), input:decode(), input:decode()
	return out
end

local function get_body(handle)
	return bodies[handle] or error("unknown physics body handle " .. tostring(handle), 2)
end

do
	local states = ffi.new(wire.BodyStateArray, 64)
	local capacity = 64

	function worker.WriteStates()
		local queue = RigidBody.PublishQueue
		local queued_count = #queue

		if queued_count > capacity then
			while capacity < queued_count do
				capacity = capacity * 2
			end

			states = ffi.new(wire.BodyStateArray, capacity)
		end

		local count = 0

		for i = 1, queued_count do
			local body = queue[i]
			queue[i] = nil

			if body.Handle then
				local state = states[count]
				count = count + 1
				state.handle = body.Handle
				state.awake = body.Awake and 1 or 0
				state.grounded = body.Grounded and 1 or 0
				local ground_body = body.GroundBody
				state.ground_handle = ground_body and ground_body:GetBody().Handle or 0
				state.ground_owner = body.GroundEntity or 0
				state.submerged_fraction = body.SubmergedFraction or 0
				state.sleep_timer = body.SleepTimer or 0
				state.position:CopyFrom(body.Position)
				state.rotation:CopyFrom(body.Rotation)
				state.velocity:CopyFrom(body.Velocity)
				state.angular_velocity:CopyFrom(body.AngularVelocity)
				state.previous_position:CopyFrom(body.PreviousPosition)
				state.previous_rotation:CopyFrom(body.PreviousRotation)
				state.step_start_position:CopyFrom(body.StepStartPosition)
				state.step_start_rotation:CopyFrom(body.StepStartRotation)
				state.ground_normal:CopyFrom(body.GroundNormal)
			end
		end

		RigidBody.PublishStamp = RigidBody.PublishStamp + 1
		return tonumber(ffi.cast("uintptr_t", states)), count
	end
end

local events = {}

local function queue_event(record)
	events[#events + 1] = record
end

local function body_handle(body)
	return body and body:GetBody().Handle or nil
end

local function pack_vec3(v)
	return v and wire.PackVec3(v) or nil
end

local function pack_hit(hit)
	if not hit then return nil end

	local collider = hit.collider
	return {
		entity = hit.entity,
		rigid_body = body_handle(hit.rigid_body),
		collider = collider and collider.ColliderIndex or nil,
		position = pack_vec3(hit.position),
		point = pack_vec3(hit.point),
		normal = pack_vec3(hit.normal),
		face_normal = pack_vec3(hit.face_normal),
		fraction = hit.fraction,
		distance = hit.distance,
		exit_distance = hit.exit_distance,
		front_face = hit.front_face,
		primitive_index = hit.primitive_index,
		triangle_index = hit.triangle_index,
		mesh_entry = hit.mesh_entry,
	}
end

worker.PackHit = pack_hit

event.AddListener("PhysicsImpact", "worker", function(impact)
	queue_event{
		kind = "impact",
		entity_a = impact.entity_a,
		entity_b = impact.entity_b,
		body_a = body_handle(impact.body_a),
		body_b = body_handle(impact.body_b),
		normal = pack_vec3(impact.normal),
		position = pack_vec3(impact.position),
		speed = impact.speed,
		hit_a = pack_hit(impact.hit_a),
	}
end)

event.AddListener("PhysicsContact", "worker", function(contact)
	queue_event{
		kind = "contact",
		entity_a = contact.entity_a,
		entity_b = contact.entity_b,
		body_a = body_handle(contact.body_a),
		body_b = body_handle(contact.body_b),
		normal = pack_vec3(contact.normal),
		position = pack_vec3(contact.position),
		slip = contact.slip,
		roll = contact.roll,
		roller = body_handle(contact.roller),
		hit_a = pack_hit(contact.hit_a),
	}
end)

local collisions = ffi.new(wire.CollisionRecordArray, 256)
local collision_capacity = 256
local collision_count = 0
local COLLISION_KINDS = {}

for i, what in ipairs(wire.COLLISION_EVENTS) do
	COLLISION_KINDS[what] = i
end

-- collisions are many (every touching pair every step), so they go into ffi records instead of tables
event.AddListener("PhysicsCollision", "worker", function(what, owner, other_entity, info)
	if collision_count == collision_capacity then
		local grown = ffi.new(wire.CollisionRecordArray, collision_capacity * 2)
		ffi.copy(grown, collisions, ffi.sizeof(wire.CollisionRecord) * collision_capacity)
		collisions = grown
		collision_capacity = collision_capacity * 2
	end

	local record = collisions[collision_count]
	collision_count = collision_count + 1
	record.what = COLLISION_KINDS[what]
	record.owner = owner
	record.other_entity = other_entity or 0
	record.self_body = body_handle(info.self_body) or 0
	record.other_body = body_handle(info.other_body) or 0
	record.overlap = info.overlap
	record.normal:CopyFrom(info.normal)
	local hit = info.hit

	if hit then
		local collider = hit.collider
		record.has_hit = 1
		record.hit_front_face = hit.front_face == false and 0 or 1
		record.hit_entity = hit.entity or 0
		record.hit_body = body_handle(hit.rigid_body) or 0
		record.hit_collider = collider and collider.ColliderIndex or 0
		record.hit_mesh_entry = hit.mesh_entry or 0
		record.hit_triangle_index = hit.triangle_index or -1
		record.hit_distance = hit.distance or 0
		record.hit_fraction = hit.fraction or 0
		record.hit_position:CopyFrom(hit.position)
		record.hit_normal:CopyFrom(hit.normal or info.normal)
		record.hit_face_normal:CopyFrom(hit.face_normal or hit.normal or info.normal)
	else
		record.has_hit = 0
	end
end)

event.AddListener("PhysicsConstraintRemoved", "worker", function(constraint)
	local handle = constraint.ConstraintHandle

	if constraints[handle] ~= constraint then return end

	constraints[handle] = nil
	queue_event{kind = "constraint_removed", constraint = handle}
end)

event.AddListener("PhysicsConstraintBroken", "worker", function(constraint)
	constraints[constraint.ConstraintHandle] = nil
	queue_event{kind = "constraint_broken", constraint = constraint.ConstraintHandle}
end)

-- removed objects are made NULL by a main loop Update listener, which this state does not have; the step has let go of them by now
local function reply_step()
	objects.CheckRemovedObjects()
	local states, count = worker.WriteStates()
	output:encode(states)
	output:encode(count)
	output:encode(events)
	output:encode(physics.StepIndex or 0)
	output:encode(physics.Time)
	output:encode(tonumber(ffi.cast("uintptr_t", collisions)))
	output:encode(collision_count)
	collision_count = 0
	events = {}
end

function handlers.config(key, value)
	physics[key] = wire.Unpack(value)
end

function handlers.create()
	local handle = input:decode()
	local owner = input:decode()
	local props = wire.Unpack(input:decode())
	read_vec3(ARG_A)
	local qx, qy, qz, qw = input:decode(), input:decode(), input:decode(), input:decode()
	props.Owner = owner
	props.Handle = handle
	local body = RigidBody:CreateObject(props)
	bodies[handle] = body
	body:Initialize()

	if body.WorldGeometry then body:OnWorldGeometryChanged() end

	if body.FilterMask ~= -1 then body:OnFilterMaskChanged() end

	body:ApplyPose(ARG_A.x, ARG_A.y, ARG_A.z, qx, qy, qz, qw)
	body.StepStartPosition:CopyFrom(body.Position)
	body.StepStartRotation:CopyFrom(body.Rotation)
end

function handlers.remove()
	local handle = input:decode()
	local body = get_body(handle)
	bodies[handle] = nil
	body.Handle = nil
	body:Remove()
end

function handlers.set()
	local body = get_body(input:decode())
	local key = input:decode()
	body["Set" .. key](body, wire.Unpack(input:decode()))
end

function handlers.geometry()
	local body = get_body(input:decode())
	body.Shape = wire.Unpack(input:decode())
	body.Shapes = wire.Unpack(input:decode())
	body.ColliderScale = wire.Unpack(input:decode())
	body:OnGeometryChanged()
end

function handlers.rebuild()
	get_body(input:decode()):OnGeometryChanged()
end

function handlers.pose()
	local body = get_body(input:decode())
	body:SetPendingPose(
		input:decode(),
		input:decode(),
		input:decode(),
		input:decode(),
		input:decode(),
		input:decode(),
		input:decode()
	)
end

function handlers.apply_pose()
	local body = get_body(input:decode())
	body:ApplyPose(
		input:decode(),
		input:decode(),
		input:decode(),
		input:decode(),
		input:decode(),
		input:decode(),
		input:decode()
	)
end

function handlers.refresh_mass()
	get_body(input:decode()):RefreshMassProperties()
end

function handlers.velocity()
	local body = get_body(input:decode())
	body:SetVelocity(read_vec3(ARG_A))
end

function handlers.angular_velocity()
	local body = get_body(input:decode())
	body:SetAngularVelocity(read_vec3(ARG_A))
end

function handlers.position()
	local body = get_body(input:decode())
	body:SetPosition(read_vec3(ARG_A))
end

function handlers.rotation()
	local body = get_body(input:decode())
	ARG_QUAT.x, ARG_QUAT.y, ARG_QUAT.z, ARG_QUAT.w = input:decode(), input:decode(), input:decode(), input:decode()
	body:SetRotation(ARG_QUAT)
end

function handlers.previous_position()
	local body = get_body(input:decode())
	body:SetPreviousPosition(read_vec3(ARG_A))
end

function handlers.previous_rotation()
	local body = get_body(input:decode())
	ARG_QUAT.x, ARG_QUAT.y, ARG_QUAT.z, ARG_QUAT.w = input:decode(), input:decode(), input:decode(), input:decode()
	body:SetPreviousRotation(ARG_QUAT)
end

function handlers.teleport()
	local body = get_body(input:decode())
	read_vec3(ARG_A)
	ARG_QUAT.x, ARG_QUAT.y, ARG_QUAT.z, ARG_QUAT.w = input:decode(), input:decode(), input:decode(), input:decode()
	body:Teleport(ARG_A, ARG_QUAT)
end

function handlers.impulse()
	local body = get_body(input:decode())
	read_vec3(ARG_A)

	if input:decode() then
		body:ApplyImpulse(ARG_A, read_vec3(ARG_B))
	else
		body:ApplyImpulse(ARG_A)
	end
end

function handlers.angular_impulse()
	local body = get_body(input:decode())
	body:ApplyAngularImpulse(read_vec3(ARG_A))
end

function handlers.force()
	local body = get_body(input:decode())
	read_vec3(ARG_A)

	if input:decode() then
		body:ApplyForce(ARG_A, read_vec3(ARG_B))
	else
		body:ApplyForce(ARG_A)
	end
end

function handlers.torque()
	local body = get_body(input:decode())
	body:ApplyTorque(read_vec3(ARG_A))
end

function handlers.wake()
	get_body(input:decode()):Wake()
end

function handlers.sleep()
	get_body(input:decode()):Sleep()
end

function handlers.grounded()
	get_body(input:decode()):SetGrounded(input:decode())
end

function handlers.ignore()
	local body = get_body(input:decode())
	body:IgnoreCollisionWith(get_body(input:decode()))
end

function handlers.restore()
	local body = get_body(input:decode())
	body:RestoreCollisionWith(get_body(input:decode()))
end

local function get_constraint(handle)
	return assert(constraints[handle], "unknown physics constraint handle")
end

function handlers.constraint_create()
	local handle = input:decode()
	local kind = input:decode()
	local args = wire.Unpack(input:decode())
	local obj = constraint_kinds[kind](unpack(args, 1, args.n))
	obj.ConstraintHandle = handle
	constraints[handle] = obj
end

local function pack_results(...)
	return wire.Pack{n = select("#", ...), ...}
end

function handlers.constraint_call()
	local obj = get_constraint(input:decode())
	local method = input:decode()
	local args = wire.Unpack(input:decode())
	output:encode(pack_results(obj[method](obj, unpack(args, 1, args.n))))
end

function handlers.constraint_get()
	local obj = get_constraint(input:decode())
	output:encode(wire.Pack(obj[input:decode()]))
end

function handlers.constraint_set()
	local obj = get_constraint(input:decode())
	local key = input:decode()
	obj[key] = wire.Unpack(input:decode())
end

function handlers.constraint_remove()
	local handle = input:decode()
	local obj = constraints[handle]
	constraints[handle] = nil

	if obj and obj:IsValid() then obj:Remove() end
end

function handlers.constraint_remove_all()
	table.clear(constraints)
	constraint.RemoveAllConstraints()
end

function handlers.fluid_regions()
	fluid.regions = input:decode()
end

function handlers.fluid_waves()
	fluid.waves = input:decode()
end

function handlers.tick()
	local dt = input:decode()
	physics.Time = input:decode()
	local listener_time = input:decode()
	local slow_step_time = input:decode()
	local start = get_time()
	physics.Step(dt)
	local step_time = get_time() - start

	if listener_time + step_time > slow_step_time then
		slow_step.Report(physics, listener_time, step_time)
	elseif physics.TimeIslands then
		slow_step.Relax(physics)
	end

	reply_step()
end

function handlers.drop()
	slow_step.Drop(physics, input:decode())
end

function handlers.update()
	physics.Update(input:decode())
	reply_step()
end

function handlers.step()
	physics.Step(input:decode())
	reply_step()
end

function handlers.reset()
	physics.ResetState()
end

do
	local ignored = {}

	local function filter(owner)
		return not ignored[owner]
	end

	local function read_query_filter()
		table.clear(ignored)
		local ignore_list = input:decode()

		if not ignore_list then return nil end

		for i = 1, #ignore_list do
			ignored[ignore_list[i]] = true
		end

		return filter
	end

	local function read_options()
		local options = input:decode()

		if options and options.Rotation then
			options.Rotation = wire.Unpack(options.Rotation)
		end

		if options and options.Candidates then
			local candidates = options.Candidates

			for i = 1, #candidates do
				candidates[i] = get_body(candidates[i])
			end
		end

		return options
	end

	function handlers.raycast()
		local origin = read_vec3(Vec3())
		local direction = read_vec3(Vec3())
		local max_distance = input:decode()
		local ignore_entity = input:decode()
		local filter_fn = read_query_filter()
		local options = read_options()
		output:encode(
			pack_hit(physics.RayCast(origin, direction, max_distance, ignore_entity, filter_fn, options))
		)
	end

	function handlers.sweep()
		local origin = read_vec3(Vec3())
		local movement = read_vec3(Vec3())
		local radius = input:decode()
		local ignore_entity = input:decode()
		local filter_fn = read_query_filter()
		local options = read_options()
		output:encode(
			pack_hit(physics.Sweep(origin, movement, radius, ignore_entity, filter_fn, options))
		)
	end

	function handlers.sweep_collider()
		local body = get_body(input:decode())
		local index = input:decode()
		local collider = index and body:GetColliders()[index] or body
		local start = read_vec3(Vec3())
		local movement = read_vec3(Vec3())
		local ignore_entity = input:decode()
		local filter_fn = read_query_filter()
		local options = read_options()
		output:encode(
			pack_hit(physics.SweepCollider(collider, start, movement, ignore_entity, filter_fn, options))
		)
	end

	local query_aabb = AABB(0, 0, 0, 0, 0, 0)
	local query_out = {}
	local QUERY_OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}

	local function reply_bodies(list)
		local handles = {}

		for i = 1, #list do
			local handle = list[i].Handle

			if handle then handles[#handles + 1] = handle end
		end

		output:encode(handles)
	end

	function handlers.query_bodies()
		query_aabb.min_x, query_aabb.min_y, query_aabb.min_z = input:decode(), input:decode(), input:decode()
		query_aabb.max_x, query_aabb.max_y, query_aabb.max_z = input:decode(), input:decode(), input:decode()
		table.clear(query_out)
		sweep_candidates.CollectRigidBodyCandidates(physics, query_aabb, nil, nil, QUERY_OPTIONS, query_out)
		reply_bodies(query_out)
	end

	function handlers.collect_ray_candidates()
		query_aabb.min_x, query_aabb.min_y, query_aabb.min_z = input:decode(), input:decode(), input:decode()
		query_aabb.max_x, query_aabb.max_y, query_aabb.max_z = input:decode(), input:decode(), input:decode()
		local ignore_entity = input:decode()
		local filter_fn = read_query_filter()
		local options = read_options()
		table.clear(query_out)
		sweep_candidates.CollectRigidBodyCandidates(physics, query_aabb, ignore_entity, filter_fn, options, query_out)
		reply_bodies(query_out)
	end
end

do
	local compiled = {}

	function handlers.exec()
		local source = input:decode()
		local args = wire.Unpack(input:decode())
		local fn = compiled[source]

		if not fn then
			fn = assert(load(source, "=physics_exec"))
			compiled[source] = fn
		end

		output:encode(wire.Pack{n = 1, fn(worker, unpack(args, 1, args.n))})
	end
end

function handlers.hot_reload()
	local module_path = input:decode()
	local loaded = import.loaded[module_path] ~= nil

	if loaded then
		import("goluwa/filesystem/watcher.lua").ReloadModule(module_path)
	end

	output:encode(loaded)
end

function handlers.stats()
	local method = input:decode()
	output:encode((stats[method](stats)))
end

local function dispatch_unprotected(channel)
	input:set(channel.input, channel.input_length)
	output:reset()

	while #input > 0 do
		local op = input:decode()
		handlers[op]()
	end

	local pointer, length = output:ref()
	channel.output = pointer
	channel.output_length = length
end

local function on_error(err)
	return debug.traceback(tostring(err), 2)
end

local function dispatch(pointer)
	local channel = ffi.cast(ChannelPointer, pointer)
	channel.failed = 0
	local ok, err = xpcall(dispatch_unprotected, on_error, channel)

	if not ok then
		output:reset()
		output:put(err)
		local pointer, length = output:ref()
		channel.output = pointer
		channel.output_length = length
		channel.failed = 1
	end

	return 0
end

function worker.Start(config)
	config = wire.Unpack(config)
	triangle_scalar.SetAsmKernels(config.AsmKernels)
	physics = Physics.New(config)
	physics.Step = function(dt)
		return world_step.Step(physics, dt)
	end
	physics.Update = function(dt)
		return world_step.Update(physics, dt)
	end
	physics.UpdateRigidBodies = function(dt)
		return world_step.UpdateRigidBodies(physics, dt)
	end
	worker.physics = physics
	worker.bodies = bodies
	RigidBody.Publishing = true
	worker.callback = ffi.cast(wire.DispatchCallback, dispatch)
	return tostring(ffi.cast("uintptr_t", worker.callback))
end

return worker
