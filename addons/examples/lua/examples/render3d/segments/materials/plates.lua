local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local gallery = import("lua/examples/gallery.lua")
local SPACING = 2.4
local shared = [[
	#define TEXELS 1024.0

	float hash12(float2 p) {
		float3 p3 = frac(float3(p.xyx) * 0.1031);
		p3 += dot(p3, p3.yzx + 33.33);
		return frac((p3.x + p3.y) * p3.z);
	}

	float2 hash22(float2 p) {
		float3 p3 = frac(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
		p3 += dot(p3, p3.yzx + 33.33);
		return frac((p3.xx + p3.yz) * p3.zy);
	}

	float noise(float2 p, float2 period) {
		float2 i = floor(p);
		float2 f = frac(p);
		float2 u = f * f * (3.0 - 2.0 * f);
		return lerp(
			lerp(hash12(floored_mod(i, period)), hash12(floored_mod(i + float2(1.0, 0.0), period)), u.x),
			lerp(hash12(floored_mod(i + float2(0.0, 1.0), period)), hash12(floored_mod(i + float2(1.0, 1.0), period)), u.x),
			u.y
		);
	}

	float fbm(float2 uv, float period, int octaves) {
		float sum = 0.0;
		float amplitude = 0.5;

		for (int i = 0; i < octaves; i++) {
			sum += noise(uv * period, float2(period)) * amplitude;
			period *= 2.0;
			amplitude *= 0.5;
		}

		return sum / (1.0 - amplitude * 2.0);
	}

	float dimples(float2 uv, float scale) {
		float2 p = uv * scale;
		float2 i = floor(p);
		float2 f = frac(p);
		float d = 1e9;

		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				float2 o = float2(x, y);
				float2 r = o + hash22(floored_mod(i + o, scale)) * 0.8 + 0.1 - f;
				d = min(d, dot(r, r));
			}
		}

		return d;
	}

	float dirt(float2 uv) {
		return smoothstep(0.52, 0.6, fbm(uv, 4.0, 5));
	}

	float bumpy_height(float2 uv) {
		return dimples(uv, 12.0) * 0.6 + fbm(uv, 48.0, 4) * 0.25 + fbm(uv, 6.0, 3) * 0.4;
	}
]]
local normal = [[
	float2 e = float2(1.0 / TEXELS, 0.0);
	float h = bumpy_height(uv);
	float hu = bumpy_height(uv + e.xy);
	float hv = bumpy_height(uv + e.yx);
	return float4(normalize(float3((h - hu) * 14.0, (h - hv) * 14.0, 1.0)) * 0.5 + 0.5, 1.0);
]]
local gradient_roughness = "return float4(uv.x);"

local function plate_material(config)
	config.Shared = shared
	config.Color = config.Color or Color(0.9, 0.9, 0.92, 1)
	config.Metallic = config.Metallic or 1
	return Material.FromConfig(config)
end

local plates = {
	{name = "clear", config = {Roughness = 0}},
	{name = "rough_0_5", config = {Roughness = 0.5}},
	{name = "normal_clear", config = {Roughness = 0, Normal = normal}},
	{name = "normal_rough_0_5", config = {Roughness = 0.5, Normal = normal}},
	{
		name = "normal_varying",
		config = {Roughness = gradient_roughness, Normal = normal},
	},
	{name = "varying", config = {Roughness = gradient_roughness}},
	{
		name = "dirty",
		config = {
			Color = "return float4(lerp(float3(0.9, 0.9, 0.92), float3(0.25, 0.18, 0.12), dirt(uv)), 1.0);",
			Roughness = "return float4(lerp(0.05, 0.9, dirt(uv)));",
			Metallic = "return float4(1.0 - dirt(uv));",
		},
	},
}
local ball_colors = {
	Color(1, 0.1, 0.05, 1),
	Color(0.95, 0.85, 0.1, 1),
	Color(0.1, 0.8, 0.2, 1),
	Color(0.05, 0.4, 1, 1),
	Color(0.6, 0.15, 1, 1),
	Color(1, 0.1, 0.6, 1),
}
return {
	title = "Reflection plates",
	lines = {
		"tilted metal plates: clear, rough, bumpy, roughness gradients and dirt",
		"coloured balls and a black mat in front give them something to reflect",
	},
	size = Vec3(20, 3, 8),
	center = Vec3(0, 0, 1.5),
	build = function(seg)
		seg:Box(
			"floor",
			Vec3(0, -0.09, 1.5),
			Vec3(20, 0.2, 8),
			Material.FromConfig{
				Color = [[
					float2 cell = floor(uv * 40.0);
					float checker = floored_mod(cell.x + cell.y, 2.0);
					return float4(float3(lerp(0.05, 0.4, checker)), 1.0);
				]],
				Roughness = 0.7,
				Metallic = 0,
			}
		)

		for index, plate in ipairs(plates) do
			seg:Box(
				"plate_" .. plate.name,
				Vec3((index - (#plates + 1) / 2) * SPACING, 1.3, 0),
				Vec3(2, 2, 0.06),
				plate_material(plate.config),
				QuatDeg3(22, 0, 0)
			)
		end

		seg:Box(
			"dark_mat",
			Vec3((6.5 - (#plates + 1) / 2) * SPACING, 0.015, 2.5),
			Vec3(SPACING * 2, 0.01, 4.5),
			gallery.Material(Color(0.02, 0.02, 0.02, 1), 0.9)
		)

		for index, color in ipairs(ball_colors) do
			seg:Sphere(
				"ball_" .. index,
				Vec3((index - (#ball_colors + 1) / 2) * SPACING, 0.5, 2.2),
				0.5,
				gallery.Material(color, 0.5)
			)
		end
	end,
}
