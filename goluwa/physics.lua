local ffi = require("ffi")
local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local system = import("goluwa/system.lua")
local get_time = import("goluwa/bindings/time.lua")
local remote = import("goluwa/physics/remote.lua")
local constraints = import("goluwa/physics/constraints.lua")
local wire = import("goluwa/physics/wire.lua")
local physics_constants = import("goluwa/physics/constants.lua")
local mesh_surface_contact = import("goluwa/physics/mesh_surface_contact.lua")
local stats = import("goluwa/physics/stats.lua")
local fluid = import("goluwa/physics/fluid.lua")
local ocean = import("goluwa/physics/ocean.lua")
local water = import("goluwa/render3d/water/water.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local physics = {}
local tickrate = pvars.Setup2{
	key = "phys_tickrate",
	category = "Debug",
	group = "Physics",
	store = false,
	default = 60,
	min = 1,
	max = 1000,
	help = "fixed physics steps per second. the game renders at its own rate and draws bodies between steps (phys_interpolation)",
	callback = function(hz, initial)
		if not initial then physics.SetFixedTimeStep(1 / hz) end
	end,
}
local async = pvars.Setup2{
	key = "phys_async",
	category = "Debug",
	group = "Physics",
	store = false,
	default = true,
	help = "simulate on the physics thread while the frame goes on: the steps a frame queues run during its render and are taken the next frame. off waits for every step, which keeps runs reproducible",
}
local asm_kernels = pvars.Setup2{
	key = "phys_asm_kernels",
	category = "Debug",
	group = "Physics",
	store = false,
	default = true,
	help = "use the moondust x86-64 versions of physics kernels where they exist. read when the physics state starts, set it with GOLUWA_PVARS",
}

function physics.Initialize(config)
	config = config or {}
	config.AsmKernels = asm_kernels:Get()
	config.FixedTimeStep = config.FixedTimeStep or 1 / tickrate:Get()
	config.Gravity = config.Gravity or Vec3(0, -9.81, 0)
	config.Up = config.Up or physics_constants.UP
	physics.instance = {
		FixedTimeStep = config.FixedTimeStep,
		Gravity = config.Gravity,
		Up = config.Up,
		MaxFrameTime = config.MaxFrameTime or 0.1,
		MaxStepsPerFrame = config.MaxStepsPerFrame or 8,
		SlowStepTime = config.SlowStepTime or 1,
		MaxFrameStepTime = config.MaxFrameStepTime or 0.05,
		MaxFrameWaitTime = config.MaxFrameWaitTime or 0.004,
		MaxStepTicks = config.MaxStepTicks or 3,
		FrameAccumulator = 0,
		InterpolationAlpha = 0,
		StepIndex = 0,
		Time = 0,
		TakenTime = 0,
		QueuedStepTime = config.FixedTimeStep,
		FrameTime = 0,
		DrawTime = 0,
		MovedTime = 0,
		DrawStartTime = 0,
		DrawDelay = config.FixedTimeStep,
		RayCast = physics.RayCast,
		Sweep = physics.Sweep,
		SweepCollider = physics.SweepCollider,
		RayCastAsync = physics.RayCastAsync,
		SweepAsync = physics.SweepAsync,
		SweepColliderAsync = physics.SweepColliderAsync,
	}
	RigidBody.Physics = physics.instance
	remote.Start(config)

	-- a saved module also reloads in the physics state; one only the physics state loaded must not run in this one
	event.AddListener("FileSaved", "physics_state", function(path)
		local module_path = import.SourceToPath("@" .. path)

		if not module_path then return end

		if remote.Query("hot_reload", module_path) and import.loaded[module_path] == nil then
			return true
		end
	end)

	event.AddListener(
		"Update",
		"physics",
		function(dt)
			local instance = physics.instance
			local before = instance.DrawTime

			if async:Get() then
				physics.TakeSteps()
				-- none is taken in the first frame
				dt = instance.QueuedGameTime and instance.DrawTime - before or dt
			else
				physics.UpdateFixed(dt)
			end

			instance.MovedTime = instance.MovedTime + dt
		end,
		{priority = 50}
	)

	-- queued last so calls into the physics state made during the frame find its thread idle
	event.AddListener(
		"LateUpdate",
		"physics",
		function(dt)
			if async:Get() then physics.QueueSteps(dt) end
		end,
		{priority = -100}
	)

	event.AddListener("ShutDown", "physics_state", remote.Stop)
end

function physics.SetFixedTimeStep(dt)
	physics.instance.FixedTimeStep = dt
	remote.Send("config", "FixedTimeStep", dt)
end

local read_hit
local async_queue = {}
local async_in_flight = {}
local answered_callbacks = {}

local function queue_async(record)
	if record.queued then return end

	record.queued = true
	async_queue[#async_queue + 1] = record
end

do
	local function unpack_vec3(v)
		return v and Vec3(v[1], v[2], v[3]) or nil
	end

	local function fill_mesh_hit(hit, collider, mesh_entry)
		local entry = collider:GetPhysicsShape():GetMeshPolygonEntries(collider)[mesh_entry]
		hit.primitive = entry.primitive
		hit.primitive_index = entry.primitive_index
		hit.model = entry.model
		hit.poly = entry.polygon
	end

	function physics.UnpackHit(record)
		if not record then return nil end

		local body = remote.bodies[record.rigid_body]
		local collider = body and record.collider and body:GetColliders()[record.collider] or nil
		local hit = {
			entity = remote.GetOwner(record.entity),
			entity_id = record.entity,
			rigid_body = body,
			collider = collider,
			position = unpack_vec3(record.position),
			point = unpack_vec3(record.point),
			normal = unpack_vec3(record.normal),
			face_normal = unpack_vec3(record.face_normal),
			fraction = record.fraction,
			distance = record.distance,
			exit_distance = record.exit_distance,
			front_face = record.front_face,
			primitive_index = record.primitive_index,
			triangle_index = record.triangle_index,
		}

		if record.mesh_entry and collider then
			fill_mesh_hit(hit, collider, record.mesh_entry)
		end

		return hit
	end

	local QueryHitPointer = wire.QueryHitPointer
	local QUERY_HIT_SIZE = ffi.sizeof(wire.QueryHit)
	local HIT = wire.HIT
	local band = bit.band

	function read_hit(reply)
		local record = ffi.cast(QueryHitPointer, (reply:ref()))
		local fields = record.fields

		if fields == 0 then
			reply:skip(QUERY_HIT_SIZE)
			return nil
		end

		local body = band(fields, HIT.Body) ~= 0 and remote.bodies[record.body] or nil
		local collider = body and
			band(fields, HIT.Collider) ~= 0 and
			body:GetColliders()[record.collider] or
			nil
		local entity_id = band(fields, HIT.Entity) ~= 0 and record.entity or nil
		local front_face = nil

		if band(fields, HIT.FrontFace + HIT.BackFace) ~= 0 then
			front_face = band(fields, HIT.FrontFace) ~= 0
		end

		local hit = {
			entity = remote.GetOwner(entity_id),
			entity_id = entity_id,
			rigid_body = body,
			collider = collider,
			position = band(fields, HIT.Position) ~= 0 and record.position:Copy() or nil,
			point = band(fields, HIT.Point) ~= 0 and record.point:Copy() or nil,
			normal = band(fields, HIT.Normal) ~= 0 and record.normal:Copy() or nil,
			face_normal = band(fields, HIT.FaceNormal) ~= 0 and record.face_normal:Copy() or nil,
			fraction = band(fields, HIT.Fraction) ~= 0 and record.fraction or nil,
			distance = band(fields, HIT.Distance) ~= 0 and record.distance or nil,
			exit_distance = band(fields, HIT.ExitDistance) ~= 0 and record.exit_distance or nil,
			front_face = front_face,
			primitive_index = band(fields, HIT.PrimitiveIndex) ~= 0 and record.primitive_index or nil,
			triangle_index = band(fields, HIT.TriangleIndex) ~= 0 and record.triangle_index or nil,
		}

		if band(fields, HIT.MeshEntry) ~= 0 and collider then
			fill_mesh_hit(hit, collider, record.mesh_entry)
		end

		reply:skip(QUERY_HIT_SIZE)
		return hit
	end

	local bodies = remote.bodies

	local function dispatch_event(record)
		local kind = record.kind

		if kind == "constraint_broken" then
			constraints.OnBroken(record.constraint)
		elseif kind == "constraint_removed" then
			constraints.OnRemoved(record.constraint)
		end
	end

	local COLLISION_EVENTS = wire.COLLISION_EVENTS
	local HandlePointer = ffi.typeof("const int32_t *")

	local function unpack_hit_record(record)
		if record.present == 0 then return nil end

		local body = bodies[record.body]
		local collider = body and record.collider > 0 and body:GetColliders()[record.collider] or nil
		local hit = {
			entity = remote.GetOwner(record.entity),
			entity_id = record.entity,
			rigid_body = body,
			collider = collider,
			position = record.position:Copy(),
			point = record.point:Copy(),
			normal = record.normal:Copy(),
			face_normal = record.face_normal:Copy(),
			distance = record.distance,
			fraction = record.fraction,
			front_face = record.front_face == 1,
			triangle_index = record.triangle_index >= 0 and record.triangle_index or nil,
		}

		if record.mesh_entry > 0 and collider then
			fill_mesh_hit(hit, collider, record.mesh_entry)
		end

		return hit
	end

	local function dispatch_pair_event(record)
		-- the steps ran a while ago, and what a listener did to an earlier one counts too
		if not (bodies[record.body_a] and bodies[record.body_b]) then return end

		if record.kind == wire.IMPACT then
			event.Call(
				"PhysicsImpact",
				{
					entity_a = remote.GetOwner(record.entity_a),
					entity_b = remote.GetOwner(record.entity_b),
					body_a = bodies[record.body_a],
					body_b = bodies[record.body_b],
					normal = record.normal:Copy(),
					position = record.position:Copy(),
					speed = record.speed,
					hit_a = unpack_hit_record(record.hit_a),
					hit_b = unpack_hit_record(record.hit_b),
				}
			)
		else
			event.Call(
				"PhysicsContact",
				{
					entity_a = remote.GetOwner(record.entity_a),
					entity_b = remote.GetOwner(record.entity_b),
					body_a = bodies[record.body_a],
					body_b = bodies[record.body_b],
					normal = record.normal:Copy(),
					position = record.position:Copy(),
					slip = record.slip,
					roll = record.roll,
					roller = bodies[record.roller],
					hit_a = unpack_hit_record(record.hit_a),
					hit_b = unpack_hit_record(record.hit_b),
				}
			)
		end
	end

	local function dispatch_collision(record)
		local owner = remote.GetOwner(record.owner)
		local what = COLLISION_EVENTS[record.what]

		if not (owner and owner.HasLocalEventHandler and owner:HasLocalEventHandler(what)) then
			return
		end

		local other_entity = remote.GetOwner(record.other_entity)
		owner:CallLocalEvent(
			what,
			other_entity,
			{
				self_body = bodies[record.self_body],
				other_body = bodies[record.other_body],
				other_entity = other_entity,
				normal = record.normal:Copy(),
				overlap = record.overlap,
				hit = unpack_hit_record(record.hit),
			}
		)
	end

	-- the async queries and deferred code a job carried ran after its steps and answered first; a query a filter rejects is asked again without that owner
	local function take_async_results(reply)
		for i = 1, #async_in_flight do
			local record = async_in_flight[i]
			async_in_flight[i] = nil

			if record.code then
				record.result = wire.Unpack(reply:decode())[1]
				record.done = true
			else
				local hit = read_hit(reply)
				local filter_fn = record.filter_fn

				if hit and filter_fn and not filter_fn(hit.entity, hit.rigid_body) then
					local ignored = record.ignored or {}
					record.ignored = ignored
					ignored[#ignored + 1] = assert(hit.entity_id, "a filtered query hit a body without an owner")
					queue_async(record)
				else
					record.result = hit
					record.done = true

					if record.callback then
						answered_callbacks[#answered_callbacks + 1] = record
					end
				end
			end
		end
	end

	-- with a draw_alpha the bodies go on from where that draws them instead of from where the step started
	function physics.ApplyStepReply(reply, draw_alpha)
		take_async_results(reply)
		local address, count, events, step_index, time = reply:decode(), reply:decode(), reply:decode(), reply:decode(), reply:decode()
		local collisions, collision_count = ffi.cast(wire.CollisionRecordPointer, reply:decode()), reply:decode()
		local pair_events, pair_event_count = ffi.cast(wire.EventRecordPointer, reply:decode()), reply:decode()
		local instance = physics.instance
		-- steps queued after this job already counted themselves
		instance.StepIndex = math.max(instance.StepIndex, step_index)
		instance.Time = time
		instance.TakenTime = time
		instance.DrawStartTime = draw_alpha and instance.DrawTime or time - instance.QueuedStepTime
		local handles = ffi.cast(HandlePointer, address)

		for i = 0, count - 1 do
			local body = bodies[handles[i]]

			if body then body:ApplyState(draw_alpha) end
		end

		for i = 1, #events do
			dispatch_event(events[i])
		end

		for i = 0, pair_event_count - 1 do
			dispatch_pair_event(pair_events[i])
		end

		for i = 0, collision_count - 1 do
			dispatch_collision(collisions[i])
		end

		remote.RecycleHandles()

		-- game code, which may do anything, so it runs once the reply has been read and applied
		for i = 1, #answered_callbacks do
			local record = answered_callbacks[i]
			answered_callbacks[i] = nil
			record.callback(record.result)
		end
	end
end

function physics.FinishSteps()
	remote.Sync()
	local reply = remote.TakeReply()

	if reply then physics.ApplyStepReply(reply) end
end

local function submit_job()
	for i = 1, #async_queue do
		local record = async_queue[i]
		async_queue[i] = nil
		record.queued = false
		local collider = record.collider

		if record.code then
			remote.Send("exec", record.code, record.args)
			async_in_flight[#async_in_flight + 1] = record
		-- the body of a collider may be gone by the time the job is sent
		elseif not collider or collider:IsValid() and collider:GetBody().Handle then
			record.send(
				remote.Send,
				record.ignored,
				record.a,
				record.b,
				record.c,
				record.ignore_id,
				record.options
			)
			async_in_flight[#async_in_flight + 1] = record
		end
	end

	remote.Submit()
end

local function run_job()
	submit_job()
	physics.FinishSteps()
end

function physics.GetConstraints()
	return constraints.GetConstraints()
end

function physics.RemoveAllConstraints()
	return constraints.RemoveAllConstraints()
end

local sync_fluid

do
	local sent_waves
	local sent_regions = 0
	local sent_grid

	function sync_fluid(time)
		local waves = fluid.GetOceanLevel() and water.GetOceanWaves() or nil
		fluid.Refresh(time, waves)

		if waves ~= sent_waves then
			sent_waves = waves
			remote.Send("fluid_waves", waves and ocean.ToPlain(waves))
		end

		if fluid.grid ~= sent_grid then
			sent_grid = fluid.grid
			remote.Send("fluid_grid", sent_grid or false)
		end

		local regions = fluid.regions

		if regions[1] or sent_regions > 0 then
			sent_regions = #regions
			remote.Send("fluid_regions", regions)
		end
	end
end

function physics.Step(dt)
	if not dt or dt <= 0 then return end

	physics.FinishSteps()
	physics.instance.QueuedStepTime = dt
	sync_fluid(physics.instance.Time)
	remote.Tick("step", dt)
	run_job()
end

function physics.Update(dt)
	if not dt or dt <= 0 then return 0 end

	physics.FinishSteps()
	local instance = physics.instance
	instance.FrameAccumulator = 0
	instance.InterpolationAlpha = 1
	local step_index = instance.StepIndex
	sync_fluid(instance.Time)
	remote.Tick("update", dt)
	run_job()
	return instance.StepIndex - step_index
end

-- ticks above one make one longer step of them, with as many more substeps
local function run_tick(instance, game_time, ticks)
	local dt = instance.FixedTimeStep * ticks
	instance.Time = game_time - instance.FrameAccumulator
	local tick_start = get_time()
	event.Call("PhysicsUpdate", dt)
	sync_fluid(instance.Time)
	remote.Tick("tick", dt, ticks, instance.Time, get_time() - tick_start, instance.SlowStepTime)
	instance.StepIndex = instance.StepIndex + 1
	instance.FrameAccumulator = instance.FrameAccumulator - dt
	instance.QueuedStepTime = dt
	instance.QueuedEndTime = instance.Time + dt
end

-- runs the steps the accumulated time owes one by one, so the PhysicsUpdate listeners of each see where the last one left the bodies
local function run_owed_ticks(instance, game_time)
	local fixed_dt = instance.FixedTimeStep
	local max_steps = math.max(1, instance.MaxStepsPerFrame)
	local steps = 0
	local frame_start = get_time()

	while steps < max_steps and instance.FrameAccumulator >= fixed_dt do
		run_tick(instance, game_time, 1)
		run_job()
		steps = steps + 1

		if
			get_time() - frame_start > instance.MaxFrameStepTime and
			instance.FrameAccumulator >= fixed_dt
		then
			remote.Send("drop", instance.FrameAccumulator)
			instance.FrameAccumulator = 0
		end
	end

	if steps == max_steps then instance.FrameAccumulator = 0 end

	return steps
end

function physics.UpdateFixed(dt)
	if not dt or dt <= 0 then return 0 end

	physics.FinishSteps()
	local instance = physics.instance

	if instance.MaxFrameTime > 0 then dt = math.min(dt, instance.MaxFrameTime) end

	instance.FrameAccumulator = instance.FrameAccumulator + dt
	local steps = run_owed_ticks(instance, system.GetGameTime())
	instance.InterpolationAlpha = instance.FrameAccumulator / instance.FixedTimeStep
	instance.QueuedGameTime = nil
	return steps
end

-- Bodies are drawn at DrawTime, normally a tick behind the time the last frame had reached, between where the last taken step found them and where it left them.
-- Steps that are not done in time move it further behind (DrawDelay), so that it does not stop at the end of a step and jump when the next is taken; the delay shrinks slowly once they are again
local DELAY_SHRINK = 0.02

local function update_alpha(instance)
	local length = instance.TakenTime - instance.DrawStartTime
	instance.InterpolationAlpha = length > 0 and
		(
			instance.DrawTime - instance.DrawStartTime
		) / length or
		1
end

local function advance_draw_time(instance, taken_time)
	instance.DrawTime = math.min(math.max(instance.DrawTime, instance.QueuedGameTime - instance.DrawDelay), taken_time)
end

local function update_draw_delay(instance)
	local fixed_dt = instance.FixedTimeStep
	instance.DrawDelay = math.clamp(
		math.max(
			instance.DrawDelay - instance.FrameTime * DELAY_SHRINK,
			instance.QueuedGameTime - instance.TakenTime
		),
		fixed_dt,
		fixed_dt * (instance.MaxStepTicks + 1)
	)
end

local function take_steps(instance)
	local reply = remote.TakeReply()

	if not reply then return end

	local draw_alpha

	-- the draw time has not got to the end of the last step yet: the next one goes on from where that is, so this frame draws the same before and after taking it
	if instance.DrawTime < instance.TakenTime - 1e-6 then
		update_alpha(instance)
		draw_alpha = math.clamp(instance.InterpolationAlpha, 0, 1)
	end

	physics.ApplyStepReply(reply, draw_alpha)
	update_alpha(instance)
end

-- whether every step has to be one tick long: a networked game runs one user command per tick on both sides
function physics.HasFixedTicks()
	return false
end

-- steps that take too long to wait for
local function has_slow_steps(instance)
	return remote.GetJobTime() > instance.MaxFrameWaitTime and not physics.HasFixedTicks()
end

-- a slow step covers all the time the frame owes: waiting for one step per tick would stall the frame, and running only one of them would slow the simulation down
local function get_step_ticks(instance)
	if not has_slow_steps(instance) then return 1 end

	local owed = math.floor(instance.FrameAccumulator / instance.FixedTimeStep + 1e-6)
	return math.clamp(owed, 1, instance.MaxStepTicks)
end

-- the steps the last frame owes beyond the one it queued, one by one like run_owed_ticks but without waiting for a slow one: it goes on running next to the frame, and QueueSteps or the next frame takes it
local catching_up = false

-- whether the step that is being queued is one the frame waits for
function physics.IsCatchingUp()
	return catching_up
end

local function run_late_ticks(instance)
	-- a slow step that is done within a frame is better off queued at the end of this one, which knows all the time it has to cover
	if has_slow_steps(instance) and remote.GetJobTime() < instance.FrameTime then
		return
	end

	local fixed_dt = instance.FixedTimeStep
	local start = get_time()
	local waited = 0

	while instance.FrameAccumulator >= fixed_dt do
		catching_up = true
		run_tick(instance, instance.QueuedGameTime, get_step_ticks(instance))
		catching_up = false
		submit_job()

		if physics.HasFixedTicks() then
			remote.Sync()
		else
			local wait_start = get_time()

			if not remote.WaitFor(instance.MaxFrameWaitTime - waited) then return end

			waited = waited + get_time() - wait_start
		end

		advance_draw_time(instance, instance.QueuedEndTime)
		take_steps(instance)

		if
			get_time() - start > instance.MaxFrameStepTime and
			instance.FrameAccumulator >= fixed_dt
		then
			remote.Send("drop", instance.FrameAccumulator)
			instance.FrameAccumulator = 0
		end
	end
end

function physics.TakeSteps()
	local instance = physics.instance

	if not instance.QueuedGameTime then return end

	if remote.Poll() then
		advance_draw_time(instance, instance.QueuedEndTime or instance.TakenTime)
		take_steps(instance)
		run_late_ticks(instance)
	end

	update_draw_delay(instance)
	advance_draw_time(instance, instance.TakenTime)
	update_alpha(instance)
end

-- queues the first step the frame owes, TakeSteps runs what is left when it is done
function physics.QueueSteps(dt)
	if not dt or dt <= 0 then return 0 end

	local instance = physics.instance

	if instance.MaxFrameTime > 0 then dt = math.min(dt, instance.MaxFrameTime) end

	local fixed_dt = instance.FixedTimeStep
	instance.FrameAccumulator = instance.FrameAccumulator + dt
	instance.FrameTime = dt

	-- the physics thread is behind: the simulation slows down instead of the steps piling up
	if not remote.Poll() then
		local ticks = physics.HasFixedTicks() and 1 or instance.MaxStepTicks
		instance.FrameAccumulator = math.min(instance.FrameAccumulator, fixed_dt * ticks)
		instance.QueuedGameTime = system.GetGameTime()
		return 0
	end

	take_steps(instance)
	instance.QueuedGameTime = system.GetGameTime()

	if instance.FrameAccumulator < fixed_dt then return 0 end

	run_tick(instance, instance.QueuedGameTime, get_step_ticks(instance))
	submit_job()

	if instance.MaxFrameTime > 0 then
		instance.FrameAccumulator = math.min(instance.FrameAccumulator, instance.MaxFrameTime)
	end

	return 1
end

-- a blocking call into the physics state now would not wait for the physics thread
function physics.IsIdle()
	return remote.IsIdle()
end

-- goes on each frame by the time that the bodies have moved on where they are drawn, which is not that of the frame: they are drawn
-- from steps that were queued before it. What follows them and needs their speed goes by this
function physics.GetMovedTime()
	return physics.instance.MovedTime
end

function physics.GetInterpolationAlpha()
	local instance = physics.instance
	return instance and math.clamp(instance.InterpolationAlpha, 0, 1) or 0
end

local pack_options, pack_sent_options

do
	local function pack_value(key, value)
		if key == "Candidates" then
			local handles = {}

			for i = 1, #value do
				handles[i] = value[i].Handle
			end

			return handles
		end

		return wire.Pack(value)
	end

	function pack_options(options)
		if not options then return nil end

		local out = {}

		for key, value in pairs(options) do
			out[key] = pack_value(key, value)
		end

		return out
	end

	local sent = {}
	local sent_rotation = {_w = "quat", 0, 0, 0, 1}

	-- for a query that is sent before anything else is packed: the table is the same one every time
	function pack_sent_options(options)
		if not options then return nil end

		table.clear(sent)

		for key, value in pairs(options) do
			if key == "Rotation" then
				sent_rotation[1], sent_rotation[2], sent_rotation[3], sent_rotation[4] = value.x, value.y, value.z, value.w
				sent[key] = sent_rotation
			else
				sent[key] = pack_value(key, value)
			end
		end

		return sent
	end
end

-- the queries share one argument layout so a blocking call and a deferred async one send the same op
local function send_raycast(transport, ignored, origin, direction, max_distance, ignore_id, options)
	return transport(
		"raycast",
		origin.x,
		origin.y,
		origin.z,
		direction.x,
		direction.y,
		direction.z,
		max_distance,
		ignore_id,
		ignored,
		options
	)
end

local function send_sweep(transport, ignored, origin, movement, radius, ignore_id, options)
	return transport(
		"sweep",
		origin.x,
		origin.y,
		origin.z,
		movement.x,
		movement.y,
		movement.z,
		radius,
		ignore_id,
		ignored,
		options
	)
end

local function send_sweep_collider(transport, ignored, start, movement, collider, ignore_id, options)
	return transport(
		"sweep_collider",
		collider:GetBody().Handle,
		collider.ColliderIndex,
		start.x,
		start.y,
		start.z,
		movement.x,
		movement.y,
		movement.z,
		ignore_id,
		ignored,
		options
	)
end

local function filtered_query(send, filter_fn, a, b, c, ignore_entity, options)
	local ignore_id = remote.FindOwnerId(ignore_entity)
	local ignored

	while true do
		local hit = read_hit(send(remote.Request, ignored, a, b, c, ignore_id, pack_sent_options(options)))

		if not hit then return nil end

		if not filter_fn or filter_fn(hit.entity, hit.rigid_body) then return hit end

		ignored = ignored or {}
		ignored[#ignored + 1] = assert(hit.entity_id, "a filtered query hit a body without an owner")
	end
end

function physics.RayCast(origin, direction, max_distance, ignore_entity, filter_fn, options)
	return filtered_query(send_raycast, filter_fn, origin, direction, max_distance, ignore_entity, options)
end

function physics.Sweep(origin, movement, radius, ignore_entity, filter_fn, options)
	return filtered_query(send_sweep, filter_fn, origin, movement, radius, ignore_entity, options)
end

function physics.SweepCollider(collider, start, movement, ignore_entity, filter_fn, options)
	return filtered_query(send_sweep_collider, filter_fn, start, movement, collider, ignore_entity, options)
end

-- never wait for the physics thread: answered now when it is idle, otherwise with the last answer for the same key while the query rides the next job
do
	local records = {
		[send_raycast] = setmetatable({}, {__mode = "k"}),
		[send_sweep] = setmetatable({}, {__mode = "k"}),
		[send_sweep_collider] = setmetatable({}, {__mode = "k"}),
	}

	local function query_async(send, key, a, b, c, ignore_entity, filter_fn, options)
		local by_key = records[send]
		local record = by_key[key]

		if not record then
			record = {send = send, a = Vec3(), b = Vec3()}
			by_key[key] = record
		end

		if remote.IsIdle() then
			record.ignored = nil
			record.result = filtered_query(send, filter_fn, a, b, c, ignore_entity, options)
			return record.result
		end

		record.a:CopyFrom(a)
		record.b:CopyFrom(b)
		record.c = c
		record.collider = send == send_sweep_collider and c or nil
		record.ignore_id = remote.FindOwnerId(ignore_entity)
		record.options = pack_options(options)
		record.filter_fn = filter_fn
		queue_async(record)
		local hit = record.result

		-- an answer from an earlier frame can name a body removed since
		if
			hit and
			(
				hit.entity and
				not hit.entity:IsValid()
				or
				hit.rigid_body and
				not hit.rigid_body:IsValid()
			)
		then
			return nil
		end

		return hit
	end

	function physics.RayCastAsync(key, origin, direction, max_distance, ignore_entity, filter_fn, options)
		return query_async(
			send_raycast,
			key,
			origin,
			direction,
			max_distance,
			ignore_entity,
			filter_fn,
			options
		)
	end

	function physics.SweepAsync(key, origin, movement, radius, ignore_entity, filter_fn, options)
		return query_async(send_sweep, key, origin, movement, radius, ignore_entity, filter_fn, options)
	end

	function physics.SweepColliderAsync(key, collider, start, movement, ignore_entity, filter_fn, options)
		return query_async(
			send_sweep_collider,
			key,
			start,
			movement,
			collider,
			ignore_entity,
			filter_fn,
			options
		)
	end
end

-- a ray traced with the next job instead of now, for a caller that can act on an answer a frame or so old and must
-- never wait: query is the caller's own table, kept from call to call. query.result is the hit of the last ray answered
-- (nil for none) and query.done whether the ray queued last has been answered. The first ray of a query is answered
-- at once when the physics thread is idle, so a caller starts from a real answer. The filter runs when the answer comes,
-- so it must not depend on anything set around the call; options are packed once per table, so keep them unchanged
do
	local packed_options = setmetatable({}, {__mode = "k"})

	function physics.QueueRayCast(query, origin, direction, max_distance, ignore_entity, filter_fn, options)
		if not query.asked and remote.IsIdle() then
			query.result = filtered_query(send_raycast, filter_fn, origin, direction, max_distance, ignore_entity, options)
			query.asked, query.done = true, true
			return
		end

		if not query.a then
			query.send, query.a, query.b = send_raycast, Vec3(), Vec3()
		end

		local packed = nil

		if options then
			packed = packed_options[options]

			if not packed then
				packed = pack_options(options)
				packed_options[options] = packed
			end
		end

		query.a:CopyFrom(origin)
		query.b:CopyFrom(direction)
		query.c = max_distance
		query.ignore_id = remote.FindOwnerId(ignore_entity)
		query.options = packed
		query.filter_fn = filter_fn
		query.ignored = nil
		query.done = false
		query.asked = true
		queue_async(query)
	end
end

-- a ray for something that happens once and can happen a frame or two late (the sound of a landing): callback(hit) runs at once when the physics thread is idle, otherwise when the next job has been taken
function physics.RayCastThen(callback, origin, direction, max_distance, ignore_entity, filter_fn, options)
	if remote.IsIdle() then
		callback(
			filtered_query(send_raycast, filter_fn, origin, direction, max_distance, ignore_entity, options)
		)
		return
	end

	queue_async{
		send = send_raycast,
		callback = callback,
		a = origin:Copy(),
		b = direction:Copy(),
		c = max_distance,
		ignore_id = remote.FindOwnerId(ignore_entity),
		options = pack_options(options),
		filter_fn = filter_fn,
	}
end

local function fill_bodies(handles, out)
	list.clear(out)

	for i = 1, #handles do
		out[i] = remote.bodies[handles[i]]
	end

	return out
end

function physics.CollectRayCandidates(aabb, ignore_entity, filter_fn, options, out)
	out = out or {}
	local handles = remote.Query(
		"collect_ray_candidates",
		aabb.min_x,
		aabb.min_y,
		aabb.min_z,
		aabb.max_x,
		aabb.max_y,
		aabb.max_z,
		remote.FindOwnerId(ignore_entity),
		nil,
		pack_options(options)
	)
	fill_bodies(handles, out)

	if filter_fn then
		for i = #out, 1, -1 do
			if not filter_fn(out[i].Owner, out[i]) then table.remove(out, i) end
		end
	end

	return out
end

function physics.QueryBodies(aabb, out)
	return fill_bodies(
		remote.Query(
			"query_bodies",
			aabb.min_x,
			aabb.min_y,
			aabb.min_z,
			aabb.max_x,
			aabb.max_y,
			aabb.max_z
		),
		out or {}
	)
end

function physics.QueryBodiesInRadius(center, radius, out)
	return fill_bodies(
		remote.Query(
			"query_bodies",
			center.x - radius,
			center.y - radius,
			center.z - radius,
			center.x + radius,
			center.y + radius,
			center.z + radius
		),
		out or {}
	)
end

function physics.GetHitSurfaceContact(hit, reference_point)
	return mesh_surface_contact.GetHitSurfaceContact(hit, reference_point)
end

function physics.GetHitNormal(hit, reference_point)
	local contact = physics.GetHitSurfaceContact(hit, reference_point)
	local normal = contact and contact.normal or nil

	if not normal then return nil end

	if hit and hit.normal then
		if normal:Dot(hit.normal) < 0 then normal = normal * -1 end
	elseif reference_point and hit and hit.position then
		if (reference_point - hit.position):Dot(normal) < 0 then normal = normal * -1 end
	end

	return normal
end

function physics.GetUp()
	return physics.instance.Up
end

function physics.GetHitMaterial(hit)
	local primitive = hit.primitive

	if primitive then
		if primitive.material then return primitive.material end

		local materials = primitive.brush_materials

		if materials then
			local planes = primitive.brush_planes
			local normal = hit.front_face == false and hit.normal * -1 or hit.normal
			local best, best_dot = 1, -math.huge

			for i = 1, #planes do
				local dot = planes[i].normal:Dot(normal)

				if dot > best_dot then best, best_dot = i, dot end
			end

			return materials[best]
		end
	end

	local entity = hit.entity

	if not entity or entity.rigid_body and entity.rigid_body.WorldGeometry then
		return nil
	end

	if entity.model and entity.model.material then return entity.model.material end

	local visual = entity.visual

	if not visual then
		for _, child in ipairs(entity:GetChildren()) do
			if child.visual then
				visual = child.visual

				break
			end
		end
	end

	local entry = visual and visual:GetRenderEntries()[1]
	return entry and visual:GetResolvedMaterial(entry)
end

function physics.ResetState()
	remote.Request("reset")
end

-- runs source inside the physics state as fn(worker, ...) for tests and debug tools; bodies and vectors in the arguments and the result are translated
function physics.ExecInWorker(source, ...)
	local result = wire.Unpack(remote.Query("exec", source, wire.Pack{n = select("#", ...), ...}))
	return result[1]
end

-- runs source on the physics thread after the steps of the next job, as fn(worker, ...); the returned record gets done and result once that job is taken
function physics.ExecDeferred(source, ...)
	local record = {code = source, args = wire.Pack{n = select("#", ...), ...}, done = false}
	queue_async(record)
	return record
end

-- the step timings and counters are kept in the physics state; this forwards the stats module there
physics.stats = {
	SectionNames = stats.SectionNames,
	SubsectionNames = stats.SubsectionNames,
	QueryNames = stats.QueryNames,
}

for _, method in ipairs{"Enable", "Disable", "IsEnabled", "Reset", "TakeSnapshot", "Summary"} do
	physics.stats[method] = function()
		return remote.Query("stats", method)
	end
end

return physics
