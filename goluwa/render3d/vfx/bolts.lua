local ffi = require("ffi")
local event = import("goluwa/event.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local sprites = import("goluwa/render3d/vfx/sprites.lua")
-- lightning and sparks that jump. A bolt is one crooked channel that is struck a few times within a tenth of a second:
-- its shape stays and only its light comes and goes, and the branches are only lit by the first stroke
local bolts = {}
bolts.DEFAULTS = {
	-- half the width of the core in meters, thinner than a pixel it gets dimmer instead
	Width = 0.0035,
	-- how far off its way it goes at every scale, as a part of the length at that scale
	Rough = 0.17,
	Branches = 4,
	-- the longest a branch gets, as a part of what is left of the bolt where it leaves
	Reach = 0.55,
	Strokes = {1, 3},
	Brightness = 1,
	-- seconds a stroke takes to fade
	Fade = 0.026,
	-- how wide and bright the glow around it is
	Halo = 1,
}
local LIGHT = {ExposureCompensation = 1.1}
-- meters, a stretch is not cut finer than this
local FINEST = 0.016
local MAX_LEVEL = 7
local BRANCH_FINEST = 0.035
local BRANCH_MAX_LEVEL = 5
local HALO_STEP = 8
local MAX_BOLTS = 96
local float_array = ffi.typeof("float[?]")
local active = {}
local random = math.random

local function randomf(from, to)
	return from + (to - from) * random()
end

local function pick(value)
	if type(value) == "table" then return randomf(value[1], value[2]) end

	return value
end

local BOLT = {}
BOLT.__index = BOLT

-- halves every stretch and moves the middle aside, so it is as crooked from close by as from afar
local function build_channel(ax, ay, az, bx, by, bz, rough, finest, max_level, bow)
	local length = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2 + (bz - az) ^ 2)
	local level = math.clamp(math.ceil(math.log(length / finest) / math.log(2)), 2, max_level)
	local count = 2 ^ level
	local points = float_array((count + 1) * 3)
	points[0], points[1], points[2] = ax, ay, az
	points[count * 3], points[count * 3 + 1], points[count * 3 + 2] = bx, by, bz
	local step = count

	while step > 1 do
		local half = step / 2
		local offset = rough * length * step / count

		for i = half, count - half, step do
			local a, b, m = (i - half) * 3, (i + half) * 3, i * 3
			points[m] = (points[a] + points[b]) * 0.5 + randomf(-offset, offset)
			points[m + 1] = (points[a + 1] + points[b + 1]) * 0.5 + randomf(-offset, offset)
			points[m + 2] = (points[a + 2] + points[b + 2]) * 0.5 + randomf(-offset, offset)

			if step == count and bow then
				points[m] = points[m] + bow.x
				points[m + 1] = points[m + 1] + bow.y
				points[m + 2] = points[m + 2] + bow.z
			end
		end

		step = half
	end

	return {points = points, count = count, length = length}
end

local function add_branches(self, parent, count, width, depth)
	local points, segments = parent.points, parent.count

	for _ = 1, count do
		local i = random(1, math.max(math.floor(segments * 0.8), 1))
		local j = math.min(i + math.max(math.floor(segments / 8), 1), segments)
		local x, y, z = points[i * 3], points[i * 3 + 1], points[i * 3 + 2]
		local dx, dy, dz = points[j * 3] - x, points[j * 3 + 1] - y, points[j * 3 + 2] - z
		local length = math.sqrt(dx * dx + dy * dy + dz * dz)
		-- off to a side of where the channel is headed
		dx = dx / length + randomf(-0.75, 0.75)
		dy = dy / length + randomf(-0.75, 0.75)
		dz = dz / length + randomf(-0.75, 0.75)
		local reach = parent.length * (1 - i / segments * 0.7) * self.reach * randomf(0.25, 1)
		local channel = build_channel(
			x,
			y,
			z,
			x + dx * reach,
			y + dy * reach,
			z + dz * reach,
			self.rough,
			BRANCH_FINEST,
			BRANCH_MAX_LEVEL
		)
		channel.width = width * randomf(0.4, 0.75)
		channel.bright = parent.bright * randomf(0.25, 0.6)
		channel.branch = true
		channel.at = parent.at + (parent.along * i / segments)
		channel.along = 0
		self.channels[#self.channels + 1] = channel

		if depth > 1 then
			add_branches(self, channel, random(0, 1), channel.width, depth - 1)
		end
	end
end

-- from and to are copied. In options: what is in DEFAULTS, Color of the glow, Bow (a Vec3 its middle is moved by), Anchor =
-- {base, tip} (Vec3s that move, what it holds on to) with Between = {from, to} (where on that line its ends are, 0 to 1)
function bolts.Strike(from, to, options)
	if #active >= MAX_BOLTS or (from - to):GetLengthSquared() < 1e-6 then return end

	local defaults = bolts.DEFAULTS
	options = options or defaults
	local width = pick(options.Width or defaults.Width)
	local self = setmetatable(
		{
			channels = {},
			strokes = {},
			rough = options.Rough or defaults.Rough,
			reach = options.Reach or defaults.Reach,
			fade = options.Fade or defaults.Fade,
			halo = options.Halo or defaults.Halo,
			color = options.Color,
			time = 0,
		},
		BOLT
	)
	local main = build_channel(
		from.x,
		from.y,
		from.z,
		to.x,
		to.y,
		to.z,
		self.rough,
		FINEST,
		MAX_LEVEL,
		options.Bow
	)
	main.width = width
	main.bright = pick(options.Brightness or defaults.Brightness)
	main.at, main.along = 0, 1
	self.channels[1] = main
	add_branches(
		self,
		main,
		math.floor(pick(options.Branches or defaults.Branches) + 0.5),
		width,
		2
	)

	if options.Anchor then
		local anchor = options.Anchor
		self.base, self.tip = anchor[1], anchor[2]
		self.base_start, self.tip_start = anchor[1]:Copy(), anchor[2]:Copy()
		self.between = options.Between
	end

	local at = 0

	for i = 1, math.floor(pick(options.Strokes or defaults.Strokes) + 0.5) do
		self.strokes[i] = {at = at, level = i == 1 and 1 or randomf(0.35, 0.95)}
		at = at + randomf(0.03, 0.085)
	end

	self.life = self.strokes[#self.strokes].at + self.fade * 5
	active[#active + 1] = self
	return self
end

function BOLT:GetLight()
	local level, first = 0, 0

	for i, stroke in ipairs(self.strokes) do
		local age = self.time - stroke.at

		if age >= 0 then
			level = level + stroke.level * math.exp(-age / self.fade)

			if i == 1 then first = level end
		end
	end

	-- between strokes the channel keeps glowing
	if self.time < self.strokes[#self.strokes].at then
		level = math.max(level, 0.09)
	end

	return level, first
end

function BOLT:Draw(core, glow)
	local level, first = self:GetLight()
	local color = self.color
	local hr, hg, hb = 0.36, 0.42, 1

	if color then hr, hg, hb = color.r, color.g, color.b end

	-- as it cools the white goes and the violet stays
	local hot = math.min(level * 1.6, 1)
	local cr, cg, cb = 0.55 + 0.4 * hot, 0.5 + 0.47 * hot, 1
	local bx, by, bz, tx, ty, tz = 0, 0, 0, 0, 0, 0

	if self.base then
		bx, by, bz = self.base.x - self.base_start.x,
		self.base.y - self.base_start.y,
		self.base.z - self.base_start.z
		tx, ty, tz = self.tip.x - self.tip_start.x,
		self.tip.y - self.tip_start.y,
		self.tip.z - self.tip_start.z
	end

	for _, channel in ipairs(self.channels) do
		local points, count = channel.points, channel.count
		local shown = channel.bright * (channel.branch and first or level)

		if shown > 0.004 then
			local width = channel.width * (0.6 + 0.4 * math.min(level, 1))
			local bright = shown * 3.2

			for i = 0, count - 1 do
				local k = i * 3
				local s = channel.at + channel.along * i / count

				if self.between then
					s = self.between[1] + (self.between[2] - self.between[1]) * s
				end

				local ox, oy, oz = bx + (tx - bx) * s, by + (ty - by) * s, bz + (tz - bz) * s
				local ax, ay, az = points[k], points[k + 1], points[k + 2]
				local dx, dy, dz = points[k + 3] - ax, points[k + 4] - ay, points[k + 5] - az
				local thin = channel.branch and 1 - i / count or 1
				local b = bright * (0.3 + 0.7 * thin)
				core:AddStreak(
					ax + dx * 0.5 + ox,
					ay + dy * 0.5 + oy,
					az + dz * 0.5 + oz,
					dx,
					dy,
					dz,
					math.sqrt(dx * dx + dy * dy + dz * dz) * 0.5,
					width * (0.35 + 0.65 * thin),
					cr * b,
					cg * b,
					cb * b,
					1
				)
			end

			-- the glow does not follow every kink
			local halo = shown * 0.075 * self.halo

			for i = 0, count - 1, HALO_STEP do
				local k, l = i * 3, math.min(i + HALO_STEP, count) * 3
				local s = channel.at + channel.along * i / count

				if self.between then
					s = self.between[1] + (self.between[2] - self.between[1]) * s
				end

				local ox, oy, oz = bx + (tx - bx) * s, by + (ty - by) * s, bz + (tz - bz) * s
				local ax, ay, az = points[k], points[k + 1], points[k + 2]
				local dx, dy, dz = points[l] - ax, points[l + 1] - ay, points[l + 2] - az
				local length = math.sqrt(dx * dx + dy * dy + dz * dz)
				local reach = channel.width * 14

				if length > 1e-5 then
					glow:AddStreak(
						ax + dx * 0.5 + ox,
						ay + dy * 0.5 + oy,
						az + dz * 0.5 + oz,
						dx,
						dy,
						dz,
						length * 0.75 + reach,
						reach,
						hr * halo,
						hg * halo,
						hb * halo,
						1
					)
				end
			end
		end
	end
end

function bolts.Clear()
	table.clear(active)
end

function bolts.GetCount()
	return #active
end

event.AddListener("Update", "vfx_bolts", function(dt)
	if not active[1] then return end

	local core = sprites.GetBatch(vfx.GetTexture("bolt"), LIGHT)
	local glow = sprites.GetBatch(nil, LIGHT)

	for i = #active, 1, -1 do
		local bolt = active[i]

		-- what was struck this frame is seen before it fades
		if bolt.seen then bolt.time = bolt.time + dt end

		bolt.seen = true

		if bolt.time >= bolt.life then
			table.remove(active, i)
		else
			bolt:Draw(core, glow)
		end
	end
end)

return bolts
