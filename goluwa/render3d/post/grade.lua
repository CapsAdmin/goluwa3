-- tone curves and look up tables, for the grade steps (post/filters/grade.lua) and the tonemap step's table
local ffi = require("ffi")
local vfs = import("goluwa/vfs.lua")
local lut_codec = import("goluwa/codecs/lut.lua")
local curve = import("goluwa/math/curve.lua")
local grade = {}
local LUT_SAMPLER = {
	min_filter = "nearest",
	mag_filter = "nearest",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
}

local LUT_SPACES = {srgb = 0, gamma24 = 1, linear = 2}

function grade.LoadLut(path)
	return lut_codec.Decode(path, assert(vfs.Read(path)))
end

local LUT_DIRECTORY = "luts/"

function grade.FindLuts()
	local paths = {}
	local seen = {}

	vfs.FindRecursive(
		LUT_DIRECTORY,
		function(path)
			if not seen[path] then
				seen[path] = true
				paths[#paths + 1] = path
			end
		end,
		{"cube", "dat", "png"}
	)

	table.sort(paths, function(a, b)
		return a:lower() < b:lower()
	end)

	return paths
end

-- every table that was asked for, false for one that could not be read
local loaded = {}

local function make_texture_3d(lut)
	local Texture = import("goluwa/render/texture.lua")
	local size = lut.size
	local width = size * size
	local pixels = ffi.new("float[?]", width * size * 4)

	for blue = 0, size - 1 do
		for green = 0, size - 1 do
			for red = 0, size - 1 do
				local from = (red + green * size + blue * size * size) * 3
				local to = (green * width + blue * size + red) * 4
				pixels[to] = lut.data[from]
				pixels[to + 1] = lut.data[from + 1]
				pixels[to + 2] = lut.data[from + 2]
				pixels[to + 3] = 1
			end
		end
	end

	-- the table as a strip of slices, x = blue * size + red, y = green, read with texelFetch
	return Texture.New{
		buffer = pixels,
		width = width,
		height = size,
		format = "r32g32b32a32_sfloat",
		sampler = LUT_SAMPLER,
	}
end

local function make_texture_1d(lut)
	local Texture = import("goluwa/render/texture.lua")
	local size = lut.shaper_size
	local pixels = ffi.new("float[?]", size * 4)

	for i = 0, size - 1 do
		pixels[i * 4] = lut.shaper[i * 3]
		pixels[i * 4 + 1] = lut.shaper[i * 3 + 1]
		pixels[i * 4 + 2] = lut.shaper[i * 3 + 2]
		pixels[i * 4 + 3] = 1
	end

	return Texture.New{
		buffer = pixels,
		width = size,
		height = 1,
		format = "r32g32b32a32_sfloat",
		sampler = LUT_SAMPLER,
	}
end

-- {lut, texture_3d, texture_1d} of the file, nil for none
function grade.GetLut(path)
	if path == "" then return nil end

	local entry = loaded[path]

	if entry == nil then
		local ok, lut = pcall(grade.LoadLut, path)

		if ok then
			entry = {
				lut = lut,
				texture_3d = lut.size and make_texture_3d(lut),
				texture_1d = lut.shaper_size and make_texture_1d(lut),
			}
		else
			wlog("lut %s: %s", path, lut)
			entry = false
		end

		loaded[path] = entry
	end

	return entry or nil
end

-- the uniforms GetLutGLSL reads
grade.lut_block = {
	{"lut_mode", "int"},
	{"lut_strength", "float"},
	{"lut_size_3d", "int"},
	{"lut_size_1d", "int"},
	{"lut_domain_min", "float"},
	{"lut_domain_max", "float"},
	{"lut_shaper_min", "float"},
	{"lut_shaper_max", "float"},
}

function grade.WriteLutBlock(block, path, strength, space)
	local entry = grade.GetLut(path)
	local lut = entry and entry.lut
	block.lut_strength = strength
	block.lut_mode = lut and bit.bor(1, bit.lshift(LUT_SPACES[space], 2)) or 0
	block.lut_size_3d = lut and lut.size or 0
	block.lut_size_1d = lut and lut.shaper_size or 0

	if lut then
		block.lut_domain_min = lut.domain_min
		block.lut_domain_max = lut.domain_max
		block.lut_shaper_min = lut.shaper_min
		block.lut_shaper_max = lut.shaper_max
	end
end

grade.CURVE_SIZE = 4096
grade.CURVE_RANGE = 8

function grade.ParseCurve(text)
	local points = {}

	for x, y in text:gmatch("([^%s,]+)%s+([^%s,]+)") do
		points[#points + 1] = {assert(tonumber(x), text), assert(tonumber(y), text)}
	end

	for i = 2, #points do
		assert(points[i][1] > points[i - 1][1], "tone curve points must have increasing x: " .. text)
	end

	return points
end

function grade.FormatCurve(points)
	local parts = {}

	for i, point in ipairs(points) do
		parts[i] = string.format("%.4g %.4g", point[1], point[2])
	end

	return table.concat(parts, ", ")
end

function grade.CompileCurve(text)
	if text == "" then return nil end

	local points = grade.ParseCurve(text)

	if not points[1] then return nil end

	return {points = points, tangents = curve.MonotoneTangents(points)}
end

function grade.EvaluateCurve(compiled, x)
	if not compiled then return x end

	return curve.EvaluateMonotone(compiled.points, compiled.tangents, x, 1)
end

-- the four curves (all channels, red, green, blue) as one row, kept in cache until the texts change. nil without any
function grade.GetCurveTexture(cache, all, red, green, blue)
	local key = all .. "|" .. red .. "|" .. green .. "|" .. blue

	if key == cache.key then return cache.texture end

	if cache.texture then cache.texture:Remove() end

	cache.key, cache.texture = key, nil

	if key == "|||" then return nil end

	local ok, compiled = pcall(function()
		return {
			grade.CompileCurve(all),
			grade.CompileCurve(red),
			grade.CompileCurve(green),
			grade.CompileCurve(blue),
		}
	end)

	if not ok then
		wlog("tone curve: %s", compiled)
		return nil
	end

	local size = grade.CURVE_SIZE
	local pixels = ffi.new("float[?]", size * 4)

	for i = 0, size - 1 do
		local x = grade.EvaluateCurve(compiled[1], i / (size - 1) * grade.CURVE_RANGE)
		pixels[i * 4] = grade.EvaluateCurve(compiled[2], x)
		pixels[i * 4 + 1] = grade.EvaluateCurve(compiled[3], x)
		pixels[i * 4 + 2] = grade.EvaluateCurve(compiled[4], x)
		pixels[i * 4 + 3] = 1
	end

	local Texture = import("goluwa/render/texture.lua")
	cache.texture = Texture.New{
		buffer = pixels,
		width = size,
		height = 1,
		format = "r32g32b32a32_sfloat",
		sampler = LUT_SAMPLER,
	}
	return cache.texture
end

local LUT_GLSL = [[
	float3 grade_lut_shaper(float3 v) {
		int last = BLOCK.lut_size_1d - 1;
		float3 f = clamp((v - BLOCK.lut_shaper_min) / (BLOCK.lut_shaper_max - BLOCK.lut_shaper_min), 0.0, 1.0) * float(last);
		int3 i0 = int3(floor(f));
		int3 i1 = min(i0 + 1, int3(last));
		float3 w = f - float3(i0);
		return float3(
			lerp(fetch_texel(LUT1D, int2(i0.x, 0), 0).r, fetch_texel(LUT1D, int2(i1.x, 0), 0).r, w.x),
			lerp(fetch_texel(LUT1D, int2(i0.y, 0), 0).g, fetch_texel(LUT1D, int2(i1.y, 0), 0).g, w.y),
			lerp(fetch_texel(LUT1D, int2(i0.z, 0), 0).b, fetch_texel(LUT1D, int2(i1.z, 0), 0).b, w.z)
		);
	}

	float3 grade_lut_cube(float3 v) {
		int size = BLOCK.lut_size_3d;
		float3 f = clamp((v - BLOCK.lut_domain_min) / (BLOCK.lut_domain_max - BLOCK.lut_domain_min), 0.0, 1.0) * float(size - 1);
		int3 i0 = int3(floor(f));
		int3 i1 = min(i0 + 1, int3(size - 1));
		float3 w = f - float3(i0);
		float3 c000 = fetch_texel(LUT3D, int2(i0.b * size + i0.r, i0.g), 0).rgb;
		float3 c100 = fetch_texel(LUT3D, int2(i0.b * size + i1.r, i0.g), 0).rgb;
		float3 c010 = fetch_texel(LUT3D, int2(i0.b * size + i0.r, i1.g), 0).rgb;
		float3 c110 = fetch_texel(LUT3D, int2(i0.b * size + i1.r, i1.g), 0).rgb;
		float3 c001 = fetch_texel(LUT3D, int2(i1.b * size + i0.r, i0.g), 0).rgb;
		float3 c101 = fetch_texel(LUT3D, int2(i1.b * size + i1.r, i0.g), 0).rgb;
		float3 c011 = fetch_texel(LUT3D, int2(i1.b * size + i0.r, i1.g), 0).rgb;
		float3 c111 = fetch_texel(LUT3D, int2(i1.b * size + i1.r, i1.g), 0).rgb;

		if (w.r > w.g) {
			if (w.g > w.b) return c000 + (c100 - c000) * w.r + (c110 - c100) * w.g + (c111 - c110) * w.b;

			if (w.r > w.b) return c000 + (c100 - c000) * w.r + (c101 - c100) * w.b + (c111 - c101) * w.g;

			return c000 + (c001 - c000) * w.b + (c101 - c001) * w.r + (c111 - c101) * w.g;
		}

		if (w.r > w.b) return c000 + (c010 - c000) * w.g + (c110 - c010) * w.r + (c111 - c110) * w.b;

		if (w.g > w.b) return c000 + (c010 - c000) * w.g + (c011 - c010) * w.b + (c111 - c011) * w.r;

		return c000 + (c001 - c000) * w.b + (c011 - c001) * w.g + (c111 - c011) * w.r;
	}

	float3 grade_lut(float3 x) {
		float3 v = x;

		int space = (BLOCK.lut_mode >> 2) & 3;

		if (space == 1) v = pow(SRGBToLinear(x), float3(1.0 / 2.4));
		else if (space == 2) v = SRGBToLinear(x);

		if (BLOCK.lut_size_1d > 0) v = grade_lut_shaper(v);

		if (BLOCK.lut_size_3d > 0) v = grade_lut_cube(v);

		v = clamp(v, 0.0, 1.0);
		float3 y = v;

		if (space == 1) y = LinearToSRGB(pow(v, float3(2.4)));
		else if (space == 2) y = LinearToSRGB(v);

		return lerp(x, y, BLOCK.lut_strength);
	}

	float3 grade_lut_log(float3 v, float3 plain) {
		if (BLOCK.lut_size_1d > 0) v = grade_lut_shaper(v);

		if (BLOCK.lut_size_3d > 0) v = grade_lut_cube(v);

		float3 y = clamp(v, 0.0, 1.0);
		int space = (BLOCK.lut_mode >> 2) & 3;

		if (space == 1) y = LinearToSRGB(pow(y, float3(2.4)));
		else if (space == 2) y = LinearToSRGB(y);

		return lerp(plain, y, BLOCK.lut_strength);
	}
]]
-- float3 grade_lut(float3 x) on a display signal and grade_lut_log(float3 encoded, float3 plain) on a camera log, block
-- is where grade.lut_block is and lut3d and lut1d are the textures
function grade.GetLutGLSL(block, lut3d, lut1d)
	return (LUT_GLSL:gsub("BLOCK", block):gsub("LUT3D", lut3d):gsub("LUT1D", lut1d))
end

return grade
