local ffi = require("ffi")
local render2d = import("goluwa/render2d/render2d.lua")
local fonts = import("goluwa/render2d/fonts.lua")
local layers = {}

local function hue(h)
	h = (h % 1) * 6
	return math.clamp(math.abs(h - 3) - 1, 0, 1),
	math.clamp(2 - math.abs(h - 2), 0, 1),
	math.clamp(2 - math.abs(h - 4), 0, 1)
end

local function random(self)
	self.seed = (self.seed * 1103515245 + 12345) % 2147483648
	return self.seed / 2147483648
end

local function class(paint)
	local meta = {Paint = paint}
	meta.__index = meta
	return function(config)
		local self = setmetatable(table.copy(config or {}), meta)
		self.brightness = self.brightness or 1
		self.seed = self.seed or 1
		self.last_time = 0
		return self
	end
end

local function step(self, t)
	local dt = t - self.last_time
	self.last_time = t
	return dt
end

layers.Plasma = class(function(self, canvas, t)
	local w, h, b = canvas.width, canvas.height, self.brightness
	local scale = self.scale or 1
	local ts = t * (self.speed or 1)
	local cx, cy = w / 2 + math.sin(ts * 0.4) * w * 0.3, h / 2 + math.cos(ts * 0.3) * h * 0.4

	if not self.columns then
		self.columns = ffi.new("double[?][3]", w)
		self.rows = ffi.new("double[?][3]", h)
	end

	local columns, rows = self.columns, self.rows

	for x = 0, w - 1 do
		local c = columns[x]
		c[0] = math.sin(x * 0.11 / scale + ts)
		c[1] = math.sin(x * 0.07 / scale + ts * 0.7)
		c[2] = math.cos(x * 0.07 / scale + ts * 0.7)
	end

	for y = 0, h - 1 do
		local r = rows[y]
		r[0] = math.sin(y * 0.23 / scale - ts * 1.3)
		r[1] = math.cos(y * 0.13 / scale)
		r[2] = math.sin(y * 0.13 / scale)
	end

	for y = 0, h - 1 do
		local row = rows[y]
		local dy2 = (y - cy) ^ 2

		for x = 0, w - 1 do
			local c = columns[x]
			local v = c[0] + row[0] + c[1] * row[1] + c[2] * row[2] + math.sin(math.sqrt((x - cx) ^ 2 + dy2) * 0.17 / scale - ts * 2)
			local r, g, bl = hue(v / 8 + ts * 0.05)
			canvas:Set(x, y, r * b, g * b, bl * b)
		end
	end
end)
layers.Rainbow = class(function(self, canvas, t)
	local w, h, b = canvas.width, canvas.height, self.brightness
	local slant = self.slant or 1
	local cycles = self.cycles or 1

	for y = 0, h - 1 do
		for x = 0, w - 1 do
			local r, g, bl = hue((x + y * slant) / w * cycles - t * (self.speed or 0.3))
			canvas:Set(x, y, r * b, g * b, bl * b)
		end
	end
end)
layers.Stars = class(function(self, canvas, t)
	local w, h, b = canvas.width, canvas.height, self.brightness
	local dt = step(self, t)

	if not self.stars then
		self.stars = {}

		for i = 1, self.count or math.floor(w * h / 40) do
			local r, g, bl = hue(random(self))
			local white = random(self) < 0.6 and 1 or 0
			self.stars[i] = {
				x = random(self) * w,
				y = math.floor(random(self) * h),
				speed = (0.2 + random(self)) * (self.drift or 6),
				phase = random(self) * math.pi * 2,
				rate = 1 + random(self) * 4,
				r = math.lerp(white, r, 1),
				g = math.lerp(white, g, 1),
				b = math.lerp(white, bl, 1),
			}
		end
	end

	canvas:Clear(0, 0, 0, 0)

	for _, star in ipairs(self.stars) do
		star.x = (star.x - star.speed * dt) % w
		local k = (0.5 + 0.5 * math.sin(t * star.rate + star.phase)) ^ 3 * b
		canvas:Set(math.floor(star.x), star.y, star.r * k, star.g * k, star.b * k)
	end
end)
layers.Snow = class(function(self, canvas, t)
	local w, h, b = canvas.width, canvas.height, self.brightness
	local dt = step(self, t)

	if not self.flakes then
		self.flakes = {}

		for i = 1, self.count or math.floor(w / 3) do
			self.flakes[i] = {
				x = random(self) * w,
				y = random(self) * h,
				speed = 4 + random(self) * 8,
				phase = random(self) * math.pi * 2,
			}
		end
	end

	canvas:Clear(0, 0, 0, 0)

	for _, flake in ipairs(self.flakes) do
		flake.y = flake.y + flake.speed * dt

		if flake.y >= h then
			flake.y = flake.y - h
			flake.x = random(self) * w
		end

		local x = math.floor(flake.x + math.sin(t * 1.5 + flake.phase) * 1.5) % w
		local k = (0.5 + flake.speed / 24) * b
		canvas:Set(x, math.floor(flake.y), 0.85 * k, 0.9 * k, k)
	end
end)
layers.MatrixRain = class(function(self, canvas, t)
	local w, h, b = canvas.width, canvas.height, self.brightness
	local dt = step(self, t)
	local tail = self.tail or 10

	if not self.drops then
		self.drops = {}

		for x = 0, w - 1, self.spacing or 2 do
			self.drops[#self.drops + 1] = {x = x, y = random(self) * h * 2 - h, speed = 8 + random(self) * 20}
		end
	end

	canvas:Clear(0, 0, 0, 0)

	for _, drop in ipairs(self.drops) do
		drop.y = drop.y + drop.speed * dt

		if drop.y - tail > h then
			drop.y = -random(self) * h
			drop.speed = 8 + random(self) * 20
		end

		local head = math.floor(drop.y)

		for i = 0, tail - 1 do
			local k = (1 - i / tail) ^ 2 * b

			if i == 0 then
				canvas:Set(drop.x, head, 0.7 * k, k, 0.7 * k)
			else
				canvas:Set(drop.x, head - i, 0, k, 0.25 * k, k)
			end
		end
	end
end)
layers.Fireworks = class(function(self, canvas, t)
	local w, h, b = canvas.width, canvas.height, self.brightness
	local dt = step(self, t)
	self.rockets = self.rockets or {}
	self.sparks = self.sparks or {}
	self.next_launch = self.next_launch or 0

	if t >= self.next_launch then
		self.next_launch = t + (self.interval or 0.6) * (0.5 + random(self))
		local r, g, bl = hue(random(self))
		self.rockets[#self.rockets + 1] = {
			x = random(self) * w,
			y = h,
			vy = -(h * 1.2 + random(self) * h * 0.6),
			r = r,
			g = g,
			b = bl,
		}
	end

	canvas:Clear(0, 0, 0, 0)

	for i = #self.rockets, 1, -1 do
		local rocket = self.rockets[i]
		rocket.vy = rocket.vy + h * 1.4 * dt
		rocket.y = rocket.y + rocket.vy * dt
		canvas:Set(math.floor(rocket.x), math.floor(rocket.y), 1 * b, 0.8 * b, 0.5 * b)

		if rocket.vy >= 0 then
			table.remove(self.rockets, i)
			local count = self.sparks_per_burst or 28

			for j = 1, count do
				local angle = j / count * math.pi * 2
				local speed = h * (0.5 + random(self) * 0.4)
				self.sparks[#self.sparks + 1] = {
					x = rocket.x,
					y = rocket.y,
					vx = math.cos(angle) * speed,
					vy = math.sin(angle) * speed,
					life = 1,
					r = rocket.r,
					g = rocket.g,
					b = rocket.b,
				}
			end
		end
	end

	for i = #self.sparks, 1, -1 do
		local spark = self.sparks[i]
		spark.vy = spark.vy + h * 0.6 * dt
		spark.vx = spark.vx * (1 - dt * 1.5)
		spark.vy = spark.vy * (1 - dt * 1.5)
		spark.x = spark.x + spark.vx * dt
		spark.y = spark.y + spark.vy * dt
		spark.life = spark.life - dt * 0.9

		if spark.life <= 0 then
			table.remove(self.sparks, i)
		else
			local k = spark.life * b
			canvas:Add(math.floor(spark.x), math.floor(spark.y), spark.r * k, spark.g * k, spark.b * k)
		end
	end
end)
local HEART = {
	".XX.XX.",
	"XXXXXXX",
	"XXXXXXX",
	".XXXXX.",
	"..XXX..",
	"...X...",
}
layers.Hearts = class(function(self, canvas, t)
	local w, h, b = canvas.width, canvas.height, self.brightness
	local dt = step(self, t)

	if not self.hearts then
		self.hearts = {}

		for i = 1, self.count or math.floor(w / 24) do
			self.hearts[i] = {
				x = random(self) * w,
				y = random(self) * (h + 8),
				speed = 3 + random(self) * 5,
				phase = random(self) * math.pi * 2,
				tint = random(self),
			}
		end
	end

	canvas:Clear(0, 0, 0, 0)

	for _, heart in ipairs(self.hearts) do
		heart.y = heart.y - heart.speed * dt

		if heart.y < -6 then
			heart.y = h
			heart.x = random(self) * w
		end

		local ox = math.floor(heart.x + math.sin(t + heart.phase) * 3)
		local oy = math.floor(heart.y)
		local r, g, bl = b, (0.1 + heart.tint * 0.4) * b, (0.3 + heart.tint * 0.3) * b

		for row, line in ipairs(HEART) do
			for col = 1, #line do
				if line:byte(col) == 88 then
					canvas:Set(ox + col - 1, oy + row - 1, r, g, bl)
				end
			end
		end
	end
end)
layers.Ripples = class(function(self, canvas, t)
	local w, h, b = canvas.width, canvas.height, self.brightness
	self.rings = self.rings or {}
	self.next_ring = self.next_ring or 0

	if t >= self.next_ring then
		self.next_ring = t + (self.interval or 0.5)
		local r, g, bl = hue(random(self))
		self.rings[#self.rings + 1] = {x = random(self) * w, y = random(self) * h, born = t, r = r, g = g, b = bl}
	end

	canvas:Clear(0, 0, 0, 0)
	local speed = self.speed or 14
	local life = self.life or 3

	for i = #self.rings, 1, -1 do
		local ring = self.rings[i]
		local age = t - ring.born

		if age > life then
			table.remove(self.rings, i)
		else
			local radius = age * speed
			local k = (1 - age / life) * b
			local steps = math.max(math.floor(radius * 6.3), 8)

			for j = 0, steps - 1 do
				local a = j / steps * math.pi * 2
				canvas:Add(
					math.floor(ring.x + math.cos(a) * radius + 0.5),
					math.floor(ring.y + math.sin(a) * radius + 0.5),
					ring.r * k,
					ring.g * k,
					ring.b * k
				)
			end
		end
	end
end)

do
	local function run(color, length)
		return {color[1], color[2], color[3], color[4] or 1, length}
	end

	local OFF = {0, 0, 0, 0}
	local RED, GREEN, BLUE = {1, 0, 0}, {0, 1, 0}, {0, 0, 1}
	local YELLOW, CYAN, MAGENTA, WHITE = {1, 1, 0}, {0, 1, 1}, {1, 0, 1}, {1, 1, 1}
	layers.border_patterns = {
		dash = {run(RED, 8), run(OFF, 8)},
		traffic = {run(RED, 4), run(GREEN, 4), run(YELLOW, 4), run(OFF, 2)},
		pearls = {run(WHITE, 1), run(OFF, 2)},
		candy = {run(RED, 3), run(WHITE, 3)},
		twin = {run(CYAN, 6), run(MAGENTA, 6)},
		rgb = {run(RED, 3), run(OFF, 1), run(GREEN, 3), run(OFF, 1), run(BLUE, 3), run(OFF, 1)},
		comet = {
			run({1, 1, 1}, 1),
			run({1, 0.6, 0.1}, 2),
			run({0.6, 0.2, 0}, 3),
			run({0.25, 0.05, 0}, 4),
			run(OFF, 14),
		},
		rainbow = "rainbow",
	}

	local function pattern_length(pattern)
		local length = 0

		for _, segment in ipairs(pattern) do
			length = length + segment[5]
		end

		return length
	end

	local function sample(pattern, length, s)
		s = s % length

		for _, segment in ipairs(pattern) do
			if s < segment[5] then
				return segment[1], segment[2], segment[3], segment[4]
			end

			s = s - segment[5]
		end
	end

	local function ring_point(i, x0, y0, x1, y1)
		local top = x1 - x0
		local right = top + y1 - y0
		local bottom = right + x1 - x0

		if i < top then return x0 + i, y0 end

		if i < right then return x1, y0 + i - top end

		if i < bottom then return x1 - (i - right), y1 end

		return x0, y1 - (i - bottom)
	end

	layers.Border = class(function(self, canvas, t)
		local w, h, b = canvas.width, canvas.height, self.brightness
		local pattern = layers.border_patterns[self.pattern or "traffic"] or self.pattern
		local mode = self.mode or "clockwise"
		local thickness = self.thickness or 1
		local length = pattern ~= "rainbow" and pattern_length(pattern) or 0
		local travel = math.floor(t * (self.speed or 20))
		local dark = mode == "blink" and math.floor(t * (self.blink_rate or 2)) % 2 == 1
		canvas:Clear(0, 0, 0, 0)

		for ring = 0, thickness - 1 do
			local x0, y0, x1, y1 = ring, ring, w - 1 - ring, h - 1 - ring
			local perimeter = (x1 - x0 + y1 - y0) * 2
			local offset = 0

			if mode == "clockwise" then
				offset = -travel
			elseif mode == "counterclockwise" then
				offset = travel
			elseif mode == "alternate" then
				offset = ring % 2 == 0 and -travel or travel
			end

			for i = 0, perimeter - 1 do
				local r, g, bl, a

				if pattern == "rainbow" then
					r, g, bl = hue((i + offset) / perimeter * (self.cycles or 2))
					a = 1
				else
					r, g, bl, a = sample(pattern, length, i + offset + ring * (self.ring_shift or 0))
				end

				local x, y = ring_point(i, x0, y0, x1, y1)

				if dark or a == 0 then
					canvas:Set(x, y, 0, 0, 0, 1)
				else
					canvas:Set(x, y, r * b, g * b, bl * b, a)
				end
			end
		end
	end)
end

do
	local font_cache = {}

	function layers.GetFont(size, path)
		path = path or
			fonts.FindFontPath("DejaVuSans-Bold.ttf") or
			fonts.GetDefaultSystemFontPath()
		local key = path .. "\0" .. size

		if not font_cache[key] then
			font_cache[key] = fonts.New{Path = path, Size = size, Aliased = true}
		end

		return font_cache[key]
	end

	local Text = {}
	Text.__index = Text

	function layers.Text(config)
		local self = setmetatable(table.copy(config), Text)
		self.font = layers.GetFont(self.size or 16, self.font_path)
		self.speed = self.speed or 30
		self.direction = self.direction or "left"
		self.color = self.color or {1, 1, 1}
		return self
	end

	function Text:GetString(t)
		if type(self.text) == "function" then return self.text(t) end

		return self.text
	end

	function Text:DrawString(str, x, y, t)
		local font = self.font
		local color = self.color

		if self.outline then
			local o = self.outline
			render2d.SetColor(o[1], o[2], o[3], 1)

			for oy = -1, 1 do
				for ox = -1, 1 do
					if ox ~= 0 or oy ~= 0 then
						font:DrawText(str, x + ox, y + oy, nil, nil, "cap_center")
					end
				end
			end
		end

		if color == "rainbow" or type(color) == "function" then
			local cursor = x
			local i = 0

			for char in str:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
				local r, g, b

				if color == "rainbow" then
					r, g, b = hue(i * 0.08 - t * 0.5)
				else
					r, g, b = color(i, t)
				end

				render2d.SetColor(r, g, b, 1)
				font:DrawText(char, cursor, y, nil, nil, "cap_center")
				cursor = cursor + font:GetTextSize(char)
				i = i + 1
			end
		else
			render2d.SetColor(color[1], color[2], color[3], 1)
			font:DrawText(str, x, y, nil, nil, "cap_center")
		end
	end

	function Text:Draw(w, h, t)
		local str = self:GetString(t)
		local text_w = self.font:GetTextSize(str)
		local y = math.floor(self.y or h / 2)
		local direction = self.direction

		if direction == "static" then
			if self.blink and math.floor(t * self.blink) % 2 == 1 then return end

			local x = self.x or math.floor((w - text_w) / 2)
			self:DrawString(str, x, y, t)
			return
		end

		if direction == "up" then
			local lines = str:split("\n")
			local line_h = self.line_height or self.size or 16
			local period = #lines * line_h + (self.gap or h)
			local top = h - math.floor(t * self.speed) % period

			for _, base in ipairs{top, top - period} do
				for i, line in ipairs(lines) do
					local line_y = base + (i - 0.5) * line_h

					if line_y > -line_h and line_y < h + line_h then
						self:DrawString(line, math.floor((w - self.font:GetTextSize(line)) / 2), math.floor(line_y), t)
					end
				end
			end

			return
		end

		local period = text_w + (self.gap or w / 3)
		local offset = math.floor(t * self.speed) % period
		local x = direction == "left" and w - offset or offset - period

		while x > -period do
			x = x - period
		end

		while x < w do
			if x + text_w > 0 then self:DrawString(str, x, y, t) end

			x = x + period
		end
	end
end

do
	local Sprite = {}
	Sprite.__index = Sprite

	function layers.Sprite(config)
		local self = setmetatable(table.copy(config), Sprite)
		self.fps = self.fps or 4
		self.x = self.x or 0
		self.y = self.y or 0
		self.width = #self.frames[1][1]
		self.height = #self.frames[1]
		return self
	end

	function Sprite:Paint(canvas, t)
		canvas:Clear(0, 0, 0, 0)
		local frame = self.frames[math.floor(t * self.fps) % #self.frames + 1]
		local x, y = self.x, self.y

		if self.motion == "bounce" then
			local span = canvas.width - self.width
			local p = (t * (self.speed or 20)) % (span * 2)
			x = math.floor(p < span and p or span * 2 - p)
		elseif self.motion == "scroll" then
			x = math.floor(canvas.width - (t * (self.speed or 20)) % (canvas.width + self.width))
		elseif self.motion == "hop" then
			y = y - math.floor(math.abs(math.sin(t * (self.hop_rate or 3))) * (self.hop or 3))
		end

		for row, line in ipairs(frame) do
			for col = 1, #line do
				local color = self.palette[line:sub(col, col)]

				if color then
					canvas:Set(x + col - 1, y + row - 1, color[1], color[2], color[3], color[4] or 1)
				end
			end
		end
	end
end

return layers
