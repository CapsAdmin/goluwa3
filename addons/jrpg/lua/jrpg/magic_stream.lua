local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
-- the curve of a beam: it leaves its staff the way the staff points, bows over and comes down on where it ends. Every place
-- on it hangs on a spring, loose in the middle, so it trails behind, bends and swings back when an end moves. On top of that
-- comes what the orb of the element does on its way (Flight in the damage types), which travels out along it
local magic_stream = {}
magic_stream.COUNT = 48
magic_stream.DEFAULTS = {
	-- how fast its middle comes after its ends (radians a second), and how little it swings past (1 is not at all)
	Stiff = 5,
	Damping = 0.42,
	-- the least it bows out, as a part of its length, and the most of it in metres
	Bow = 0.16,
	MaxBow = 1.5,
	-- how fast its swirls and kinks go out along it, as a part of the speed of the orb
	Drift = 0.3,
	-- how large they are, compared to those of the orb
	Wild = 1,
	-- seconds between two shapes of its kinks, 0 keeps them
	Restless = 0,
}
local COUNT = magic_stream.COUNT
local UP = Vec3(0, 1, 0)
local MAX_STEP = 1 / 60
-- its ends hold on this much tighter than its middle
local END_STIFF = 26
-- how far away from a thing in its way it stays, as a part of the room there is, and how fast it finds that
local ROOM = 0.8
local ROOM_RATE = 6
local float_array = ffi.typeof("float[?]")
local META = {}
META.__index = META

local function get_noise(index, seed)
	local value = math.sin(index * 127.1 + seed * 311.7) * 43758.5453
	return (value - math.floor(value)) * 2 - 1
end

-- flight is that of the damage type, settings what is in DEFAULTS. get_room(from, to) tells how much of that way is free, 0 to 1
function magic_stream.New(flight, settings, get_room)
	local self = setmetatable(table.merge(table.shallow_copy(magic_stream.DEFAULTS), settings or {}), META)
	self.flight = flight
	self.get_room = get_room
	self.rest = float_array(COUNT * 3)
	self.points = float_array(COUNT * 3)
	self.velocity = float_array(COUNT * 3)
	self.stiffness = float_array(COUNT)
	self.time = 0
	self.phase = math.random() * math.pi * 2
	self.seed = math.random(1, 1000)
	-- never out to exactly the same side
	self.hand = math.randomf(0.25, 0.7) * (math.random() < 0.5 and -1 or 1)
	self.room = 1
	self.reach = math.max(flight.Bow * 0.7, self.Bow)

	for i = 0, COUNT - 1 do
		local away = math.abs(i / (COUNT - 1) * 2 - 1)
		self.stiffness[i] = self.Stiff + (END_STIFF - self.Stiff) * away ^ 5
	end

	return self
end

function META:UpdateRest(dt, from, out, to)
	local gap = to - from
	local distance = math.max(gap:GetLength(), 0.05)
	local forward = gap / distance
	local side = math.abs(forward.y) > 0.98 and
		Vec3(1, 0, 0) or
		forward:GetCross(UP):GetNormalized()
	local up = side:GetCross(forward)
	self.distance, self.forward, self.side, self.up = distance, forward, side, up
	-- it never hangs quite still
	local lift = self.flight.Lift
	local x = self.hand * (1 - lift) + math.sin(self.time * 1.3 + self.phase) * 0.16
	local y = 1 + math.sin(self.time * 0.9 + self.phase * 2) * 0.14
	local length = math.sqrt(x * x + y * y)
	local reach = math.min(self.reach * distance, self.MaxBow) / length
	local bow = side * (x * reach) + up * (y * reach)
	local lead = distance * 0.3
	local start = out * math.min(distance * 0.32, 2) + bow * 0.4
	local finish = bow - forward * lead
	local rest = self.rest

	if self.get_room then
		local middle = (from + to) * 0.5
		local free = self.get_room(middle, middle + (start + finish) * 0.4)
		self.room = self.room + (
				free * (
					free < 1 and
					ROOM or
					1
				) - self.room
			) * (
				1 - math.exp(-ROOM_RATE * dt)
			)
	end

	local room = self.room

	for i = 0, COUNT - 1 do
		local u = i / (COUNT - 1)
		local v = 1 - u
		local b, c = 3 * v * v * u, 3 * v * u * u
		-- of the straight way
		local s = b + c + u * u * u - b
		rest[i * 3] = from.x + gap.x * s + (start.x * b + finish.x * c) * room
		rest[i * 3 + 1] = from.y + gap.y * s + (start.y * b + finish.y * c) * room
		rest[i * 3 + 2] = from.z + gap.z * s + (start.z * b + finish.z * c) * room
	end
end

-- out is the way it leaves from by
function META:Update(dt, from, out, to)
	self.time = self.time + dt
	self:UpdateRest(dt, from, out, to)
	local rest, points, velocity = self.rest, self.points, self.velocity

	if not self.started then
		self.started = true
		ffi.copy(points, rest, ffi.sizeof(rest))
		return
	end

	local steps = math.clamp(math.ceil(dt / MAX_STEP), 1, 6)
	local step = math.min(dt / steps, MAX_STEP)

	for _ = 1, steps do
		for i = 0, COUNT - 1 do
			local stiff = self.stiffness[i]
			local pull = stiff * stiff
			-- the ends do not swing
			local damping = 2 * stiff * math.min(self.Damping + (stiff - self.Stiff) * 0.05, 1)

			for k = i * 3, i * 3 + 2 do
				velocity[k] = velocity[k] + ((rest[k] - points[k]) * pull - velocity[k] * damping) * step
				points[k] = points[k] + velocity[k] * step
			end
		end
	end

	-- it does not leave the staff
	for k = 0, 2 do
		local off = rest[k] - points[k]

		for i = 0, 7 do
			points[i * 3 + k] = points[i * 3 + k] + off * (1 - i / 8) ^ 2
		end
	end
end

-- where it is at u (0 to 1). wind = {Radius, Turns a metre, phase} goes around that
function META:Get(u, wind)
	local f = math.clamp(u, 0, 1) * (COUNT - 1)
	local i = math.min(math.floor(f), COUNT - 2)
	f = f - i
	local a, p = i * 3, self.points
	local px = p[a] + (p[a + 3] - p[a]) * f
	local py = p[a + 1] + (p[a + 4] - p[a + 1]) * f
	local pz = p[a + 2] + (p[a + 5] - p[a + 2]) * f
	local flight = self.flight
	local s = u * self.distance
	local wide = math.min(math.min(s * 0.8, (1 - u) * self.distance * 1.2), 1)
	local gone = self.time * flight.Speed * self.Drift
	local x, y = 0, 0

	if flight.Swirl > 0 then
		local angle = self.phase + (s - gone) * flight.Turns * math.pi * 2
		x = math.cos(angle) * flight.Swirl * self.Wild
		y = math.sin(angle) * flight.Swirl * self.Wild
	end

	if flight.Jump > 0 then
		local at = (s - gone) / flight.Every
		local cell = math.floor(at)
		local part = at - cell
		local seed = self.seed + (self.Restless > 0 and math.floor(self.time / self.Restless) or 0)
		local size = flight.Jump * self.Wild

		if flight.Square then
			-- along one axis at a time, which leaves right angles
			part = math.clamp((part - 0.5) * 12 + 0.5, 0, 1)
			local even = cell % 2 == 0
			local fixed = get_noise(cell - 1, seed)
			local last, next = get_noise(cell - 2, seed), get_noise(cell, seed)
			local moved = last + (next - last) * part
			x = x + (even and moved or fixed) * size
			y = y + (even and fixed or moved) * size
		else
			x = x + (
					get_noise(cell, seed) * (
						1 - part
					) + get_noise(cell + 1, seed) * part
				) * size
			y = y + (
					get_noise(cell, seed + 50) * (
						1 - part
					) + get_noise(cell + 1, seed + 50) * part
				) * size
		end
	end

	if wind then
		local angle = wind.phase + (s - gone) * wind.Turns * math.pi * 2
		x = x + math.cos(angle) * wind.Radius
		y = y + math.sin(angle) * wind.Radius
	end

	x, y = x * wide, y * wide
	local side, up = self.side, self.up
	return px + side.x * x + up.x * y,
	py + side.y * x + up.y * y,
	pz + side.z * x + up.z * y
end

function META:GetPosition(u, wind)
	return Vec3(self:Get(u, wind))
end

function META:GetDirection(u)
	local a, b = math.max(u - 0.01, 0), math.min(u + 0.01, 1)
	return (self:GetPosition(b) - self:GetPosition(a)):GetNormalized()
end

return magic_stream
