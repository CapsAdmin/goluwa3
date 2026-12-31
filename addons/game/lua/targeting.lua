local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local raycast = RENDER_3D and import("goluwa/render3d/core/raycast.lua")
local U = import("goluwa/static_world/units.lua").meters
local FORWARD = orientation.FORWARD_VECTOR
local RIGHT = orientation.RIGHT_VECTOR
local MAX_DISTANCE = 800 * U
-- a hit throws its victim a lot further than a target is found
local RELEASE_DISTANCE = 2400 * U
local DEAD_HOLD = 2
local targeting = {}
local target
-- picked by the player, who is the only one to let go of it
local manual = false
local dead_time = 0

local function is_not_owner(entity, owner)
	return entity ~= owner and not entity:ContainsParent(owner)
end

local function is_valid_target(body, owner)
	local entity = body.Owner
	return entity ~= owner and
		not body.TraceOwner and
		not body.BoxRagdoll and
		not body.WorldGeometry and
		not body:IsStatic()
		and
		not entity:ContainsParent(owner)
		and
		not (
			entity.health and
			entity.health:IsDead()
		)
end

local function by_angle(a, b)
	return a.angle < b.angle
end

function targeting.GetMaxDistance()
	return MAX_DISTANCE
end

function targeting.Get()
	if target and not target:IsValid() then target = nil end

	return target
end

function targeting.GetPosition()
	local ragdoll = target.Owner.ragdoll
	-- the capsule circles around a body that tumbles, alive or not
	return ragdoll and ragdoll:GetBodyPosition() or target:GetPosition()
end

function targeting.Set(body)
	target = body
	manual = false
	dead_time = 0
end

function targeting.IsManual()
	return manual
end

function targeting.Clear()
	target = nil
end

local nearby_bodies = {}

local function get_visible_offset(body, owner, from)
	if not is_valid_target(body, owner) then return end

	local to_body = body:GetPosition() - from
	local distance = to_body:GetLength()

	if distance >= MAX_DISTANCE or distance <= 1e-4 then return end

	local hit = raycast.CastClosestUnskinned(from, to_body / distance, distance, is_not_owner, owner)

	if not hit or hit.entity == body.Owner then return to_body end
end

function targeting.IsEnemy(body, owner)
	local agent = body.Owner.ai_controller
	return agent ~= nil and agent:IsHostileTo(owner)
end

function targeting.Find(owner, from, camera_rotation, filter)
	local forward = camera_rotation:VecMul(FORWARD)
	local right = camera_rotation:VecMul(RIGHT)
	local found = {}

	for _, body in ipairs(physics.QueryBodiesInRadius(from, MAX_DISTANCE, nearby_bodies)) do
		local to_body = (
				not filter or
				filter(body, owner)
			) and
			get_visible_offset(body, owner, from)

		if to_body then
			found[#found + 1] = {
				body = body,
				angle = math.atan2(to_body:Dot(right), to_body:Dot(forward)),
			}
		end
	end

	table.sort(found, by_angle)
	return found
end

function targeting.Scroll(owner, from, camera_rotation, delta, filter)
	local found = targeting.Find(owner, from, camera_rotation, filter)

	if #found == 0 then return end

	local index

	if target then
		for i, entry in ipairs(found) do
			if entry.body == target then
				index = i

				break
			end
		end
	end

	if index then
		index = (index - 1 + delta) % #found + 1
	else
		local best = math.huge

		for i, entry in ipairs(found) do
			if math.abs(entry.angle) < best then
				best = math.abs(entry.angle)
				index = i
			end
		end
	end

	target = found[index].body
	manual = true
	dead_time = 0
end

function targeting.Toggle(owner, from, camera_rotation, filter)
	if target then
		target = nil
	else
		targeting.Scroll(owner, from, camera_rotation, 0, filter)
	end
end

function targeting.Validate(owner, from, dt)
	if not target then return end

	if not target:IsValid() then
		target = nil
		return
	end

	if manual then return end

	local health = target.Owner.health

	if health and health:IsDead() then
		dead_time = dead_time + dt

		if dead_time > DEAD_HOLD then target = nil end

		return
	end

	dead_time = 0

	if
		not is_valid_target(target, owner) or
		(
			targeting.GetPosition() - from
		):GetLength() > RELEASE_DISTANCE
	then
		target = nil
	end
end

return targeting
