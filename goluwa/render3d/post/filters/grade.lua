-- color grading. On HDR outputs what is brighter than white goes past the controls unchanged
local filters = import("goluwa/render3d/post/filters.lua")
local grade = import("goluwa/render3d/post/grade.lua")
-- grade_pixel changes the display signal up to white
local HDR = [[
	float3 filter_pixel(float2 uv) {
		float3 light = SRGBToLinear(read_input(uv));
		float3 sdr = min(light, float3(1.0));
		float3 graded = SRGBToLinear(saturate(grade_pixel(LinearToSRGB(sdr))));

		return LinearToSRGB(graded + (light - sdr));
	}
]]

local function control(name, label, help, params, code)
	filters.Register{
		Name = name,
		Label = label,
		Category = "Grade",
		Help = help,
		Extended = true,
		Params = params,
		Passes = {
			{
				Name = "grade",
				Shader = "float3 grade_pixel(float3 x) {" .. code .. "}\n" .. HDR,
			},
		},
	}
end

local function amount(help)
	return {{key = "amount", default = 0, min = -1, max = 1, help = help}}
end

control(
	"saturation",
	"Saturation",
	"colorfulness",
	amount("-1 is grey, 1 twice the color"),
	[[ return lerp(float3(dot(x, float3(0.2126, 0.7152, 0.0722))), x, 1.0 + params.amount); ]]
)
-- the curve step's sliders, which do nothing at 0
local SLIDERS = [[
	float3 grade_pixel(float3 x) {
		x = pow(x, float3(exp2(-0.8 * params.brightness)));

		if (params.contrast != 0.0) {
			float to_pivot = -1.0 / log2(params.pivot);
			float p = exp2(0.75 * params.contrast);
			float3 t = pow(x, float3(to_pivot));
			float3 a = pow(t, float3(p));
			float3 b = pow(1.0 - t, float3(p));
			x = pow(a / (a + b), float3(1.0 / to_pivot));
		}

		return x * float3(1.0 + 0.15 * params.warmth, 1.0, 1.0 - 0.15 * params.warmth);
	}
]]
local CURVE_HELP = "points as \"x y, x y, ...\" in display values where 1 is white, empty is no change"
filters.Register{
	Name = "curve",
	Label = "Tone curve",
	Category = "Grade",
	Help = "tone curves over all channels and each of them, with sliders applied on top",
	Extended = true,
	Params = {
		{
			key = "brightness",
			default = 0,
			min = -1,
			max = 1,
			help = "brightens or darkens the midtones, black and white stay",
		},
		{
			key = "contrast",
			default = 0,
			min = -1,
			max = 1,
			help = "an S curve around the pivot, below 0 it flattens",
		},
		{
			key = "pivot",
			default = 0.5,
			min = 0.01,
			max = 0.99,
			help = "the display value contrast leaves where it is",
		},
		{
			key = "warmth",
			default = 0,
			min = -1,
			max = 1,
			help = "above 0 orange, below 0 blue",
		},
		{key = "all", default = "", help = CURVE_HELP},
		{key = "red", default = "", help = CURVE_HELP},
		{key = "green", default = "", help = CURVE_HELP},
		{key = "blue", default = "", help = CURVE_HELP},
	},
	Textures = {
		{
			Name = "curve",
			Get = function(params, state)
				return grade.GetCurveTexture(state, params.all, params.red, params.green, params.blue)
			end,
		},
	},
	Passes = {
		{
			Name = "curve",
			Shader = SLIDERS .. (
					[[
				float3 curved(float2 uv) {
					float3 x = read_input(uv);

					if (filter_data.curve_tex < 0) return x;

					float3 f = clamp(x / %f, 0.0, 1.0) * float(%d);
					int3 i0 = int3(floor(f));
					int3 i1 = min(i0 + 1, int3(%d));
					float3 w = f - float3(i0);
										return float3(
						lerp(fetch_texel(TEXTURE(filter_data.curve_tex), int2(i0.x, 0), 0).r, fetch_texel(TEXTURE(filter_data.curve_tex), int2(i1.x, 0), 0).r, w.x),
						lerp(fetch_texel(TEXTURE(filter_data.curve_tex), int2(i0.y, 0), 0).g, fetch_texel(TEXTURE(filter_data.curve_tex), int2(i1.y, 0), 0).g, w.y),
						lerp(fetch_texel(TEXTURE(filter_data.curve_tex), int2(i0.z, 0), 0).b, fetch_texel(TEXTURE(filter_data.curve_tex), int2(i1.z, 0), 0).b, w.z)
					) + max(x - %f, 0.0);
				}
			]]
				):format(grade.CURVE_RANGE, grade.CURVE_SIZE - 1, grade.CURVE_SIZE - 1, grade.CURVE_RANGE) .. [[
				float3 filter_pixel(float2 uv) {
					float3 x = curved(uv);

					if (params.brightness == 0.0 && params.contrast == 0.0 && params.warmth == 0.0) return x;

					float3 light = SRGBToLinear(x);
					float3 sdr = min(light, float3(1.0));
					float3 graded = SRGBToLinear(saturate(grade_pixel(LinearToSRGB(sdr))));

					return LinearToSRGB(graded + (light - sdr));
				}
			]],
		},
	},
}
filters.Register{
	Name = "lut",
	Label = "Look up table",
	Category = "Grade",
	Help = "a .cube, .dat or strip .png table, from any luts/ folder",
	Extended = true,
	Params = {
		{key = "file", default = "", help = "path of the table"},
		{
			key = "strength",
			default = 1,
			min = 0,
			max = 1,
			help = "how much of it is applied",
		},
		{
			key = "space",
			default = "srgb",
			enums = {"srgb", "gamma24", "linear"},
			help = "the encoding the table reads and writes",
		},
	},
	Textures = {
		{
			Name = "lut3d",
			Get = function(params)
				local entry = grade.GetLut(params.file)
				return entry and entry.texture_3d
			end,
		},
		{
			Name = "lut1d",
			Get = function(params)
				local entry = grade.GetLut(params.file)
				return entry and entry.texture_1d
			end,
		},
	},
	Block = grade.lut_block,
	Write = function(block, params)
		grade.WriteLutBlock(block, params.file, params.strength, params.space)
	end,
	Passes = {
		{
			Name = "table",
			Shader = grade.GetLutGLSL("filter_data", "TEXTURE(filter_data.lut3d_tex)", "TEXTURE(filter_data.lut1d_tex)") .. [[
				float3 grade_pixel(float3 x) {
					return filter_data.lut_mode != 0 ? grade_lut(x) : x;
				}
			]] .. HDR,
		},
	},
}
