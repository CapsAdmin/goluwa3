local base64 = {}
local b = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function base64.Encode(data)
	return (
			(
				data:gsub(".", function(x)
					local r, b = "", x:byte()

					for i = 8, 1, -1 do
						r = r .. (b % 2 ^ i - b % 2 ^ (i - 1) > 0 and "1" or "0")
					end

					return r
				end) .. "0000"
			):gsub("%d%d%d?%d?%d?%d?", function(x)
				if (#x < 6) then return "" end

				local c = 0

				for i = 1, 6 do
					c = c + (x:sub(i, i) == "1" and 2 ^ (6 - i) or 0)
				end

				return b:sub(c + 1, c + 1)
			end) .. (
				{"", "==", "="}
			)[#data % 3 + 1]
		)
end

do
	local ffi = require("ffi")
	local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift
	local bytes_t = ffi.typeof("uint8_t[?]")
	local const_bytes_ptr_t = ffi.typeof("const uint8_t *")
	local decode_map = ffi.new("int8_t[256]")
	ffi.fill(decode_map, 256, 0xFF)

	for i = 1, #b do
		decode_map[b:byte(i)] = i - 1
	end

	function base64.Decode(data)
		local len = #data
		local input = ffi.cast(const_bytes_ptr_t, data)
		local output = bytes_t(math.floor(len * 3 / 4) + 3)
		local acc, bits, n = 0, 0, 0

		for i = 0, len - 1 do
			local v = decode_map[input[i]]

			if v >= 0 then
				acc = bor(lshift(acc, 6), v)
				bits = bits + 6

				if bits >= 8 then
					bits = bits - 8
					output[n] = band(rshift(acc, bits), 0xFF)
					n = n + 1
				end
			end
		end

		return ffi.string(output, n)
	end
end

return base64
