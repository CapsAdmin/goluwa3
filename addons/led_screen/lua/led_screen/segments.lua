local segments = {}
local DIGITS = {
	[0] = "abcdef",
	"bc",
	"abdeg",
	"abcdg",
	"bcfg",
	"acdfg",
	"acdefg",
	"abc",
	"abcdefg",
	"abcdfg",
}

function segments.Layout(config)
	local layout = {
		digits = config.digits or 2,
		width = config.width or 9,
		height = config.height or 15,
		thickness = config.thickness or 2,
		gap = config.gap or 3,
		x = config.x or 0,
		y = config.y or 0,
	}
	layout.columns = layout.x * 2 + layout.digits * layout.width + (layout.digits - 1) * layout.gap
	layout.rows = layout.y * 2 + layout.height
	return layout
end

function segments.At(layout, x, y)
	local w, h, t = layout.width, layout.height, layout.thickness
	x, y = x - layout.x, y - layout.y

	if x < 0 or y < 0 or y >= h then return end

	local digit = math.floor(x / (w + layout.gap))
	x = x - digit * (w + layout.gap)

	if digit >= layout.digits or x >= w then return end

	local middle = math.floor((h - t) / 2)
	local inner_x = x >= t and x < w - t
	local left, right = x < t, x >= w - t

	if inner_x then
		if y < t then return digit + 1, "a" end

		if y >= middle and y < middle + t then return digit + 1, "g" end

		if y >= h - t then return digit + 1, "d" end

		return
	end

	if y >= t and y < middle then return digit + 1, left and "f" or "b" end

	if y >= middle + t and y < h - t then return digit + 1, left and "e" or "c" end
end

function segments.Mask(layout)
	return function(x, y)
		return segments.At(layout, x, y) ~= nil
	end
end

do
	local Counter = {}
	Counter.__index = Counter

	function segments.Counter(config)
		local self = setmetatable(table.copy(config), Counter)
		self.lit = {}
		return self
	end

	function Counter:Paint(canvas)
		canvas:Clear(0, 0, 0, 0)

		if not self.value or not self.color then return end

		local layout = self.layout
		local text = tostring(math.floor(self.value))

		for i = 1, layout.digits do
			local k = #text - layout.digits + i
			self.lit[i] = k >= 1 and DIGITS[tonumber(text:sub(k, k))] or nil
		end

		local r, g, b = self.color[1], self.color[2], self.color[3]

		for y = 0, canvas.height - 1 do
			for x = 0, canvas.width - 1 do
				local digit, segment = segments.At(layout, x, y)

				if digit and self.lit[digit] and self.lit[digit]:find(segment, 1, true) then
					canvas:Set(x, y, r, g, b, 1)
				end
			end
		end
	end
end

return segments
