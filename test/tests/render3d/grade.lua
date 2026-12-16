local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local grade = import("goluwa/render3d/post/grade.lua")
local look = import("goluwa/render3d/post/look.lua")
local pvars = import("goluwa/cli/pvars.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local fs = import("goluwa/filesystem/fs.lua")
import("goluwa/render3d/post/blit_pass.lua")
import("goluwa/render3d/post/filters_pass.lua")

local function srgb_to_linear(c)
	return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end

local function linear_to_srgb(c)
	return c <= 0.0031308 and c * 12.92 or 1.055 * c ^ (1 / 2.4) - 0.055
end

local function clamp(x, min, max)
	return math.max(min, math.min(max, x))
end

local function luma(x)
	return 0.2126 * x[1] + 0.7152 * x[2] + 0.0722 * x[3]
end

local function reference(c, p)
	local brightness, contrast, saturation, warmth = (p.brightness or 0) / 100,
	(p.contrast or 0) / 100,
	(p.saturation or 0) / 100,
	(p.warmth or 0) / 100
	local x = {}

	for i = 1, 3 do
		x[i] = linear_to_srgb(clamp(c[i], 0, 1))
	end

	if p.curve then
		local compiled = {}

		for i = 1, 4 do
			compiled[i] = grade.CompileCurve(p.curve[i] or "")
		end

		for i = 1, 3 do
			x[i] = clamp(grade.EvaluateCurve(compiled[i + 1], grade.EvaluateCurve(compiled[1], x[i])), 0, 1)
		end
	end

	if brightness ~= 0 then
		for i = 1, 3 do
			x[i] = math.max(x[i], 0) ^ 2 ^ (-0.8 * brightness)
		end
	end

	if contrast ~= 0 then
		local power = 2 ^ (0.75 * contrast)
		local to_pivot = -1 / math.log(p.pivot or 0.5, 2)

		for i = 1, 3 do
			local t = math.max(x[i], 0) ^ to_pivot
			local a, b = t ^ power, (1 - t) ^ power
			x[i] = (a / (a + b)) ^ (1 / to_pivot)
		end
	end

	local grey = luma(x)
	local amount = math.max(1 + saturation, 0)
	local scale = {1 + 0.15 * warmth, 1, 1 - 0.15 * warmth}
	local out = {}

	for i = 1, 3 do
		local v = (grey + (x[i] - grey) * amount) * scale[i]
		out[i] = srgb_to_linear(clamp(v, 0, 1))
	end

	return out
end

T.Test("Graphics render3d grade tone sliders keep black and white and never reverse the tones", function()
	local values = {-100, -50, 0, 50, 100}

	local function check(p)
		T(reference({0, 0, 0}, p)[1])["~"](0, 1e-6)
		T(reference({1, 1, 1}, p)[1])["~"](1, 1e-6)
		local previous = -1

		for i = 0, 100 do
			local v = reference({i / 100, i / 100, i / 100}, p)[1]
			T(v >= previous - 1e-9)["=="](true)
			previous = v
		end
	end

	for _, brightness in ipairs(values) do
		for _, contrast in ipairs(values) do
			for _, pivot in ipairs{0.2, 0.5, 0.8} do
				check{brightness = brightness, contrast = contrast, pivot = pivot}
			end
		end
	end
end)

T.Test("Graphics render3d grade tone curve goes through its points without overshoot and on one to one past them", function()
	local compiled = grade.CompileCurve("0 0.05, 0.25 0.2, 0.5 0.55, 0.75 0.95, 1 1")

	for _, point in ipairs(compiled.points) do
		T(grade.EvaluateCurve(compiled, point[1]))["~"](point[2], 1e-9)
	end

	local previous = -1

	for i = 0, 1000 do
		local v = grade.EvaluateCurve(compiled, i / 1000)
		T(v >= previous - 1e-9)["=="](true)
		previous = v
	end

	T(grade.EvaluateCurve(compiled, 1.5))["~"](1.5, 1e-9)
	local flat = grade.CompileCurve("0 0, 0.4 0.5, 0.6 0.5, 1 1")

	for i = 0, 100 do
		local x = 0.4 + 0.2 * i / 100
		T(grade.EvaluateCurve(flat, x))["~"](0.5, 1e-9)
	end

	T(grade.CompileCurve(""))["=="](nil)
	T(pcall(grade.ParseCurve, "0.5 0, 0.5 1"))["=="](false)
	T(grade.ParseCurve(grade.FormatCurve{{0, 0.1}, {0.333333, 0.4}, {1, 1}})[2][1])["~"](0.3333, 1e-9)
end)

-- the reference's numbers are in percent, the steps' go from -1 to 1
local function get_config(p)
	local config = {}

	if p.curve then
		list.insert(
			config,
			{
				"curve",
				all = p.curve[1] or "",
				red = p.curve[2] or "",
				green = p.curve[3] or "",
				blue = p.curve[4] or "",
			}
		)
	end

	if p.brightness then list.insert(config, {"brightness", amount = p.brightness / 100}) end

	if p.contrast then
		list.insert(config, {"contrast", amount = p.contrast / 100, pivot = p.pivot or 0.5})
	end

	if p.saturation then list.insert(config, {"saturation", amount = p.saturation / 100}) end

	if p.warmth then list.insert(config, {"warmth", amount = p.warmth / 100}) end

	return config
end

T.Test3D("Graphics render3d grade steps change the tonemapped picture like the reference", function(draw)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/lighting/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
			import("goluwa/render3d/post/filters_pass.lua"),
		},
	}
	look.SetAutosave(false)
	local before = look.GetConfig()
	pvars.SetSession("r_test_chart", true)
	pvars.SetSession("r_dither", false)
	local ok, err = pcall(function()
		for _, p in ipairs{
			{brightness = 60},
			{contrast = -100},
			{contrast = 50, pivot = 0.3},
			{saturation = -100},
			{warmth = 100},
			{curve = {"0 0.05, 0.5 0.45, 1 0.9", "0 0, 0.5 0.6, 1 1", "", "0.1 0, 1 1"}},
			{brightness = 20, contrast = 30, saturation = -20, warmth = 15},
		} do
			look.Apply(get_config(p))
			draw()
			look.Wait()
			draw()
			draw()
			local picture = render3d.pipelines.blit_compute:GetFramebuffer():GetAttachment("color"):Download()
			local graded = look.GetOutputTexture():Download()

			for y = 3, picture.height - 1, 37 do
				for x = 3, picture.width - 1, 37 do
					local r, g, b = picture:GetPixelFloat(x, y)
					-- the picture reads back as light, compared as it is encoded for a display
					local expected = reference({r, g, b}, p)
					local got = {graded:GetPixelFloat(x, y)}

					for i = 1, 3 do
						T(linear_to_srgb(got[i]))["~"](linear_to_srgb(expected[i]), 0.02)
					end
				end
			end
		end
	end)
	pvars.SetSession("r_test_chart", false)
	pvars.SetSession("r_dither", true)
	look.Apply(before)
	look.SetAutosave(true)
	assert(ok, err)
end)

local INPUTS = [[
	float3 inputs[5] = float3[5](float3(0.5), float3(1.0, 0.0, 0.0), SRGBToLinear(float3(0.25)), float3(0.2), float3(2.0, 0.5, 0.5));
]]
local inputs = {
	{0.5, 0.5, 0.5},
	{1, 0, 0},
	{srgb_to_linear(0.25), srgb_to_linear(0.25), srgb_to_linear(0.25)},
	{0.2, 0.2, 0.2},
	{2, 0.5, 0.5},
}
local MATRIX = {{0.6, 0.3, 0.1}, {0.1, 0.8, 0.1}, {0.2, 0.2, 0.6}}
local OFFSET = {0, 0.02, 0}

local function mix_channels(v)
	local out = {}

	for i = 1, 3 do
		out[i] = MATRIX[i][1] * v[1] + MATRIX[i][2] * v[2] + MATRIX[i][3] * v[3] + OFFSET[i]
	end

	return out
end

local function sample_samples(samples, t)
	local f = clamp(t, 0, 1) * (#samples - 1)
	local i0 = math.floor(f)
	local i1 = math.min(i0 + 1, #samples - 1)
	return samples[i0 + 1] + (samples[i1 + 1] - samples[i0 + 1]) * (f - i0)
end

local function lut_reference(c, p)
	local encoded, v = {}, {}

	for i = 1, 3 do
		local x = linear_to_srgb(clamp(c[i], 0, 1))
		encoded[i] = x

		if p.space == "gamma24" then
			x = srgb_to_linear(x) ^ (1 / 2.4)
		elseif p.space == "linear" then
			x = srgb_to_linear(x)
		end

		v[i] = x
	end

	local out = p.map(v)
	local result = {}

	for i = 1, 3 do
		local y = clamp(out[i], 0, 1)

		if p.space == "gamma24" then
			y = linear_to_srgb(y ^ 2.4)
		elseif p.space == "linear" then
			y = linear_to_srgb(y)
		end

		result[i] = srgb_to_linear(clamp(encoded[i] + (y - encoded[i]) * (p.strength or 1), 0, 1))
	end

	return result
end

-- the table the test passes read
local table_in = {path = "", strength = 1, space = "srgb"}

local function set_lut(path, strength, space)
	table_in.path, table_in.strength, table_in.space = path, strength or 1, space or "srgb"
end

local function reset_lut()
	set_lut("")
end

local function write_block(block)
	grade.WriteLutBlock(block, table_in.path, table_in.strength, table_in.space)
	return block
end

local function get_texture(key)
	return function()
		local entry = grade.GetLut(table_in.path)
		return entry and entry[key]
	end
end

local lut_pass = {
	Name = "grade_lut_test",
	ComputePass = true,
	ColorFormat = {{"r32g32b32a32_sfloat", {"graded", "rgba"}}},
	FramebufferSize = {x = 5, y = 1},
	FramebufferCount = 1,
	LocalSize = {x = 8, y = 1, z = 1},
	StorageImages = {
		{
			Name = "out_graded",
			Format = "rgba32f",
			Access = "writeonly",
			Attachment = "graded",
			DstStage = "compute",
		},
	},
	SampledImages = {
		{Name = "lut3d_tex", GetTexture = get_texture("texture_3d")},
		{Name = "lut1d_tex", GetTexture = get_texture("texture_1d")},
	},
	UniformBuffers = {
		{
			Name = "grade_data",
			Block = {grade.lut_block},
			Write = function(self, block)
				return write_block(block)
			end,
		},
	},
}
local GLSL = compute_helpers.GetColorHelpersGLSL() .. grade.GetLutGLSL("grade_data", "lut3d_tex", "lut1d_tex") .. [[
	float3 apply_table(float3 c) {
		float3 x = LinearToSRGB(saturate(c));

		return SRGBToLinear(saturate(grade_data.lut_mode != 0 ? grade_lut(x) : x));
	}
]]
lut_pass.Shader = GLSL .. [[
	void main() {
		int x = int(thread_id.x);
		]] .. INPUTS .. [[

		if (x < 5) out_graded[int2(x, 0)] = float4(apply_table(inputs[x]), 1.0);
	}
]]

local function cube_text(header, size, map)
	local rows = {}

	for blue = 0, size - 1 do
		for green = 0, size - 1 do
			for red = 0, size - 1 do
				local out = map{red / (size - 1), green / (size - 1), blue / (size - 1)}
				rows[#rows + 1] = string.format("%.9f %.9f %.9f", out[1], out[2], out[3])
			end
		end
	end

	return header .. table.concat(rows, "\n") .. "\n"
end

local function write_temp(text)
	local path = os.tmpname() .. ".cube"
	assert(fs.write_file(path, text))
	return path
end

local function run_lut(draw)
	draw()
	local downloaded = render3d.pipelines.grade_lut_test:GetFramebuffer(1):GetAttachment(1):Download()
	local texels = {}

	for x = 0, 4 do
		texels[x] = {downloaded:GetPixelFloat(x, 0)}
	end

	return texels
end

T.Test("Graphics render3d grade a look up table is on only when it is loaded", function()
	local block = {}
	reset_lut()
	T(write_block(block).lut_mode)["=="](0)
	local path = write_temp(cube_text("LUT_3D_SIZE 2\n", 2, mix_channels))
	set_lut(path)
	T(write_block(block).lut_mode)["=="](1)
	T(block.lut_size_3d)["=="](2)
	T(block.lut_size_1d)["=="](0)
	set_lut(path, 1, "linear")
	T(write_block(block).lut_mode)["=="](1 + 2 * 4)
	set_lut("/no/such/lut.cube")
	T(write_block(block).lut_mode)["=="](0)
	reset_lut()
	os.remove(path)
end)

T.Test3D("Graphics render3d grade shader applies a look up table like the reference", function(draw)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			RenderPass.New{Name = "test", Pipelines = {lut_pass}},
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}
	reset_lut()
	local paths = {}
	local ok, err = pcall(function()
		local function check(name, p, expected_text)
			local path = write_temp(expected_text)
			paths[#paths + 1] = path
			set_lut(path, p.strength, p.space)
			local texels = run_lut(draw)

			for x = 0, 4 do
				local expected = lut_reference(inputs[x + 1], p)

				for i = 1, 3 do
					T(texels[x][i], name .. " input " .. x .. " channel " .. i)["~"](expected[i], 5e-4)
				end
			end
		end

		local text3d = cube_text("LUT_3D_SIZE 2\n", 2, mix_channels)
		check("3d table", {map = mix_channels}, text3d)
		check("strength", {map = mix_channels, strength = 0.4}, text3d)
		check("gamma 2.4", {map = mix_channels, space = "gamma24"}, text3d)
		check("linear", {map = mix_channels, space = "linear"}, text3d)
		local squares = {0, 0.25, 1}
		local rows_1d = {}

		for _, value in ipairs(squares) do
			rows_1d[#rows_1d + 1] = string.format("%.9f %.9f %.9f", value, value, value)
		end

		check(
			"1d table",
			{
				map = function(v)
					return {
						sample_samples(squares, v[1]),
						sample_samples(squares, v[2]),
						sample_samples(squares, v[3]),
					}
				end,
			},
			"LUT_1D_SIZE 3\nLUT_1D_INPUT_RANGE 0.0 1.0\n" .. table.concat(rows_1d, "\n") .. "\n"
		)
		check(
			"1d table in front of a 3d table",
			{
				map = function(v)
					return {v[1] / 2, v[2] / 2, v[3] / 2}
				end,
			},
			"LUT_1D_SIZE 2\nLUT_1D_INPUT_RANGE 0.0 2.0\nLUT_3D_SIZE 2\n0 0 0\n1 1 1\n" .. cube_text("", 2, function(v)
					return v
				end)
		)
	end)
	reset_lut()

	for _, path in ipairs(paths) do
		os.remove(path)
	end

	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}

	if not ok then error(err, 0) end
end)

local function chromaticity_matrix(r, g, b, w)
	local function column(p)
		return {p[1] / p[2], 1, (1 - p[1] - p[2]) / p[2]}
	end

	local primaries = {column(r), column(g), column(b)}
	local white = column(w)

	local function det(m)
		return m[1][1] * (
				m[2][2] * m[3][3] - m[2][3] * m[3][2]
			) - m[1][2] * (
				m[2][1] * m[3][3] - m[2][3] * m[3][1]
			) + m[1][3] * (
				m[2][1] * m[3][2] - m[2][2] * m[3][1]
			)
	end

	local m = {
		{primaries[1][1], primaries[2][1], primaries[3][1]},
		{primaries[1][2], primaries[2][2], primaries[3][2]},
		{primaries[1][3], primaries[2][3], primaries[3][3]},
	}
	local d = det(m)
	local scale = {}

	for i = 1, 3 do
		local mi = {
			{m[1][1], m[1][2], m[1][3]},
			{m[2][1], m[2][2], m[2][3]},
			{m[3][1], m[3][2], m[3][3]},
		}

		for row = 1, 3 do
			mi[row][i] = white[row]
		end

		scale[i] = det(mi) / d
	end

	local out = {}

	for row = 1, 3 do
		out[row] = {m[row][1] * scale[1], m[row][2] * scale[2], m[row][3] * scale[3]}
	end

	return out
end

local function invert(m)
	local a, b, c, d, e, f, g, h, i = m[1][1], m[1][2], m[1][3], m[2][1], m[2][2], m[2][3], m[3][1], m[3][2], m[3][3]
	local det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
	return {
		{
			(
				e * i - f * h
			) / det,
			(
				c * h - b * i
			) / det,
			(
				b * f - c * e
			) / det,
		},
		{
			(
				f * g - d * i
			) / det,
			(
				a * i - c * g
			) / det,
			(
				c * d - a * f
			) / det,
		},
		{
			(
				d * h - e * g
			) / det,
			(
				b * g - a * h
			) / det,
			(
				a * e - b * d
			) / det,
		},
	}
end

local function multiply(a, b)
	local out = {}

	for i = 1, 3 do
		out[i] = {}

		for j = 1, 3 do
			out[i][j] = a[i][1] * b[1][j] + a[i][2] * b[2][j] + a[i][3] * b[3][j]
		end
	end

	return out
end

local WHITE = {0.3127, 0.3290}
local REC709 = chromaticity_matrix({0.64, 0.33}, {0.30, 0.60}, {0.15, 0.06}, WHITE)
local FROM_REC709 = {
	[5] = multiply(
		invert(chromaticity_matrix({0.766, 0.275}, {0.225, 0.800}, {0.089, -0.087}, WHITE)),
		REC709
	),
	[6] = multiply(
		invert(chromaticity_matrix({0.6840, 0.3130}, {0.2210, 0.8480}, {0.0861, -0.1020}, WHITE)),
		REC709
	),
}

local function slog3(x)
	if x >= 0.01125 then
		return (420 + math.log10((x + 0.01) / 0.19) * 261.5) / 1023
	end

	return (x * (171.2102946929 - 95) / 0.01125 + 95) / 1023
end

local function logc(x)
	if x > 0.010591 then
		return 0.247190 * math.log10(5.555556 * x + 0.052272) + 0.385537
	end

	return 5.367655 * x + 0.092809
end

local function cineon(x)
	local offset = 10 ^ ((95 - 685) * 0.002 / 0.6)
	return (685 + 300 * math.log10(math.max(x * (1 - offset) + offset, 1e-6))) / 1023
end

local function encode_reference(c, kind)
	local out = {}

	if kind == 7 then
		for i = 1, 3 do
			out[i] = cineon(math.max(c[i], 0))
		end

		return out
	end

	local m = FROM_REC709[kind]

	for i = 1, 3 do
		local v = m[i][1] * math.max(c[1], 0) + m[i][2] * math.max(c[2], 0) + m[i][3] * math.max(c[3], 0)
		out[i] = (kind == 5 and slog3 or logc)(v)
	end

	return out
end

local function log_test_pass(name, width, height, body)
	local pass = table.copy(lut_pass)
	pass.Name = name
	pass.FramebufferSize = {x = width, y = height}
	pass.Shader = GLSL .. [[
		void main() {
			int x = int(thread_id.x);
			int y = int(thread_id.y);
			]] .. INPUTS .. body .. [[
		}
	]]
	return pass
end

local encoder_pass = log_test_pass(
	"grade_encoder_test",
	15,
	1,
	[[
	if (x < 15) out_graded[int2(x, 0)] = float4(log_encode(inputs[x % 5], 5 + x / 5), 1.0);
]]
)

local function log_mode_pass(kind)
	return log_test_pass(
		"grade_log_mode_test",
		5,
		2,
		string.format(
			[[
		if (x < 5 && y == 0) {
			float3 encoded = saturate(log_encode(inputs[x], %d));
			float3 plain = saturate(tonemap(inputs[x], 4));
			float3 shown = grade_data.lut_mode != 0 ? grade_lut_log(encoded, LinearToSRGB(plain)) : encoded;
			out_graded[int2(x, 0)] = float4(SRGBToLinear(saturate(shown)), 1.0);
		}
		if (x < 5 && y == 1) out_graded[int2(x, 1)] = float4(saturate(tonemap(inputs[x], 4)), 1.0);
	]],
		kind
		)
	)
end

local function download_texels(pipeline_name, width, height)
	local downloaded = render3d.pipelines[pipeline_name]:GetFramebuffer(1):GetAttachment(1):Download()
	local texels = {}

	for y = 0, height - 1 do
		texels[y] = {}

		for x = 0, width - 1 do
			texels[y][x] = {downloaded:GetPixelFloat(x, y)}
		end
	end

	return texels
end

T.Test3D("Graphics render3d grade log encoders match the camera curves and gamuts", function(draw)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			RenderPass.New{Name = "test", Pipelines = {encoder_pass}},
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}
	local ok, err = pcall(function()
		draw()
		local texels = download_texels("grade_encoder_test", 15, 1)

		for x = 0, 14 do
			local kind = 5 + math.floor(x / 5)
			local expected = encode_reference(inputs[x % 5 + 1], kind)

			for i = 1, 3 do
				T(texels[0][x][i], "encoder " .. kind .. " input " .. x % 5 .. " channel " .. i)["~"](expected[i], 1e-4)
			end
		end

		T(slog3(0.18))["~"](420 / 1023, 1e-6)
		T(logc(0.18))["~"](0.391, 1e-3)
		T(cineon(1))["~"](685 / 1023, 1e-9)
		T(cineon(13.5216945686))["~"](1, 1e-9)
		T(cineon(-0.0056508194))["~"](0, 1e-9)
		T(texels[0][0][1])["~"](slog3(0.5), 1e-3)
	end)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}

	if not ok then error(err, 0) end
end)

T.Test3D("Graphics render3d grade log mode feeds the encoded scene to the table and writes its output", function(draw)
	local ok, err = pcall(function()
		local paths = {}
		local text3d = cube_text("LUT_3D_SIZE 2\n", 2, mix_channels)

		for _, kind in ipairs{5, 6, 7} do
			render3d.Initialize{
				passes = {
					import("goluwa/render3d/gbuffer/pass.lua"),
					RenderPass.New{Name = "test", Pipelines = {log_mode_pass(kind)}},
					import("goluwa/render3d/post/blit_pass.lua"),
				},
			}
			reset_lut()
			draw()
			local texels = download_texels("grade_log_mode_test", 5, 2)

			for x = 0, 4 do
				local encoded = encode_reference(inputs[x + 1], kind)

				for i = 1, 3 do
					T(
						texels[0][x][i],
						"no table shows the raw log kind " .. kind .. " input " .. x .. " channel " .. i
					)["~"](srgb_to_linear(clamp(encoded[i], 0, 1)), 5e-4)
				end
			end

			local path = write_temp(text3d)
			paths[#paths + 1] = path

			for _, space in ipairs{"srgb", "gamma24", "linear"} do
				set_lut(path, 1, space)
				draw()
				texels = download_texels("grade_log_mode_test", 5, 2)

				for x = 0, 4 do
					local encoded = encode_reference(inputs[x + 1], kind)

					for i = 1, 3 do
						encoded[i] = clamp(encoded[i], 0, 1)
					end

					local out = mix_channels(encoded)

					for i = 1, 3 do
						local y = clamp(out[i], 0, 1)

						if space == "gamma24" then
							y = linear_to_srgb(y ^ 2.4)
						elseif space == "linear" then
							y = linear_to_srgb(y)
						end

						T(texels[0][x][i], "kind " .. kind .. " " .. space .. " input " .. x .. " channel " .. i)["~"](srgb_to_linear(y), 5e-4)
					end
				end
			end

			set_lut(path, 0)
			draw()
			texels = download_texels("grade_log_mode_test", 5, 2)

			for x = 0, 4 do
				for i = 1, 3 do
					T(texels[0][x][i], "strength 0 is the neutral image")["~"](texels[1][x][i], 1e-5)
				end
			end
		end

		reset_lut()

		for _, path in ipairs(paths) do
			os.remove(path)
		end
	end)
	reset_lut()
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}

	if not ok then error(err, 0) end
end)

local function bend(v)
	local t = 0.2 * (v[1] - v[2]) * (v[2] - v[3])
	return {v[1] + t, v[2], v[3] - t}
end

local function interpolate(map, size, v, tetrahedral)
	local n = size - 1
	local i0, w = {}, {}

	for i = 1, 3 do
		local f = clamp(v[i], 0, 1) * n
		i0[i] = math.floor(f)
		w[i] = f - i0[i]
	end

	local function corner(dr, dg, db)
		return map{
			math.min(i0[1] + dr, n) / n,
			math.min(i0[2] + dg, n) / n,
			math.min(i0[3] + db, n) / n,
		}
	end

	local c = {}

	for dr = 0, 1 do
		for dg = 0, 1 do
			for db = 0, 1 do
				c[dr .. dg .. db] = corner(dr, dg, db)
			end
		end
	end

	local out = {}
	local r, g, b = w[1], w[2], w[3]

	for i = 1, 3 do
		local function at(key)
			return c[key][i]
		end

		if tetrahedral then
			if r > g then
				if g > b then
					out[i] = at("000") + (
							at("100") - at("000")
						) * r + (
							at("110") - at("100")
						) * g + (
							at("111") - at("110")
						) * b
				elseif r > b then
					out[i] = at("000") + (
							at("100") - at("000")
						) * r + (
							at("101") - at("100")
						) * b + (
							at("111") - at("101")
						) * g
				else
					out[i] = at("000") + (
							at("001") - at("000")
						) * b + (
							at("101") - at("001")
						) * r + (
							at("111") - at("101")
						) * g
				end
			elseif r > b then
				out[i] = at("000") + (
						at("010") - at("000")
					) * g + (
						at("110") - at("010")
					) * r + (
						at("111") - at("110")
					) * b
			elseif g > b then
				out[i] = at("000") + (
						at("010") - at("000")
					) * g + (
						at("011") - at("010")
					) * b + (
						at("111") - at("011")
					) * r
			else
				out[i] = at("000") + (
						at("001") - at("000")
					) * b + (
						at("011") - at("001")
					) * g + (
						at("111") - at("011")
					) * r
			end
		else
			local function lerp(a, d, t)
				return a + (d - a) * t
			end

			out[i] = lerp(
				lerp(lerp(at("000"), at("100"), r), lerp(at("010"), at("110"), r), g),
				lerp(lerp(at("001"), at("101"), r), lerp(at("011"), at("111"), r), g),
				b
			)
		end
	end

	return out
end

local TETRA_COLORS = {
	{0.80, 0.55, 0.20},
	{0.85, 0.20, 0.55},
	{0.55, 0.20, 0.85},
	{0.55, 0.85, 0.20},
	{0.20, 0.85, 0.55},
	{0.20, 0.55, 0.85},
	{0.25, 0.25, 0.25},
	{0.60, 0.60, 0.60},
}
local tetra_pass = table.copy(lut_pass)
tetra_pass.Name = "grade_tetra_test"
tetra_pass.FramebufferSize = {x = #TETRA_COLORS, y = 1}
tetra_pass.Shader = GLSL .. (
		function()
			local colors = {}

			for i, c in ipairs(TETRA_COLORS) do
				colors[i] = string.format("float3(%.9f, %.9f, %.9f)", c[1], c[2], c[3])
			end

			return string.format(
				[[
	void main() {
		int x = int(thread_id.x);
		float3 colors[%d] = float3[%d](%s);

		if (x < %d) out_graded[int2(x, 0)] = float4(apply_table(SRGBToLinear(colors[x])), 1.0);
	}
]],
				#TETRA_COLORS,
				#TETRA_COLORS,
				table.concat(colors, ", "),
				#TETRA_COLORS
			)
		end
	)()

T.Test3D("Graphics render3d grade look up table is interpolated tetrahedrally and keeps greys neutral", function(draw)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			RenderPass.New{Name = "test", Pipelines = {tetra_pass}},
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}
	local path = write_temp(cube_text("LUT_3D_SIZE 3\n", 3, bend))
	local ok, err = pcall(function()
		set_lut(path)
		draw()
		local downloaded = render3d.pipelines.grade_tetra_test:GetFramebuffer(1):GetAttachment(1):Download()
		local differs = false

		for x, color in ipairs(TETRA_COLORS) do
			local expected = interpolate(bend, 3, color, true)
			local trilinear = interpolate(bend, 3, color, false)
			local got = {downloaded:GetPixelFloat(x - 1, 0)}

			for i = 1, 3 do
				T(linear_to_srgb(got[i]), "color " .. x .. " channel " .. i)["~"](clamp(expected[i], 0, 1), 5e-4)

				if math.abs(expected[i] - trilinear[i]) > 2e-3 then differs = true end
			end

			if color[1] == color[2] and color[2] == color[3] then
				T(got[1], "grey " .. x .. " r against g")["~"](got[2], 1e-5)
				T(got[2], "grey " .. x .. " g against b")["~"](got[3], 1e-5)
				T(math.abs(trilinear[1] - trilinear[3]) > 1e-3, "trilinear tints grey " .. x)["=="](true)
			end
		end

		T(differs)["=="](true)
	end)
	reset_lut()
	os.remove(path)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}

	if not ok then error(err, 0) end
end)
