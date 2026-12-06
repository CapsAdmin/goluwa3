local T = import("test/environment.lua")
local ffi = require("ffi")
local deflate = import("goluwa/codecs/deflate.lua")

local function round_trip(str, min_match)
	local input = ffi.new("uint8_t[?]", #str + 1)
	ffi.copy(input, str, #str)
	local compressed = deflate.Encode(input, #str, min_match or 3)
	local out, size = deflate.Decode(compressed, "zlib")
	T(size)["=="](#str)
	T(ffi.string(out.Buffer, size) == str)["=="](true)
	local adler = deflate.Adler32(input, #str)
	local n = #compressed
	T(
		compressed:byte(n - 3) * 16777216 + compressed:byte(n - 2) * 65536 + compressed:byte(n - 1) * 256 + compressed:byte(n)
	)["=="](adler)
	return compressed
end

T.Test("deflate encode round trips empty and tiny inputs", function()
	round_trip("")
	round_trip("a")
	round_trip("ab")
	round_trip("abc")
	round_trip("aaaa")
end)

T.Test("deflate encode round trips long runs at distance one", function()
	T(#round_trip(("x"):rep(100000)))["<"](1000)
end)

T.Test("deflate encode round trips data larger than the window", function()
	local words = {}
	math.randomseed(3)

	for i = 1, 60000 do
		words[i] = tostring(math.random(1, 5000))
	end

	local str = table.concat(words, " ")
	T(#str)[">"](65536)
	T(#round_trip(str))["<"](#str / 2)
	T(#round_trip(str, 10))["<"](#str)
end)

T.Test("deflate encode keeps incompressible data valid and near its raw size", function()
	local bytes = {}
	math.randomseed(7)

	for i = 1, 150000 do
		bytes[i] = string.char(math.random(0, 255))
	end

	local str = table.concat(bytes)
	T(#round_trip(str))["<"](#str + 64)
end)

T.Test("deflate adler32 matches the bytewise sum", function()
	local str = ("\255"):rep(20000) .. "goluwa"
	local input = ffi.new("uint8_t[?]", #str)
	ffi.copy(input, str, #str)
	local sum = 1

	for i = 1, #str do
		sum = deflate.adler32(str:byte(i), sum)
	end

	T(deflate.Adler32(input, #str))["=="](sum)
end)
