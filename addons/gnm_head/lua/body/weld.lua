local ffi = require("ffi")
local floor, ceil, log = math.floor, math.ceil, math.log
-- positions has three numbers for each of count vertices. Returns for each the first one that is at the same place, whatever
-- their uv: where both round to the same multiple of precision
return function(positions, count, precision)
	local size = 2 ^ ceil(log(count * 2 + 2) / log(2))
	-- which vertex is at a place by its numbers, or at the next free one after that
	local slots, rounded = ffi.new("int32_t[?]", size), ffi.new("int32_t[?]", count * 3)
	local same = ffi.new("int32_t[?]", count)
	ffi.fill(slots, size * 4, 0xff)

	for i = 0, count - 1 do
		local o = i * 3
		local a = floor(positions[o] / precision + 0.5)
		local b = floor(positions[o + 1] / precision + 0.5)
		local c = floor(positions[o + 2] / precision + 0.5)
		rounded[o], rounded[o + 1], rounded[o + 2] = a, b, c
		local slot = (a * 7919 + b * 104729 + c * 1299709) % size
		local found = slots[slot]

		while
			found >= 0 and
			(
				rounded[found * 3] ~= a or
				rounded[found * 3 + 1] ~= b or
				rounded[found * 3 + 2] ~= c
			)
		do
			slot = (slot + 1) % size
			found = slots[slot]
		end

		if found < 0 then
			slots[slot] = i
			found = i
		end

		same[i] = found
	end

	return same
end
