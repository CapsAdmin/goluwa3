local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local WALL_NORMAL_MAX_Y = 0.7
local WALL_BOUNCE_SPEED = 1.1
-- how fast a character has to go into a wall to bounce off it, slower it slides along
local WALL_MIN_SPEED = 1.5
-- how close to the wall the hull is when it turns around
local WALL_CONTACT = 0.02
-- a jump pressed this long before the wall still counts
local WALL_JUMP_MEMORY = 0.15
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

local function is_bounce(movement, hit, velocity)
	return math.abs(hit.normal.y) < WALL_NORMAL_MAX_Y and
		-hit.normal:Dot(velocity) >= WALL_MIN_SPEED * movement.Scale
end

local function get_gravity(movement, vertical_speed)
	return movement.Gravity * (
			vertical_speed > 0 and
			movement.RiseGravity or
			movement.FallGravity
		)
end

local function bounce(move, velocity, hit)
	local normal = hit.normal
	local into_wall = normal:Dot(velocity)
	move.velocity:CopyFrom((velocity - normal * (2 * into_wall)) * WALL_BOUNCE_SPEED)
end

-- a wall that is reached within the tick is first moved up to and left in the next one, so where the character turns
-- around depends neither on its speed nor on the tick rate
local function update_wall(entity, player, move)
	local velocity = move.velocity
	local movement = entity.character_movement
	local arrival = player.arrival

	if arrival then
		player.arrival = nil
		bounce(move, arrival.velocity, arrival.hit)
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
		bounce(move, velocity:Copy(), hit)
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

	if move.grounded then
		player.arrival = nil
		player.jump_time = 0
		return
	end

	update_wall(entity, player, move)
	player.jump_time = math.max(player.jump_time - move.dt, 0)
end)
