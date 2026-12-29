local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local surface_programs = {}
surface_programs.TEXTURE_SLOTS = 8
surface_programs.programs = surface_programs.programs or {}
surface_programs.by_key = surface_programs.by_key or {}

-- source defines `void SP_MAIN(vec2 uv, inout SurfaceProgramResult r)`; it reads its params with sp_param(i),
-- its textures with TEXTURE(sp_texture(i)) and uv sets with sp_uv(uv, k).
-- each program is drawn by its own lean gbuffer pipeline variant (the program slots in scene/draw.lua). A layered one
-- keeps the surface features of its material (clearcoat, subsurface...) on top of what it writes, with another it is
-- not used when its material has any. What it writes to clearcoat and subsurface scales those of the material, occlusion is
-- added to that of the surface (features/occlusion.lua), and eye, eye_axis and eye_place are those of features/eye.lua
function surface_programs.Register(key, source, name, layered)
	local id = surface_programs.by_key[key]

	if id then return id end

	id = #surface_programs.programs + 1
	surface_programs.programs[id] = {key = key, source = source, name = name or tostring(id), layered = layered}
	surface_programs.by_key[key] = id
	return id
end

function surface_programs.Get(id)
	return surface_programs.programs[id]
end

function surface_programs.CreateParams(values)
	local count = math.max(#values, 1)
	local buffer = render.CreateBuffer{
		byte_size = count * 16,
		buffer_usage = {"storage_buffer", "shader_device_address"},
		memory_property = {"host_visible", "host_coherent"},
		label = "surface program params",
	}
	local floats = ffi.cast("float *", buffer:Map())

	for i, v in ipairs(values) do
		for c = 1, 4 do
			floats[(i - 1) * 4 + c - 1] = v[c] or 0
		end
	end

	local address = ffi.cast("uint64_t", buffer:GetDeviceAddress())
	return buffer,
	tonumber(ffi.cast("int32_t", address)),
	tonumber(ffi.cast("int32_t", address / 4294967296ULL))
end

-- without a source this is the same text in every pipeline, so the surface getters' program branches fold away
function surface_programs.GetGLSL(source)
	local out = {
		[[
struct SurfaceProgramResult {
	float3 albedo;
	float alpha;
	float3 normal;
	float roughness;
	float metallic;
	float3 emissive;
]],
		source and
		"\tfloat clearcoat;\n\tfloat subsurface;\n\tfloat occlusion;\n\tfloat eye;\n\tfloat3 eye_axis;\n\tfloat3 eye_place;\n" or
		"",
		"};\n",
	}

	if not source then
		out[#out + 1] = [[
bool surface_program_active() {
	return false;
}

SurfaceProgramResult surface_program_eval(float2 uv) {
	SurfaceProgramResult r;
	return r;
}
]]
		return table.concat(out)
	end

	out[#out + 1] = [[
struct SurfaceProgramParams_t { float4 v[]; }; typealias SurfaceProgramParams = Ptr<SurfaceProgramParams_t>;

float4 sp_param(int i) {
	return SurfaceProgramParams(packUint2x32(uint2(uint(aux_model.SurfaceProgramParamsLow), uint(aux_model.SurfaceProgramParamsHigh)))).v[i];
}

int sp_texture(int i) {
]]

	for i = 0, surface_programs.TEXTURE_SLOTS - 1 do
		out[#out + 1] = string.format("\tif (i == %d) return aux_model.SurfaceProgramTexture%d;\n", i, i)
	end

	out[#out + 1] = [[
	return -1;
}

float2 sp_uv(float2 uv, int k) {
	if (k == 1) return in_uv12.xy;
	if (k == 2) return in_uv12.zw;
	return uv;
}

]]
	out[#out + 1] = source
	out[#out + 1] = [[

static SurfaceProgramResult surface_program_cache;
static float2 surface_program_cache_uv = float2(-1e30);

bool surface_program_active() {
	return true;
}

SurfaceProgramResult surface_program_eval(float2 uv) {
	if (all(uv == surface_program_cache_uv)) return surface_program_cache;

	SurfaceProgramResult r;
	r.albedo = float3(0.5);
	r.alpha = 1.0;
	r.normal = float3(0.0, 0.0, 1.0);
	r.roughness = 0.5;
	r.metallic = 0.0;
	r.emissive = float3(0.0);
	r.clearcoat = 1.0;
	r.subsurface = 1.0;
	r.occlusion = 0.0;
	r.eye = 0.0;
	r.eye_axis = float3(0.0, 0.0, 1.0);
	r.eye_place = float3(0.0);
	SP_MAIN(uv, r);
	surface_program_cache = r;
	surface_program_cache_uv = uv;
	return r;
}
]]
	return table.concat(out)
end

return surface_programs
