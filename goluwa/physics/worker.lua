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
local threads = import("goluwa/bindings/threads.lua")
local body_rows = import("goluwa/physics/body_rows.lua")
local constraint = import("goluwa/physics/constraint.lua")
local constraint_kinds = import("goluwa/physics/constraints/kinds.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local worker = {}
-- seconds of a job spent on what can be put off, which says nothing about how long the steps take
worker.SpareTime = 0
local control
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
local call_output = buffer.new()
local job_output = buffer.new()
local output = call_output
local stepped = false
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
	local Handles = ffi.typeof("int32_t[?]")
	local handles = Handles(64)
	local capacity = 64

	-- the vectors are in the shared rows already; the flags kept in Lua are written next to them for the bodies the main state has to look at
	function worker.WriteStates()
		local queue = RigidBody.PublishQueue
		local queued_count = #queue

		if queued_count > capacity then
			while capacity < queued_count do
				capacity = capacity * 2
			end

			handles = Handles(capacity)
		end

		local count = 0

		for i = 1, queued_count do
			local body = queue[i]
			queue[i] = nil

			if body.Handle then
				local row = body.Row
				handles[count] = body.Handle
				count = count + 1
				row.awake = body.Awake and 1 or 0
				row.grounded = body.Grounded and 1 or 0
				local ground_body = body.GroundBody
				row.ground_handle = ground_body and ground_body:GetBody().Handle or 0
				row.ground_owner = body.GroundEntity or 0
				row.submerged_fraction = body.SubmergedFraction or 0
				row.sleep_timer = body.SleepTimer or 0
			end
		end

		RigidBody.PublishStamp = RigidBody.PublishStamp + 1
		return tonumber(ffi.cast("uintptr_t", handles)), count
	end
end

local events = {}

local function queue_event(record)
	events[#events + 1] = record
end

local function body_handle(body)
	return body and body:GetBody().Handle or nil
end

-- plain arrays, read by position on the main side, so a hit also survives being sent inside a wire packed result
local function pack_vec3(v)
	return v and {v.x, v.y, v.z} or nil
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

local reply_hit

do
	local record = wire.QueryHit()
	local SIZE = ffi.sizeof(wire.QueryHit)
	local HIT = wire.HIT

	function reply_hit(hit)
		local fields = 0

		if hit then
			fields = HIT.Present
			local entity, handle, collider = hit.entity, body_handle(hit.rigid_body), hit.collider

			if entity then
				fields = fields + HIT.Entity
				record.entity = entity
			end

			if handle then
				fields = fields + HIT.Body
				record.body = handle
			end

			if collider and collider.ColliderIndex then
				fields = fields + HIT.Collider
				record.collider = collider.ColliderIndex
			end

			if hit.mesh_entry then
				fields = fields + HIT.MeshEntry
				record.mesh_entry = hit.mesh_entry
			end

			if hit.primitive_index then
				fields = fields + HIT.PrimitiveIndex
				record.primitive_index = hit.primitive_index
			end

			if hit.triangle_index then
				fields = fields + HIT.TriangleIndex
				record.triangle_index = hit.triangle_index
			end

			if hit.fraction then
				fields = fields + HIT.Fraction
				record.fraction = hit.fraction
			end

			if hit.distance then
				fields = fields + HIT.Distance
				record.distance = hit.distance
			end

			if hit.exit_distance then
				fields = fields + HIT.ExitDistance
				record.exit_distance = hit.exit_distance
			end

			if hit.position then
				fields = fields + HIT.Position
				record.position = hit.position
			end

			if hit.point then
				fields = fields + HIT.Point
				record.point = hit.point
			end

			if hit.normal then
				fields = fields + HIT.Normal
				record.normal = hit.normal
			end

			if hit.face_normal then
				fields = fields + HIT.FaceNormal
				record.face_normal = hit.face_normal
			end

			if hit.front_face ~= nil then
				fields = fields + (hit.front_face and HIT.FrontFace or HIT.BackFace)
			end
		end

		record.fields = fields
		output:putcdata(record, SIZE)
	end
end

-- impacts, contacts and collisions of a step are written into growing ffi record arrays the main state reads after the step
local function new_records(Array, Record)
	return {
		array = Array(256),
		capacity = 256,
		count = 0,
		Array = Array,
		size = ffi.sizeof(Record),
	}
end

local function push_record(records)
	local count = records.count

	if count == records.capacity then
		local grown = records.Array(count * 2)
		ffi.copy(grown, records.array, records.size * count)
		records.array = grown
		records.capacity = count * 2
	end

	records.count = count + 1
	return records.array[count]
end

local function write_hit(record, hit, fallback_normal)
	if not hit then
		record.present = 0
		return
	end

	local collider = hit.collider
	record.present = 1
	record.front_face = hit.front_face == false and 0 or 1
	record.entity = hit.entity or 0
	record.body = body_handle(hit.rigid_body) or 0
	record.collider = collider and collider.ColliderIndex or 0
	record.mesh_entry = hit.mesh_entry or 0
	record.triangle_index = hit.triangle_index or -1
	record.distance = hit.distance or 0
	record.fraction = hit.fraction or 0
	record.position:CopyFrom(hit.position)
	record.point:CopyFrom(hit.point or hit.position)
	record.normal:CopyFrom(hit.normal or fallback_normal)
	record.face_normal:CopyFrom(hit.face_normal or hit.normal or fallback_normal)
end

local event_records = new_records(wire.EventRecordArray, wire.EventRecord)
local collision_records = new_records(wire.CollisionRecordArray, wire.CollisionRecord)
local write_pair_event

do
	local SURFACE_BACKOFF = 0.25
	local SURFACE_PROBE = 2
	local candidates = {}
	local SURFACE_OPTIONS = {IncludeRigidBodies = true, Candidates = candidates}
	local origin = Vec3()
	local direction = Vec3()

	-- the surface of a static or kinematic side under the contact point, found here so the main state does not trace for it; a dynamic side has none
	local function surface_hit(body, position, sign, normal)
		if not body or body:IsDynamic() then return nil end

		candidates[1] = body:GetBody()
		direction.x, direction.y, direction.z = normal.x * sign, normal.y * sign, normal.z * sign
		origin.x = position.x - direction.x * SURFACE_BACKOFF
		origin.y = position.y - direction.y * SURFACE_BACKOFF
		origin.z = position.z - direction.z * SURFACE_BACKOFF
		return physics.RayCast(origin, direction, SURFACE_PROBE, nil, nil, SURFACE_OPTIONS)
	end

	function write_pair_event(kind, info)
		local record = push_record(event_records)
		local normal, position = info.normal, info.position
		record.kind = kind
		record.entity_a = info.entity_a or 0
		record.entity_b = info.entity_b or 0
		record.body_a = body_handle(info.body_a) or 0
		record.body_b = body_handle(info.body_b) or 0
		record.normal:CopyFrom(normal)
		record.position:CopyFrom(position)
		write_hit(record.hit_a, info.hit_a or surface_hit(info.body_a, position, -1, normal), normal)
		write_hit(record.hit_b, surface_hit(info.body_b, position, 1, normal), normal)
		return record
	end
end

event.AddListener("PhysicsImpact", "worker", function(impact)
	write_pair_event(wire.IMPACT, impact).speed = impact.speed
end)

event.AddListener("PhysicsContact", "worker", function(contact)
	local record = write_pair_event(wire.CONTACT, contact)
	record.slip = contact.slip
	record.roll = contact.roll
	record.roller = body_handle(contact.roller) or 0
end)

local COLLISION_KINDS = {}

for i, what in ipairs(wire.COLLISION_EVENTS) do
	COLLISION_KINDS[what] = i
end

event.AddListener("PhysicsCollision", "worker", function(what, owner, other_entity, info)
	local record = push_record(collision_records)
	record.what = COLLISION_KINDS[what]
	record.owner = owner
	record.other_entity = other_entity or 0
	record.self_body = body_handle(info.self_body) or 0
	record.other_body = body_handle(info.other_body) or 0
	record.overlap = info.overlap
	record.normal:CopyFrom(info.normal)
	write_hit(record.hit, info.hit, info.normal)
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

-- one reply covers every step of a dispatch: the states the bodies ended with and the events of all the steps
local function reply_step()
	local states, count = worker.WriteStates()
	output:encode(states)
	output:encode(count)
	output:encode(events)
	output:encode(physics.StepIndex or 0)
	output:encode(physics.Time)
	output:encode(tonumber(ffi.cast("uintptr_t", collision_records.array)))
	output:encode(collision_records.count)
	output:encode(tonumber(ffi.cast("uintptr_t", event_records.array)))
	output:encode(event_records.count)
	collision_records.count = 0
	event_records.count = 0
	events = {}
end

function handlers.config(key, value)
	physics[key] = wire.Unpack(value)
end

local chunks = {}

function handlers.arena_chunk()
	local index = input:decode()
	chunks[index] = ffi.cast(body_rows.RowPointer, input:decode())
end

-- the main state has reset the row and written the initial pose into it
function handlers.create()
	local handle = input:decode()
	local owner = input:decode()
	local props = wire.Unpack(input:decode())
	local row = chunks[math.floor((handle - 1) / body_rows.CHUNK_SIZE)][(
		handle - 1
	) % body_rows.CHUNK_SIZE]
	props.Owner = owner
	props.Handle = handle
	props.Row = row
	body_rows.Bind(props, row, body_rows.SHARED_FIELDS)
	body_rows.Bind(props, row, body_rows.SOLVER_FIELDS)
	local body = RigidBody:CreateObject(props)
	bodies[handle] = body
	body:Initialize()

	if body.WorldGeometry then body:OnWorldGeometryChanged() end

	if body.FilterMask ~= -1 then body:OnFilterMaskChanged() end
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
	body:MarkStray()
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

local function read_quat(out)
	out.x, out.y, out.z, out.w = input:decode(), input:decode(), input:decode(), input:decode()
	return out
end

function handlers.position()
	local body = get_body(input:decode())
	body:SetPosition(read_vec3(ARG_A))
end

function handlers.rotation()
	local body = get_body(input:decode())
	body:SetRotation(read_quat(ARG_QUAT))
end

function handlers.velocity()
	local body = get_body(input:decode())
	body:SetVelocity(read_vec3(ARG_A))
end

function handlers.angular_velocity()
	local body = get_body(input:decode())
	body:SetAngularVelocity(read_vec3(ARG_A))
end

function handlers.previous_position()
	local body = get_body(input:decode())
	body:SetPreviousPosition(read_vec3(ARG_A))
end

function handlers.previous_rotation()
	local body = get_body(input:decode())
	body:SetPreviousRotation(read_quat(ARG_QUAT))
end

function handlers.teleport()
	local body = get_body(input:decode())
	body:Teleport(read_vec3(ARG_A), read_quat(ARG_QUAT))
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

function handlers.fluid_grid()
	fluid.grid = input:decode() or nil
end

function handlers.tick()
	local dt = input:decode()
	physics.StepTicks = input:decode()
	physics.Time = input:decode()
	local listener_time = input:decode()
	local slow_step_time = input:decode()
	local start = get_time()
	physics.Step(dt)
	physics.StepTicks = 1
	local step_time = get_time() - start

	if listener_time + step_time > slow_step_time then
		slow_step.Report(physics, listener_time, step_time)
	elseif physics.TimeIslands then
		slow_step.Relax(physics)
	end

	-- removed objects are made NULL by a main loop Update listener, which this state does not have; the step has let go of them by now
	objects.CheckRemovedObjects()
	stepped = true
end

function handlers.drop()
	slow_step.Drop(physics, input:decode())
end

function handlers.update()
	physics.Update(input:decode())
	objects.CheckRemovedObjects()
	stepped = true
end

function handlers.step()
	physics.Step(input:decode())
	objects.CheckRemovedObjects()
	stepped = true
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
		reply_hit(physics.RayCast(origin, direction, max_distance, ignore_entity, filter_fn, options))
	end

	function handlers.sweep()
		local origin = read_vec3(Vec3())
		local movement = read_vec3(Vec3())
		local radius = input:decode()
		local ignore_entity = input:decode()
		local filter_fn = read_query_filter()
		local options = read_options()
		reply_hit(physics.Sweep(origin, movement, radius, ignore_entity, filter_fn, options))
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
		reply_hit(physics.SweepCollider(collider, start, movement, ignore_entity, filter_fn, options))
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

	function worker.QueryBodies(aabb, out)
		table.clear(out)
		return sweep_candidates.CollectRigidBodyCandidates(physics, aabb, nil, nil, QUERY_OPTIONS, out)
	end

	function handlers.query_bodies()
		query_aabb.min_x, query_aabb.min_y, query_aabb.min_z = input:decode(), input:decode(), input:decode()
		query_aabb.max_x, query_aabb.max_y, query_aabb.max_z = input:decode(), input:decode(), input:decode()
		reply_bodies(worker.QueryBodies(query_aabb, query_out))
	end

	function handlers.collect_ray_candidates()
		query_aabb.min_x, query_aabb.min_y, query_aabb.min_z = input:decode(), input:decode(), input:decode()
		query_aabb.max_x, query_aabb.max_y, query_aabb.max_z = input:decode(), input:decode(), input:decode()
		local ignore_entity = input:decode()
		local filter_fn = read_query_filter()
		local options = sweep_candidates.NormalizeOptions(read_options())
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
	stepped = false

	while #input > 0 do
		local op = input:decode()
		handlers[op]()
	end

	if stepped then reply_step() end

	local pointer, length = output:ref()
	channel.output = pointer
	channel.output_length = length
end

local function on_error(err)
	return debug.traceback(tostring(err), 2)
end

-- calls and jobs reply into their own buffers: a finished job's reply is read by the main state after calls it made in between
local function dispatch(pointer, reply_buffer)
	local channel = ffi.cast(ChannelPointer, pointer)
	output = reply_buffer or call_output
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

local function thread_main(pointer)
	control = ffi.cast(wire.ThreadControlPointer, pointer)
	threads.lock_mutex(control.mutex)
	control.started = 1
	threads.signal_condition(control.done)

	while true do
		while control.pending == 0 do
			threads.wait_condition(control.work, control.mutex)
		end

		if control.pending == wire.STOP_THREAD then break end

		local start = get_time()
		worker.SpareTime = 0
		dispatch(control.channel, job_output)
		control.job_time = get_time() - start - worker.SpareTime
		control.pending = 0
		threads.signal_condition(control.done)
	end

	threads.unlock_mutex(control.mutex)
	return ffi.os == "Windows" and 0 or nil
end

-- the main state enters this state while the thread waits on the condition, which must not be a C call from a trace
jit.off(thread_main)

-- whether the main state waits to get in, for long work in a job that can stop and go on in the next one
function worker.IsWanted()
	return control ~= nil and control.wanted ~= 0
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
	physics.QueryBodies = worker.QueryBodies
	worker.physics = physics
	worker.bodies = bodies
	worker.PackHit = pack_hit
	RigidBody.Publishing = true
	worker.callback = ffi.cast(wire.DispatchCallback, dispatch)
	worker.thread_callback = ffi.cast(threads.thread_entry_t, thread_main)
	worker.entry_points = wire.EntryPoints(worker.callback, worker.thread_callback)
	return tostring(ffi.cast("uintptr_t", ffi.cast(wire.EntryPointsPointer, worker.entry_points)))
end

return worker
