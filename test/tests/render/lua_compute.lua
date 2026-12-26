local T = import("test/environment.lua")
local ffi = require("ffi")
local iso = import("goluwa/render3d/model/iso_surface.lua")
local lua_compute = import("goluwa/render/lua_compute.lua")
local lua_program = import("goluwa/render/lua_program.lua")
local abs, sqrt, exp, min, max, atan2 = math.abs, math.sqrt, math.exp, math.min, math.max, math.atan2
local LIST = {[0] = 0.5, 1.5, -2, 4, 0.25}
local RODS = {{at = {0.2, 0.1, 0}, r = 0.1}, {at = {-0.3, 0.2, 0.4}, r = 0.2}}
local missing

local function several(x, y)
	if x > y then return x - y, y end

	return y - x, x * 2
end

local function shift(x, y)
	x = x + 1
	return x * y
end

local function swap(x, y)
	x, y = y, x - y
	return x * 3 + y
end

local CASES = {
	arithmetic = function(x, y, z)
		return (x + y * 2 - z / 3) ^ 2 + (abs(x) + 0.1) ^ 1.7 - (x * 5) % 0.75 + sqrt(abs(y)) + exp(-z * z) + atan2(x, y + 3)
	end,
	blends = function(x, y, z)
		local d = iso.Cone(x, y, z, -0.5, 0, 0.1, 0.5, 0.2, 0, 0.2, 0.1)
		d = iso.SmoothUnion(d, iso.Ellipsoid(x, y - 0.4, z, 0.3, 0.2, 0.25), 0.1)
		d = iso.SmoothCut(d, iso.Sphere(x, y, z, 0.2), 0.05)
		return min(d, iso.Box(x, y, z + 0.5, 0.1, 0.2, 0.3), 0.7)
	end,
	noise = function(x, y, z)
		return iso.Noise(x * 9 - 40, y * 7, z * 11 + 3)
	end,
	branches = function(x, y, z)
		local d = 1

		if x > 0.5 then
			return y
		elseif y > 0 and not (z > 0) then
			d = x > 0 and y or z
		else
			local e = (x < -0.5 or z > 0.5) and x * 2 or -y
			d = d + e
		end

		if missing then d = missing(d) end

		return x ~= y and d or 0
	end,
	calls = function(x, y, z)
		local a, b = several(x, y)
		return a + b * 2 + shift(z, x) + swap(x, z) + several(y, z) + x
	end,
	tables = function(x, y, z)
		local d = 1

		for i = 1, #RODS do
			local rod = RODS[i]
			d = min(d, sqrt((x - rod.at[1]) ^ 2 + (y - rod.at[2]) ^ 2) - rod.r)
		end

		local at = abs(z) * 3.99
		local i = at - at % 1
		return d + LIST[i] + (LIST[i + 1] - LIST[i]) * (at - i)
	end,
	condition = function(x, y, z)
		return x > 0 and y > 0 or z > 0.5
	end,
}

T.Test3D("a lua function gives the same on the gpu", function()
	local COUNT = 1000
	local places, values = ffi.new("double[?]", COUNT * 3 + 1), ffi.new("double[?]", COUNT + 1)

	for i = 1, COUNT * 3 do
		places[i] = (i * 0.6180339887) % 1 * 2 - 1
	end

	for name, f in pairs(CASES) do
		lua_compute.Run(f, places, COUNT, values)

		for i = 1, COUNT do
			local want = f(places[i * 3 - 2], places[i * 3 - 1], places[i * 3])

			if type(want) == "boolean" then want = want and 1 or 0 end

			if not (abs(want - values[i]) < 1e-4) then
				error(("%s at %d: %f instead of %f"):format(name, i, values[i], want))
			end
		end
	end
end)

T.Test("a lua function that can not run on the gpu is an error", function()
	local counter = 0
	local ok, message = pcall(lua_program.Translate, function(x, y, z)
		counter = counter + 1
		return x
	end)
	T(ok)["=="](false)
	T(message:find("not a number of its own", 1, true) ~= nil)["=="](true)
	T((pcall(lua_program.Translate, function(x, y, z)
		while x > 1 do
			x = x - 1
		end

		return x
	end)))["=="](false)
end)
