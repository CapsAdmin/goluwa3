local Vec3 = import("goluwa/structs/vec3.lua")
-- the way a projectile takes from the hand to its target: a curve that bows out and always ends on the target, and what
-- the element does along it (Flight in the damage types)
local magic_flight = {}
magic_flight.DEFAULTS = {
	-- metres a second on average. Rush is how much slower than that it leaves the hand and faster it arrives
	Speed = 38,
	Rush = 0.45,
	-- how far it bows out, as a part of the distance, and the most of it in metres
	Bow = 0.3,
	MaxBow = 4,
	-- turned from the way the hand went towards straight up, 1 is up
	Lift = 0.35,
	-- winds around its way: metres, and turns a metre
	Swirl = 0,
	Turns = 0.12,
	-- jumps this far aside every so many metres
	Jump = 0,
	Every = 2,
	-- it stands still while it jumps, along one axis at a time, which leaves right angles
	Square = false,
}
local UP = Vec3(0, 1, 0)
local MIN_TIME = 0.14
local SELF_REACH = 3
local META = {}
META.__index = META

local function get_side(forward)
	if math.abs(forward.y) > 0.98 then return Vec3(1, 0, 0) end

	return forward:GetCross(UP):GetNormalized()
end

-- hand is the way the hand went, x to the right and y up. is_clear(from, to) tells if nothing is in the way
function magic_flight.New(flight, origin, target, hand, is_clear)
	local gap = target - origin
	local distance = math.max(gap:GetLength(), 0.1)
	local forward = gap / distance
	local side = get_side(forward)
	local up = side:GetCross(forward)
	local x, y = hand.x * (1 - flight.Lift), hand.y * (1 - flight.Lift) + flight.Lift
	local length = math.max(math.sqrt(x * x + y * y), 1e-3)
	local reach = math.min(flight.Bow * distance, flight.MaxBow) / length
	local self = setmetatable(
		{
			flight = flight,
			origin = origin,
			side = side,
			up = up,
			forward = forward,
			distance = distance,
			bow = (side * x + up * y) * reach,
			lead = distance * 0.25,
			u = 0,
			phase = math.random() * math.pi * 2,
			jump = 0,
			jump_x = 0,
			jump_y = 0,
		},
		META
	)

	if is_clear then
		local bow = self.bow
		-- when there is a wall: to the other side, straight up, nearly no bow
		local tries = {bow, side * -x * reach + up * y * reach, up * (reach * length), bow * 0.15}

		for i, try in ipairs(tries) do
			self.bow = try

			if i == #tries then break end

			local middle = self:GetCurve(0.45, target)

			if is_clear(origin, middle) and is_clear(middle, self:GetCurve(0.9, target)) then
				break
			end
		end
	end

	return self
end

-- out of the hand, around and back to who cast it
function magic_flight.NewLoop(flight, origin, target, forward)
	local self = magic_flight.New(flight, origin, target, UP)
	self.distance = SELF_REACH * 2.5
	self.forward = forward
	self.side = get_side(forward)
	self.up = UP
	self.lead = SELF_REACH
	self.loop = true
	self.bow = self.side * SELF_REACH * 0.7 + UP * SELF_REACH * 0.5
	return self
end

function META:GetCurve(u, target)
	local origin, bow, forward = self.origin, self.bow, self.forward
	local lead = self.lead
	local back = self.loop and -lead or lead
	local v = 1 - u
	local a, b, c, d = v * v * v, 3 * v * v * u, 3 * v * u * u, u * u * u
	local bend = self.loop and -0.6 or 0.5
	return Vec3(
		origin.x * (a + b) + target.x * (c + d) + forward.x * (lead * b - back * c) + bow.x * (b + c * bend),
		origin.y * (a + b) + target.y * (c + d) + forward.y * (lead * b - back * c) + bow.y * (b + c * bend),
		origin.z * (a + b) + target.z * (c + d) + forward.z * (lead * b - back * c) + bow.z * (b + c * bend)
	)
end

-- moves on by dt towards where the target is now: where it is then, nil once it is past its end
function META:Step(dt, target)
	if self.u >= 1 then return end

	local flight = self.flight
	local standing = false

	if flight.Jump > 0 then
		local index = math.floor(self.u * self.distance / flight.Every)

		if index ~= self.jump then
			self.jump = index
			standing = flight.Square

			if flight.Square and index % 2 == 0 then
				self.jump_y = math.randomf(-1, 1) * flight.Jump
			elseif flight.Square then
				self.jump_x = math.randomf(-1, 1) * flight.Jump
			else
				self.jump_x = math.randomf(-1, 1) * flight.Jump
				self.jump_y = math.randomf(-1, 1) * flight.Jump
			end
		end
	end

	if not standing then
		local speed = flight.Speed * (1 - flight.Rush + 2 * flight.Rush * self.u)
		self.u = math.min(self.u + dt * math.min(speed / self.distance, 1 / MIN_TIME), 1)
	end

	local u = self.u
	local position = self:GetCurve(u, target)
	local wide = math.min(math.min(u, 1 - u) * 5, 1)
	local x, y = self.jump_x * wide, self.jump_y * wide

	if flight.Swirl > 0 then
		local angle = self.phase + u * self.distance * flight.Turns * math.pi * 2
		x = x + math.cos(angle) * flight.Swirl * wide
		y = y + math.sin(angle) * flight.Swirl * wide
	end

	return position + self.side * x + self.up * y
end

return magic_flight
