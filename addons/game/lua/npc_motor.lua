local physics = import("goluwa/physics.lua")
local fluid = import("goluwa/physics/fluid.lua")
local GridNav = import("goluwa/navigation/grid_nav.lua")
local VolumeNav = import("goluwa/navigation/volume_nav.lua")
local perception = import("lua/npc_perception.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local npc_motor = {}
local DOWN = Vec3(0, -1, 0)
local GROUND_OPTIONS = {IgnoreRigidBodies = false}
local WATER_INTERVAL = 1
local SEEK_FORCE = 4
local SEEK_REACH = 1
local PROGRESS_TIME = 2
local PROGRESS_DISTANCE = 0.4
local ESCAPE_TIME = 1.2
local STUCK_LIMIT = 3
local MAX_GIVEN_UP = 8
-- nearer than this it goes straight without looking
local DIRECT_DISTANCE = 4
local WAYPOINT_REACH = 0.6
-- how far the spot it makes for may move before it finds a new route
local REROUTE_DISTANCE = 1
local ROUTE_PARTIALS = 3
local COARSE_CELL = 4
npc_motor.MinGroundNormalY = 0.6
npc_motor.Motors = {}

-- getting somewhere, for every kinematic motor (wings has its own Seek, which flies and lands, and shares the rest):
-- it watches that the npc gets nearer what it makes for, backs off for a moment when it does not, and after
-- STUCK_LIMIT tries gives the spot up. A motor that Paths walks round what is in the way on a GridNav route when the
-- straight line is blocked or it got stuck, the grid made for its size and its motor's StepHeight and DropHeight; one
-- with a Medium ("air" or "water") goes round or over it on a VolumeNav route through that medium
function npc_motor.InitSteering(agent)
	agent.goal_x = nil
	agent.stuck, agent.progress_time, agent.escape_until, agent.escape_heading = 0, 0, 0, 0
	agent.given_up = {}
	agent.route, agent.route_search, agent.route_x = nil, nil, nil
	agent.route_partials = 0
end

function npc_motor.GiveUp(agent, x, y, z)
	local given_up = agent.given_up
	table.insert(given_up, 1, {x = x, y = y, z = z})
	given_up[MAX_GIVEN_UP + 1] = nil
	agent.give_up = true
end

function npc_motor.IsGivenUp(agent, x, y, z)
	for _, spot in ipairs(agent.given_up) do
		local dx, dz = spot.x - x, spot.z - z

		if dx * dx + dz * dz < 1 and math.abs(spot.y - y) < 1 then return true end
	end

	return false
end

-- distance is how far it still has to go. excused: slow progress is no sign of being stuck now (resting, pausing
-- between hops, circling in). Returns "stuck" when it just got stuck
function npc_motor.WatchProgress(agent, tx, ty, tz, distance, excused)
	local now = perception.Time
	local gx, gz = agent.goal_x, agent.goal_z

	if
		gx and
		(
			gx - tx
		) * (
			gx - tx
		) + (
			gz - tz
		) * (
			gz - tz
		) < 0.25 and
		math.abs(agent.goal_y - ty) < 0.5
	then
		if now <= agent.progress_time then return end

		local stuck = agent.goal_distance - distance < PROGRESS_DISTANCE and not excused

		if stuck then
			agent.stuck = agent.stuck + 1
			agent.escape_until = now + ESCAPE_TIME
			agent.escape_heading = math.atan2(agent.x - tx, agent.z - tz) + math.randomf(-0.8, 0.8)

			if agent.stuck >= STUCK_LIMIT then npc_motor.GiveUp(agent, tx, ty, tz) end
		else
			agent.stuck = 0
		end

		agent.goal_distance, agent.progress_time = distance, now + PROGRESS_TIME
		return stuck and "stuck" or nil
	end

	agent.goal_x, agent.goal_y, agent.goal_z = tx, ty, tz
	agent.goal_distance, agent.progress_time = distance, now + PROGRESS_TIME
	agent.stuck = 0
end

-- through a medium the coarse grid is tried first, the fine one when that finds no way
local function get_nav(agent, definition, fine)
	local motor = agent.motor
	local size = definition.Size

	if motor.Medium then
		return VolumeNav.Get(math.max(size.x, size.y) * 0.5, motor.Medium, not fine and COARSE_CELL or nil)
	end

	return GridNav.Get(math.max(size.x, size.z) * 0.5, size.y, motor.StepHeight, motor.DropHeight)
end

local function begin_route(agent, definition, tx, ty, tz, fine)
	agent.route = nil
	agent.route_search = get_nav(agent, definition, fine):QueueSearch(agent, Vec3(agent.x, agent.y, agent.z), Vec3(tx, ty, tz), agent.Owner)
	agent.route_fine = fine
end

-- the point on its route it makes for and how far it is along the route to the end, or nothing to go straight
local function follow_route(agent, definition, tx, ty, tz, distance)
	if
		not agent.route_x or
		(
			agent.route_x - tx
		) ^ 2 + (
			agent.route_z - tz
		) ^ 2 > REROUTE_DISTANCE * REROUTE_DISTANCE
	then
		agent.route_x, agent.route_z = tx, tz
		agent.route, agent.route_search, agent.route_partials = nil, nil, 0
		local nav = get_nav(agent, definition)

		if
			distance > DIRECT_DISTANCE and
			not nav:WorldEdgeClear(agent.x, agent.y, agent.z, tx, ty, tz)
		then
			begin_route(agent, definition, tx, ty, tz)
		end
	end

	local search = agent.route_search

	if search then
		local path = search.path

		if not path then return end

		agent.route_search = nil

		if not path.complete and agent.motor.Medium and not agent.route_fine then
			begin_route(agent, definition, tx, ty, tz, true)
			return
		end

		if not path.complete and (#path.points < 2 or path.exhausted) then
			npc_motor.GiveUp(agent, tx, ty, tz)
			return
		end

		agent.route, agent.route_index = path, 2
		-- the way round is longer than the straight line it was measured against
		agent.goal_distance = math.huge
	end

	local route = agent.route

	if not route then return end

	local points = route.points
	local count = #points
	local up = agent.motor.Flat and 0 or 1

	while agent.route_index <= count do
		local index = agent.route_index
		local point = points[index]
		local dx, dy, dz = point.x - agent.x, (point.y - agent.y) * up, point.z - agent.z
		local reach = math.sqrt(dx * dx + dy * dy + dz * dz)
		local before = points[index - 1]
		-- past it, across it from the way it came in: kept off it by what it goes round
		local passed = index < count and
			(
				point.x - before.x
			) * dx + (
				point.y - before.y
			) * dy * up + (
				point.z - before.z
			) * dz < 0

		if reach > WAYPOINT_REACH and not passed then
			for i = agent.route_index + 1, count do
				local from, to = points[i - 1], points[i]
				local sx, sy, sz = to.x - from.x, (to.y - from.y) * up, to.z - from.z
				reach = reach + math.sqrt(sx * sx + sy * sy + sz * sz)
			end

			return point.x, point.y, point.z, reach
		end

		agent.route_index = agent.route_index + 1
	end

	agent.route = nil

	if route.complete then return end

	agent.route_partials = agent.route_partials + 1

	if agent.route_partials > ROUTE_PARTIALS then
		npc_motor.GiveUp(agent, tx, ty, tz)
	else
		begin_route(agent, definition, tx, ty, tz, agent.route_fine)
	end
end

-- makes for a spot, flat when the motor is, and is there within options.radius
function npc_motor.Seek(agent, definition, tx, ty, tz, options)
	local flat = agent.motor.Flat
	local dx, dy, dz = tx - agent.x, flat and 0 or ty - agent.y, tz - agent.z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

	if distance < (options and options.radius or SEEK_REACH) then
		agent.route, agent.route_search, agent.route_x = nil, nil, nil
		return 0, 0, 0, true
	end

	local paths = agent.motor.Paths or agent.motor.Medium ~= nil
	local remaining = distance

	if paths then
		local wx, wy, wz, along = follow_route(agent, definition, tx, ty, tz, distance)

		if wx then
			dx, dy, dz = wx - agent.x, flat and 0 or wy - agent.y, wz - agent.z
			distance, remaining = math.sqrt(dx * dx + dy * dy + dz * dz), along
		end
	end

	agent.feel_reach = remaining

	if
		npc_motor.WatchProgress(agent, tx, ty, tz, remaining, agent.resting or agent.pausing) == "stuck" and
		paths and
		not agent.route and
		not agent.route_search
	then
		-- the straight way is blocked after all: walks round rather than backing off
		agent.escape_until = 0
		begin_route(agent, definition, tx, ty, tz)
	end

	if perception.Time < agent.escape_until then
		local heading = agent.escape_heading
		return math.sin(heading) * SEEK_FORCE,
		flat and 0 or SEEK_FORCE * 0.5,
		math.cos(heading) * SEEK_FORCE,
		false
	end

	if distance < 0.0001 then return 0, 0, 0, false end

	return dx / distance * SEEK_FORCE,
	dy / distance * SEEK_FORCE,
	dz / distance * SEEK_FORCE,
	false
end

-- a motor that Holds stands still while resting; the others keep moving
function npc_motor.Hold(agent, definition)
	agent.held = true
	agent.resting = true
	return 0, 0, 0
end

-- what a motor can do: Flat (moves on the ground plane), Holds (can stand still), Aquatic (lives in water, never
-- thirsty), Rests (pauses between walks), Physical (moves a dynamic body made by something else), Paths (walks
-- routes, up StepHeight and down DropHeight), Medium (finds routes through "air" or "water")
function npc_motor.Register(name, motor)
	motor.Seek = motor.Seek or npc_motor.Seek
	motor.Hold = motor.Hold or npc_motor.Hold
	npc_motor.Motors[name] = motor
	return motor
end

function npc_motor.Get(name)
	return assert(npc_motor.Motors[name], "unknown npc motor " .. name)
end

local function is_ground(entity)
	local body = entity.rigid_body
	return body ~= nil and (body.WorldGeometry or body:IsStatic())
end

-- world only traces skip props and are much cheaper on levels with many rigid bodies
function npc_motor.TraceDown(x, y, z, drop, world_only)
	if world_only then return physics.RayCast(Vec3(x, y, z), DOWN, drop) end

	return physics.RayCast(Vec3(x, y, z), DOWN, drop, nil, is_ground, GROUND_OPTIONS)
end

function npc_motor.FindGround(x, y, z, drop)
	local hit = npc_motor.TraceDown(x, y, z, drop)

	if not hit or hit.normal.y < npc_motor.MinGroundNormalY then return end

	return hit.position.y
end

do
	local origin, direction = Vec3(), Vec3()

	-- traced by the physics thread next to its steps, so no frame waits for it: query.done is true once query.result is there, a frame or so later.
	-- Who takes it sets done to false
	function npc_motor.AskAhead(query, x, y, z, dx, dy, dz, length, world_only)
		origin:Set(x, y, z)
		direction:Set(dx, dy, dz)

		if world_only then
			physics.QueueRayCast(query, origin, direction, length)
		else
			physics.QueueRayCast(query, origin, direction, length, nil, is_ground, GROUND_OPTIONS)
		end
	end

	function npc_motor.AskDown(query, x, y, z, drop, world_only)
		npc_motor.AskAhead(query, x, y, z, 0, -1, 0, drop, world_only)
	end

	-- for one that asks every frame: what is there now, or what was there the frame before while the physics thread is busy
	function npc_motor.FollowAhead(key, x, y, z, dx, dy, dz, length)
		origin:Set(x, y, z)
		direction:Set(dx, dy, dz)
		return physics.RayCastAsync(key, origin, direction, length, nil, is_ground, GROUND_OPTIONS)
	end
end

function npc_motor.GetWaterLevelAt(x, y, z)
	local depth = fluid.HasRegions() and fluid.GetDepth(x, y, z)
	return depth and y + depth or nil
end

function npc_motor.GetWaterLevel(agent)
	local now = perception.Time

	if now >= agent.next_water then
		agent.next_water = now + WATER_INTERVAL * math.randomf(0.8, 1.2)
		agent.water_level = npc_motor.GetWaterLevelAt(agent.x, agent.y, agent.z)
	end

	return agent.water_level
end

function npc_motor.Play(agent, clip, rate, loop)
	local animator = agent.Owner.animator

	if not animator then return end

	if agent.clip ~= clip then
		agent.clip = clip
		animator:SetLoop(loop ~= false)
		animator:SetSequence(clip)
	end

	animator:SetSpeed(rate)
end

function npc_motor.PlayIdle(agent, definition)
	npc_motor.Play(agent, definition.IdleClips[math.random(#definition.IdleClips)], 1)
end

function npc_motor.GetClipRate(agent, definition)
	if definition.ClipSpeed then
		return math.min(agent.speed / definition.ClipSpeed, definition.MaxClipRate)
	end

	local range = math.max(definition.MaxSpeed - definition.MinSpeed, 0.0001)
	return math.min(
		((agent.speed - definition.MinSpeed) / range * 0.6 + 0.4) * definition.AnimSpeed,
		definition.MaxClipRate
	)
end

function npc_motor.SetPose(agent, roll)
	local transform = agent.Owner.transform
	transform:SetPosition(Vec3(agent.x, agent.y, agent.z))
	local direction = Vec3(agent.hx, agent.hy, agent.hz)
	local rotation = Quat():SetLookDirection(direction)

	if roll ~= 0 then rotation = QuatFromAxis(roll, direction) * rotation end

	transform:SetRotation(rotation)
end

-- for motors that move a dynamic body: the agent's position, velocity, speed and heading from its body
function npc_motor.SyncBody(agent)
	local body = agent.Owner.rigid_body

	if not body or not body:IsValid() then return false end

	local position = agent.Owner.transform:GetPosition()
	local velocity = body:GetVelocity()
	local speed = velocity:GetLength()
	agent.body = body
	agent.x, agent.y, agent.z = position.x, position.y, position.z
	agent.vx, agent.vy, agent.vz = velocity.x, velocity.y, velocity.z
	agent.speed = speed

	if speed > 0.05 then
		agent.hx, agent.hy, agent.hz = velocity.x / speed, velocity.y / speed, velocity.z / speed
	end

	return true
end

function npc_motor.Integrate(agent, definition, ax, ay, az, dt, max_turn)
	agent.x = agent.x + agent.hx * agent.speed * dt
	agent.y = agent.y + agent.hy * agent.speed * dt
	agent.z = agent.z + agent.hz * agent.speed * dt
	local vx = agent.hx * agent.speed + ax * dt
	local vy = agent.hy * agent.speed + ay * dt
	local vz = agent.hz * agent.speed + az * dt
	local speed = math.sqrt(vx * vx + vy * vy + vz * vz)

	if speed > 0.0001 then
		local nx, ny, nz = vx / speed, vy / speed, vz / speed

		if max_turn then
			local angle = math.acos(math.clamp(agent.hx * nx + agent.hy * ny + agent.hz * nz, -1, 1))
			local step = max_turn * dt

			if angle > step then
				local t = step / angle
				nx, ny, nz = agent.hx + (nx - agent.hx) * t,
				agent.hy + (ny - agent.hy) * t,
				agent.hz + (nz - agent.hz) * t
				local length = math.sqrt(nx * nx + ny * ny + nz * nz)

				if length > 0.0001 then
					nx, ny, nz = nx / length, ny / length, nz / length
				else
					nx, ny, nz = -agent.hz, agent.hy, agent.hx
				end
			end
		end

		agent.hx, agent.hy, agent.hz = nx, ny, nz
	end

	agent.speed = math.clamp(speed, definition.MinSpeed, definition.MaxSpeed)
end

return npc_motor
