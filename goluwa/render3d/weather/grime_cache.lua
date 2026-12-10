local instances = import("goluwa/render3d/scene/instances.lua")
local pvars = import("goluwa/cli/pvars.lua")
local surface_cache = import("goluwa/render3d/surfaces/surface_cache.lua")
local grime_cache = {}
pvars.StartGroup("Rendering", "Grime", {store = false, prefix = "grime_"})
grime_cache.debug = pvars.Setup2{
	key = "grime_cache_debug",
	default = false,
	help = "show what the surface cache holds for grime instead of the surface: red cavity, green ledge, blue shelter, white convex edges, magenta where nothing is cached yet",
}
grime_cache.age = pvars.Setup2{
	key = "grime_age",
	default = -1,
	help = "every object's weathering age at once (0 new to 1 old), for looking at grime; below 0 each object keeps its own",
}
pvars.EndGroup()
grime_cache.block = {
	{"grime_debug", "int"},
	{"grime_age", "float"},
	{"grime_detail_tex", "int"},
	{"grime_slope_tex", "int"},
	{"grime_grain_slope_tex", "int"},
	{"grime_noise_tex", "int"},
}
local RAYS = 10
local LEDGE_RAYS = 5
local SKY_RAYS = 8

local function vec3_list(list)
	local out = {}

	for i, v in ipairs(list) do
		out[i] = ("float3(%.8f, %.8f, %.8f)"):format(v[1], v[2], v[3])
	end

	return table.concat(out, ", ")
end

local function hemisphere(count, up_axis)
	local out = {}

	for i = 0, count - 1 do
		local u = (i + 0.5) / count
		local r, phi = math.sqrt(u), i * 2.39996323
		local a, b, c = r * math.cos(phi), r * math.sin(phi), math.sqrt(1 - u)
		out[#out + 1] = up_axis == "y" and {a, c, b} or {a, b, c}
	end

	return out
end

local ledge = {{0, 1, 0}}

for i = 0, LEDGE_RAYS - 2 do
	local angle = i / (LEDGE_RAYS - 1) * math.pi * 2
	local x, z = math.cos(angle) * 0.2, math.sin(angle) * 0.2
	local l = math.sqrt(x * x + 1 + z * z)
	ledge[#ledge + 1] = {x / l, 1 / l, z / l}
end

local last_serial
local last_age
-- where grime goes, a word of the surface cache: cavity, convexity, how close a ledge is above and how much of the sky
-- is blocked, each weighted by how long what the rays hit has stood there, so grime only gathers against things that
-- have been in place a while
local WORD = surface_cache.AddChannel{
	name = "grime",
	glsl = [[
		static const float3 CAVITY[]] .. RAYS .. [[] = float3[]] .. RAYS .. [[](]] .. vec3_list(hemisphere(RAYS, "z")) .. [[);
		static const float3 LEDGE[]] .. LEDGE_RAYS .. [[] = float3[]] .. LEDGE_RAYS .. [[](]] .. vec3_list(ledge) .. [[);
		static const float3 SKY[]] .. SKY_RAYS .. [[] = float3[]] .. SKY_RAYS .. [[](]] .. vec3_list(hemisphere(SKY_RAYS, "y")) .. [[);
	]],
	fill = [[
// enclosed within a hand's width and within half a meter, so both a joint and a corner of a room count
float near_occlusion = 0.0;
float far_occlusion = 0.0;

for (int k = 0; k < ]] .. RAYS .. [[; k++) {
	float t = trace(origin, t1 * CAVITY[k].x + t2 * CAVITY[k].y + n * CAVITY[k].z, 0.35);
	near_occlusion += (1.0 - min(t, 0.12) / 0.12) * hit_age;
	far_occlusion += (1.0 - t / 0.35) * hit_age;
}

float cavity = min(max(near_occlusion, far_occlusion) / float(]] .. RAYS .. [[) * 2.0, 1.0);
float ledge = 0.0;

for (int k = 0; k < ]] .. LEDGE_RAYS .. [[; k++) {
	float3 dir = normalize(LEDGE[k] - n * dot(LEDGE[k], n) + n * 0.15);
	ledge = max(ledge, (1.0 - trace(origin, dir, 3.0) / 3.0) * hit_age);
}

float open = 0.0;
float counted = 0.0;

for (int k = 0; k < ]] .. SKY_RAYS .. [[; k++) {
	if (dot(SKY[k], n) > 0.0) {
		counted += 1.0;
		open += trace(origin, SKY[k], 8.0) >= 8.0 ? 1.0 : 0.0;
	}
}

float shelter = counted > 0.0 ? 1.0 - open / counted : 1.0;
// a convex edge: beside the point, along the surface, the surface falls away under where it would continue
float convex = 0.0;

if (found < cs * 2.0) {
	float d = cs * 1.5;
	float misses = 0.0;

	for (int k = 0; k < 8; k++) {
		float angle = float(k) * 0.7853982;
		float3 beside = origin + n * d + (t1 * cos(angle) + t2 * sin(angle)) * d;
		misses += trace(beside, -n, d * 2.0) >= d * 2.0 ? 1.0 : 0.0;
	}

	convex = clamp(misses / 8.0 * 2.5, 0.0, 1.0);
}
values[$FIRST] = packUnorm4x8(float4(cavity, convex, ledge, shelter));
	]],
	changed = function()
		local age = grime_cache.age:Get()
		surface_cache.hit_age_override = age

		if last_serial == instances.weathering_serial and last_age == age then
			return false
		end

		last_serial = instances.weathering_serial
		last_age = age
		return true
	end,
}

-- cavity (x), convexity (y), how close a ledge is above (z) and how much of the sky is blocked (w) at a surface point
-- from the surface cache, which sets ground_y (surface_cache_sample)
function grime_cache.GetGLSL()
	return [[
		float4 grime_cache_sample(float3 P, float3 N, float3 camera, inout float ground_y) {
			float4 values[SURFACE_CACHE_WORDS];
			surface_cache_sample(P, N, camera, ground_y, values);
			return values[]] .. WORD .. [[];
		}
	]]
end

function grime_cache.WriteBlock(block)
	block.grime_age = grime_cache.age:Get()
	block.grime_debug = grime_cache.debug:Get() and 1 or 0
	return block
end

return grime_cache
