local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local network = import("goluwa/network/network.lua")
local motion = import("goluwa/physics/motion.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local UP = Vec3(0, 1, 0)
local WALL_NORMAL_MAX_Y = 0.7
local WALL_BOUNCE_SPEED = 1.1
-- how fast a character has to go into a wall to bounce off it, slower it slides along
local WALL_MIN_SPEED = 1.5
-- the part of the momentum that has to come back for it to be a bounce. What is lighter is run into like anything else
local WALL_MIN_SHARE = 0.4
-- how close to the wall the hull is when it turns around
local WALL_CONTACT = 0.02
-- a jump pressed this long before the wall still counts
local WALL_JUMP_MEMORY = 0.15
-- how far ahead the surface that the feet turn to is looked for
local LAND_TIME = 0.3
local LAND_STEPS = 3
local DOWN_LOOK_PITCH = math.rad(89)
local DOWN_LOOK_MIN = 0.3
local DOWN_LOOK_SPEED_GAIN = 0.3
local DOWN_LOOK_HORIZONTAL_KEEP = 0.5
pvars.StartGroup("Game", "Bhop", {store = true, prefix = "bhop_"})
local multiplier = pvars.Setup2{
	key = "bhop_multiplier",
	default = 1.5,
	min = 0,
	friendly = "jump multiplier",
	help = "how much a jump from the ground multiplies the speed, 1 turns the extra movement off",
}
pvars.EndGroup()
local players = table.weak("k")

-- how much of the push between the two the character takes: all of it from what cannot move, half from somebody as heavy
local function get_share(movement, hit)
	local entity = hit.entity
	local other = entity.character_movement
	local body = entity.rigid_body
	local mass

	if other then
		mass = other.BodyMass
	elseif
		body and
		(
			body:IsDynamic() or
			not network.HasAuthority() and
			body:GetServerDynamic()
		)
	then
		mass = body:GetMass()
	else
		return 1
	end

	return mass / (mass + movement.BodyMass)
end

local function get_relative_velocity(hit, velocity)
	local body = hit.entity.rigid_body

	if not body or body:IsStatic() then return velocity:Copy() end

	return velocity - motion.GetPointVelocity(body, body:GetVelocity(), body:GetAngularVelocity(), hit.position)
end

local function is_bounce(movement, hit, velocity)
	return math.abs(hit.normal.y) < WALL_NORMAL_MAX_Y and
		-hit.normal:Dot(get_relative_velocity(hit, velocity)) >= WALL_MIN_SPEED * movement.Scale and
		get_share(movement, hit) >= WALL_MIN_SHARE
end

local function get_gravity(movement, vertical_speed)
	return movement.Gravity * (
			vertical_speed > 0 and
			movement.RiseGravity or
			movement.FallGravity
		)
end

-- the normal of what the character comes down on next, nil when that is too far ahead to tell
local function find_footing(movement, move, bouncing)
	local position = move.position:Copy()
	local velocity = move.velocity:Copy()
	local dt = LAND_TIME / LAND_STEPS

	for _ = 1, LAND_STEPS do
		local gravity = get_gravity(movement, velocity.y)
		local travel = velocity * dt
		travel.y = travel.y - 0.5 * gravity * dt * dt
		local length = travel:GetLength()

		if length < 1e-4 then return end

		local hit = movement:SweepHull(travel / length, length, position)

		if hit then
			return bouncing and is_bounce(movement, hit, velocity) and hit.normal or UP
		end

		position = position + travel
		velocity.y = velocity.y - gravity * dt
	end
end

local function bounce(entity, move, velocity, hit)
	local movement = entity.character_movement
	local normal = hit.normal
	local share = get_share(movement, hit)
	local relative = get_relative_velocity(hit, velocity)
	local closing = -normal:Dot(relative)
	-- the legs push the two apart as in a jump, a wall gives that speed back as WALL_BOUNCE_SPEED instead
	local change = 2 * closing + move.jump_speed * (1 - share)
	local gain = math.lerp(math.max(2 * share - 1, 0), 1, WALL_BOUNCE_SPEED)
	local moving = velocity - relative
	move.velocity:CopyFrom(moving + (relative + normal * (change * share)) * gain)

	if share < 1 and network.HasAuthority() then
		local push = normal * (-change * (1 - share))
		local other = hit.entity.character_movement

		if other then
			other:Shove(push, entity)
		else
			local body = hit.entity.rigid_body
			body:ApplyImpulse(push * body:GetMass(), hit.position)
		end
	end

	local pose = entity.character_pose

	if pose then
		pose:SetFooting(normal:Copy())
		pose:Bounce(normal, hit.position, relative)
	end
end

-- a wall that is reached within the tick is first moved up to and left in the next one, so where the character turns
-- around depends neither on its speed nor on the tick rate
local function update_wall(entity, player, move)
	local velocity = move.velocity
	local movement = entity.character_movement
	local arrival = player.arrival

	if arrival then
		player.arrival = nil

		if arrival.hit.entity:IsValid() then
			bounce(entity, move, arrival.velocity, arrival.hit)
		else
			velocity:CopyFrom(arrival.velocity)
		end

		return true
	end

	if not (move.jump_down or player.jump_time > 0) then return false end

	local speed = velocity:GetLength()

	if speed < WALL_MIN_SPEED * movement.Scale then return false end

	local contact = WALL_CONTACT * movement.Scale
	local direction = velocity / speed
	local reach = speed * move.dt + contact
	local hit = movement:SweepHull(direction, reach)

	if not hit or not is_bounce(movement, hit, velocity) then return false end

	player.jump_time = 0
	-- the gap is measured straight to the wall, a shallow approach goes further along it
	local travel = reach * hit.fraction - contact / math.max(-hit.normal:Dot(direction), 0.1)

	if travel <= contact then
		bounce(entity, move, velocity:Copy(), hit)
		return true
	end

	local arriving = velocity:Copy()
	arriving.y = arriving.y - get_gravity(movement, velocity.y) * move.dt
	player.arrival = {velocity = arriving, hit = hit}
	local slowed = travel / move.dt
	velocity:Set(direction.x * slowed, direction.y * slowed, direction.z * slowed)
	return true
end

event.AddListener("PlayerMove", "bhop", function(entity, move)
	if not entity.player_controller then return end

	local player = players[entity]

	if not player then
		player = {jump_time = 0}
		players[entity] = player
	end

	local velocity = move.velocity
	local jump_multiplier = multiplier:Get()

	if jump_multiplier ~= 1 and move.jump_pressed and move.grounded then
		velocity:Set(
			velocity.x * jump_multiplier,
			velocity.y * jump_multiplier,
			velocity.z * jump_multiplier
		)
		local look_down = math.clamp(-move.pitch / DOWN_LOOK_PITCH, 0, 1) ^ 3

		if look_down > DOWN_LOOK_MIN then
			move.grounded = false
			local speed = velocity:GetLength()
			local keep = DOWN_LOOK_HORIZONTAL_KEEP
			local jump_speed = entity.character_movement.JumpSpeed
			velocity:Set(
				math.lerp(look_down, velocity.x, velocity.x * keep),
				math.lerp(look_down, velocity.y, velocity.y + speed * DOWN_LOOK_SPEED_GAIN) + jump_speed,
				math.lerp(look_down, velocity.z, velocity.z * keep)
			)
		end
	elseif move.jump_pressed and not move.grounded then
		player.jump_time = WALL_JUMP_MEMORY
	end

	local pose = entity.character_pose

	if move.grounded then
		player.arrival = nil
		player.jump_time = 0

		if pose then pose:SetFooting(UP) end

		return
	end

	local turned = update_wall(entity, player, move)
	player.jump_time = math.max(player.jump_time - move.dt, 0)

	if turned or not pose then return end

	local bouncing = move.jump_down or player.jump_time > 0

	if bouncing or pose:GetFooting().y < 1 then
		local footing = find_footing(entity.character_movement, move, bouncing)

		if footing then pose:SetFooting(footing:Copy()) end
	end
end)
