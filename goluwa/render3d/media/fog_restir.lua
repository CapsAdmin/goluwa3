local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local Texture = import("goluwa/render/texture.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local froxel_fog = import("goluwa/render3d/media/froxel_fog.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local fog_restir = {}
local BINDING_SCENE = 8
local BINDING_EMITTERS = 13
local SCENE_BINDINGS = {scene = BINDING_SCENE, hit = 30, materials = 11, light_grid = 12}
pvars.StartGroup("Environment", "Fog", {store = false, prefix = "fog_"})
fog_restir.enabled = pvars.Setup2{
	key = "fog_restir",
	default = true,
	help = "local lights and emitters light the fog by ReSTIR (a light and a point on it, reused over frames) instead of by the froxels' own light loops: in the froxel grid (fog_restir_froxels) or per pixel. needs ray queries",
}
fog_restir.froxels = pvars.Setup2{
	key = "fog_restir_froxels",
	default = true,
	help = "the reservoirs live in the froxel grid (half its width and height) instead of per pixel: each froxel picks a light by ReSTIR at its world position and reuses last frame's reservoir at the same place, which a moving camera keeps, and the froxel integration carries the light to the camera",
}
fog_restir.froxel_divisor = pvars.Setup2{
	key = "fog_restir_froxel_divisor",
	default = 2,
	integer = true,
	help = "froxel columns per reservoir across and down: 1 keeps a reservoir in every froxel (four times the cost and memory of 2)",
	callback = function(value)
		assert(value > 0, "fog_restir_froxel_divisor must be more than 0")
	end,
}
fog_restir.froxel_history = pvars.Setup2{
	key = "fog_restir_froxel_history",
	default = 1,
	help = "most frames a froxel reservoir's history counts for against a fresh one: a long history keeps neighbouring froxels' samples correlated for many frames, which the averaging cannot hide and shows as slow boiling",
	callback = function(value)
		assert(
			value > 0 and value <= 15,
			"fog_restir_froxel_history must be more than 0 and at most 15, the reservoir keeps it in 4 bits"
		)
	end,
}
fog_restir.froxel_accumulate = pvars.Setup2{
	key = "fog_restir_froxel_accumulate",
	default = 128,
	help = "most frames a froxel's ReSTIR light is averaged over in world space, shortened where last frame's sample changed under this frame's lights (a moving or turning light)",
	callback = function(value)
		assert(value >= 1, "fog_restir_froxel_accumulate must be at least 1")
	end,
}
fog_restir.froxel_response = pvars.Setup2{
	key = "fog_restir_froxel_response",
	default = 10,
	help = "how strongly a froxel's averaged light forgets where last frame's sample changed: the new light weighs this many times the change. low leaves a trail behind a moving light (an average that takes in only the change lags a light that changes the same every frame by about its whole value), high lets the noise of the change itself cut the average short and the fog boils",
	callback = function(value)
		assert(value > 0, "fog_restir_froxel_response must be more than 0")
	end,
}
fog_restir.froxel_filter = pvars.Setup2{
	key = "fog_restir_froxel_filter",
	default = 8,
	integer = true,
	help = "steps each way a froxel's light is filtered along the line to its light: a shaft's edge and a spot's cone run along that line and do not blur, and each step's light is carried to the froxel by the exact unshadowed light of that light at both points (its falloff, cone, phase and the medium), so only how much gets through is averaged. 0 turns the filter off",
}
fog_restir.candidates = pvars.Setup2{
	key = "fog_restir_candidates",
	default = 4,
	integer = true,
	help = "fresh distance and light candidates a fog pixel draws per frame",
	callback = function(value)
		assert(value > 0, "fog_restir_candidates must be more than 0")
	end,
}
fog_restir.emitter_candidates = pvars.Setup2{
	key = "fog_restir_emitter_candidates",
	default = 1,
	integer = true,
	help = "candidates a fog pixel draws per frame from an emitter first, with the distance around a point on it: these find emitters far along the ray, where few log depth distances go",
}
fog_restir.neighbours = pvars.Setup2{
	key = "fog_restir_neighbours",
	default = 3,
	integer = true,
	help = "neighbours a fog pixel resamples each frame, each costs two shadow rays",
}
fog_restir.radius = pvars.Setup2{
	key = "fog_restir_radius",
	default = 10,
	help = "radius in fog pixels (half the render resolution) the neighbours are drawn from",
}
fog_restir.history = pvars.Setup2{
	key = "fog_restir_history",
	default = 20,
	help = "most frames a fog reservoir's history counts for against a fresh one",
	callback = function(value)
		assert(value > 0, "fog_restir_history must be more than 0")
	end,
}
fog_restir.accumulate = pvars.Setup2{
	key = "fog_restir_accumulate",
	default = 16,
	help = "most frames the fog's per pixel light is averaged over, its history clipped to the spread of the pixels around it",
	callback = function(value)
		assert(value >= 1, "fog_restir_accumulate must be at least 1")
	end,
}
fog_restir.multiple_scattering = pvars.Setup2{
	key = "fog_restir_multiple_scattering",
	default = true,
	help = "local lights and emitters also light the ground fog by multiple scattering, approximated by octaves (weaker isotropic copies with less extinction along the path to the light and the camera) fitted to fog_restir_reference, so a light seen through thick fog keeps more of its glow instead of fading. no glow inside shadow and no halo spread between pixels",
}
fog_restir.reference = pvars.Setup2{
	key = "fog_restir_reference",
	default = "off",
	enums = {"off", "compare", "show"},
	help = "path traces the light local lights and emitters scatter in the fog toward the camera, with any number of scattering events in the media (delta tracking, light samples with ratio tracked shadows; surfaces only block, no sun or sky), as a progressive mean per fog pixel to judge fog_restir against. compare accumulates it and shows fog_restir, show draws it instead. restarts when the view moves",
}
fog_restir.reference_bounces = pvars.Setup2{
	key = "fog_restir_reference_bounces",
	default = 32,
	integer = true,
	help = "most scattering events in the media a reference path takes, 1 is single scattering",
}
fog_restir.reference_samples = pvars.Setup2{
	key = "fog_restir_reference_samples",
	default = 4,
	integer = true,
	help = "reference paths per fog pixel per frame",
}
fog_restir.spatial_history = pvars.Setup2{
	key = "fog_restir_spatial_history",
	default = false,
	help = "the temporal reuse takes last frame's reservoirs after the spatial reuse instead of before it: more reuse and less grain, but a sample one pixel was lent spreads again every frame, so a lucky find in dim air grows into a drifting puff",
}
pvars.EndGroup()
fog_restir.FAR = 10000
local state = {width = 0, height = 0, frames = 0}
fog_restir.state = state

function fog_restir.IsActive()
	return fog_restir.enabled:Get() and render.GetDevice().ray_query_supported
end

function fog_restir.IsPixel()
	return fog_restir.IsActive() and not fog_restir.froxels:Get()
end

function fog_restir.IsFroxel()
	return fog_restir.IsActive() and fog_restir.froxels:Get()
end

local function new_texture(name, format, width, height)
	local texture = Texture.New{
		width = width,
		height = height,
		format = format,
		image = {usage = {"storage", "sampled"}},
		sampler = {
			min_filter = "nearest",
			mag_filter = "nearest",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	texture:SetDebugName("fog restir " .. name)
	return texture
end

local TEXTURES = {
	{"initial_a", "r32g32b32a32_uint"},
	{"initial_b", "r32g32b32a32_sfloat"},
	{"temporal_a1", "r32g32b32a32_uint"},
	{"temporal_b1", "r32g32b32a32_sfloat"},
	{"temporal_a2", "r32g32b32a32_uint"},
	{"temporal_b2", "r32g32b32a32_sfloat"},
	{"spatial_a1", "r32g32b32a32_uint"},
	{"spatial_b1", "r32g32b32a32_sfloat"},
	{"spatial_a2", "r32g32b32a32_uint"},
	{"spatial_b2", "r32g32b32a32_sfloat"},
	{"raw", "r16g16b16a16_sfloat"},
	{"accum1", "r16g16b16a16_sfloat"},
	{"accum2", "r16g16b16a16_sfloat"},
	{"accum_depth1", "r32_sfloat"},
	{"accum_depth2", "r32_sfloat"},
	{"color", "r16g16b16a16_sfloat"},
	{"reference", "r32g32b32a32_sfloat"},
}

function fog_restir.EnsureResources()
	local size = render.GetRenderImageSize()
	local width = math.ceil(size.x / 2)
	local height = math.ceil(size.y / 2)

	if state.width == width and state.height == height then return state end

	for _, info in ipairs(TEXTURES) do
		if state[info[1]] then state[info[1]]:Remove() end

		state[info[1]] = new_texture(info[1], info[2], width, height)
	end

	state.width = width
	state.height = height
	state.frames = 0
	return state
end

local froxels = froxel_fog.froxels

function fog_restir.EnsureFroxelResources()
	froxel_fog.EnsureResources()
	local divisor = fog_restir.froxel_divisor:Get()

	if state.froxel_generation == froxels.generation and state.froxel_divisor == divisor then
		return state
	end

	local width = math.ceil(froxels.width / divisor)
	local height = math.ceil(froxels.height / divisor)

	for _, info in ipairs{
		{"froxel_a1", "r32g32b32a32_uint", "nearest"},
		{"froxel_a2", "r32g32b32a32_uint", "nearest"},
		{"froxel_light1", "r16g16b16a16_sfloat", "linear"},
		{"froxel_light2", "r16g16b16a16_sfloat", "linear"},
		{"froxel_filtered", "r16g16b16a16_sfloat", "linear"},
		{"froxel_local", "r16g16b16a16_sfloat", "nearest"},
		{"froxel_sum1", "r32g32_sfloat", "nearest"},
		{"froxel_sum2", "r32g32_sfloat", "nearest"},
	} do
		if state[info[1]] then state[info[1]]:Remove() end

		state[info[1]] = Texture.New{
			width = width,
			height = height,
			format = info[2],
			image = {
				image_type = "3d",
				depth = froxel_fog.SLICES,
				usage = {"storage", "sampled"},
			},
			view = {view_type = "3d"},
			sampler = {
				min_filter = info[3],
				mag_filter = info[3],
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
				wrap_r = "clamp_to_edge",
			},
		}
		state[info[1]]:SetDebugName("fog restir " .. info[1])
	end

	state.froxel_light_sampler = render.CreateSampler(state.froxel_light1:GetSamplerConfig())
	state.froxel_generation = froxels.generation
	state.froxel_divisor = divisor
	state.froxel_frames = 0
	return state
end

-- light accumulated over frames, the frames it holds in alpha
function fog_restir.GetFroxelDescriptor(key, previous)
	fog_restir.EnsureFroxelResources()
	local index = system.GetFrameNumber() % 2 + 1

	if previous then index = 3 - index end

	return {state[key .. index]:GetView(), state.froxel_light_sampler}
end

-- the light the froxel fog adds, filtered along the line to each froxel's light, premultiplied by the frames it holds
function fog_restir.GetFroxelLightDescriptor()
	fog_restir.EnsureFroxelResources()
	return {state.froxel_filtered:GetView(), state.froxel_light_sampler}
end

local function current_index()
	return system.GetFrameNumber() % 2 + 1
end

local function previous_index()
	return 3 - current_index()
end

local function image(name, format, access, get_texture)
	return {
		Name = name,
		Format = format,
		Access = access,
		Type = format:find("ui") and "uimage2D" or "image2D",
		DstStage = "compute",
		GetTexture = get_texture,
	}
end

local function state_image(name, format, access, key)
	return image(name, format, access, function()
		return state[key]
	end)
end

local function temporal_image(name, format, access, letter, previous)
	return image(
		name,
		format,
		access,
		function()
			return state["temporal_" .. letter .. (
				previous and
				previous_index() or
				current_index()
			)]
		end
	)
end

local function history_image(name, format, letter)
	return image(
		name,
		format,
		"readonly",
		function()
			local kind = fog_restir.spatial_history:Get() and "spatial_" or "temporal_"
			return state[kind .. letter .. previous_index()]
		end
	)
end

local function spatial_image(name, format, access, letter, previous)
	return image(
		name,
		format,
		access,
		function()
			return state["spatial_" .. letter .. (previous and previous_index() or current_index())]
		end
	)
end

-- the froxel points without the TAA jitter, this frame's and last frame's: the engine's previous projection carries this frame's jitter (for motion vectors), so last frame's jittered point cannot be rebuilt from it, and a point at a shadow edge would flip and read as a change
local write_froxel_projections

do
	local frame_written = -1
	local current = Matrix44()
	local previous = Matrix44()

	function write_froxel_projections(block)
		local frame = system.GetFrameNumber()

		if frame_written ~= frame then
			previous, current = current, previous
			render3d.GetCamera():BuildUnjitteredProjectionMatrix():GetInverse(current)

			if frame_written == -1 or render3d.IsCameraCut() then
				render3d.GetCamera():BuildUnjitteredProjectionMatrix():GetInverse(previous)
			end

			frame_written = frame
		end

		current:CopyToFloatPointer(block.froxel_inv_projection)
		previous:CopyToFloatPointer(block.froxel_prev_inv_projection)
	end
end

local function uniform()
	return {
		Name = "fog_restir_data",
		Block = {
			render3d.camera_block,
			render3d.prev_camera_block,
			gbuffer_layout.block,
			post_source.pre_exposure_block,
			{"size", "vec2"},
			{"frame", "int"},
			{"history_valid", "int"},
			{"emitter_count", "int"},
			{"candidates", "int"},
			{"emitter_candidates", "int"},
			{"neighbours", "int"},
			{"radius", "float"},
			{"history", "float"},
			{"accumulate", "float"},
			{"multiple_scattering", "int"},
			{"reference_bounces", "int"},
			{"reference_samples", "int"},
			{"reference_count", "int"},
			{"reference_show", "int"},
			{"froxel_size", "vec2"},
			{"froxel_history_valid", "int"},
			{"froxel_history", "float"},
			{"froxel_divisor", "float"},
			{"froxel_accumulate", "float"},
			{"froxel_response", "float"},
			{"froxel_filter", "int"},
			{"froxel_inv_projection", "mat4"},
			{"froxel_prev_inv_projection", "mat4"},
			scene_hits.block,
			atmosphere.GetBlockLayout(),
			{"primary_sun_illuminance", "float"},
			{"env_tex", "int"},
		},
		Write = function(self, block)
			block.size[0] = state.width
			block.size[1] = state.height
			block.frame = system.GetFrameNumber() % 65536
			-- history alternates between two textures, so it is valid once both were written: the other one is uninitialized memory before that, and a NaN there never leaves the history
			block.history_valid = state.frames >= 2 and render3d.ShouldUseLastFrameHistory() and 1 or 0
			block.emitter_count = scene_emitters.GetActiveCount()
			block.candidates = fog_restir.candidates:Get()
			block.emitter_candidates = fog_restir.emitter_candidates:Get()
			block.neighbours = fog_restir.neighbours:Get()
			block.radius = fog_restir.radius:Get()
			block.history = fog_restir.history:Get()
			block.accumulate = fog_restir.accumulate:Get()
			block.multiple_scattering = fog_restir.multiple_scattering:Get() and 1 or 0
			block.reference_bounces = fog_restir.reference_bounces:Get()
			block.reference_samples = fog_restir.reference_samples:Get()
			block.reference_count = state.reference_count or 0
			block.reference_show = fog_restir.reference:Get() == "show" and 1 or 0
			block.froxel_size[0] = froxels.width
			block.froxel_size[1] = froxels.height
			block.froxel_history = fog_restir.froxel_history:Get()
			block.froxel_divisor = state.froxel_divisor or fog_restir.froxel_divisor:Get()
			block.froxel_accumulate = fog_restir.froxel_accumulate:Get()
			block.froxel_response = fog_restir.froxel_response:Get()
			block.froxel_filter = fog_restir.froxel_filter:Get()
			write_froxel_projections(block)
			block.froxel_history_valid = (state.froxel_frames or 0) >= 2 and render3d.ShouldUseLastFrameHistory() and 1 or 0
			local lights = render3d.GetLights()
			atmosphere.WriteBlock(
				self,
				block,
				render3d.GetCamera():GetPosition(),
				directional_shadows.GetPrimarySunDirection(lights)
			)
			block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
			block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
			return block
		end,
	}
end

local function dispatch(self, cmd, fb, frame, desc)
	self:UploadConstants()
	self.pipeline:DispatchForSize(cmd, state.width, state.height, 1, desc, self.dynamic_offsets)
end

local function pre_draw(self, cmd, frame, desc)
	fog_restir.EnsureResources()
	scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
	local emitters = scene_emitters.BuildActive(cmd)
	self:UpdateDescriptorSet("storage_buffer", desc, BINDING_EMITTERS, 0, emitters, emitters:GetSize())
	froxel_fog.BindVolume(self, desc)
end

local function descriptor_sets()
	local sets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute")
	sets[#sets + 1] = {
		type = "combined_image_sampler",
		binding_index = 0,
		set_index = 2,
		args = froxel_fog.GetVolumeDescriptor,
	}
	return sets
end

local DECLARATIONS = scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS) .. [[
	layout(set = 2, binding = 0) uniform sampler3D froxel_volume;
]]
local COMMON_GLSL = glsl_common.GetHashGLSL() .. glsl_common.GetConstantsGLSL() .. glsl_common.GetPhaseGLSL() .. render3d.GetEmissiveGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. ibl.GetEnvironmentGLSLCode() .. "#define SCENE_HIT_SKY_RAYS 1\n#define SCENE_HIT_EMISSION false\n" .. string.format("#define SCENE_HIT_MASK 0x%02X\n", scene_instances.MASK_SURFACES) .. post_source.GetPreExposureGLSL("fog_restir_data") .. atmosphere.GetGLSLDefines("fog_restir_data", "fog_restir_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. scene_hits.GetGLSL("fog_restir_data") .. scene_emitters.GetGLSL() .. gbuffer_layout.GetDecodeGLSL("fog_restir_data") .. froxel_fog.GetSliceGLSL("fog_restir_data") .. froxel_fog.GetViewDirGLSL("fog_restir_data") .. screen_reconstruct.GetViewDepthGLSL("fog_restir_data") .. froxel_fog.GetGLSL("fog_restir_data") .. string.format(
		[[
	#define FOG_RESTIR_FAR %.1f
	#define FOG_RESTIR_KNEE 2.0
	#define FOG_RESTIR_EMITTER 0x80000000u
	#define FOG_RESTIR_EMPTY 0xFFFFFFFFu
	#define FOG_RESTIR_EMITTER_RADIUS 0.05
]],
		fog_restir.FAR
	) .. [[
	struct fog_sample {
		float t;
		uint code;
		vec2 uv;
	};

	struct fog_reservoir {
		fog_sample s;
		float W;
		float M;
		float p;
	};

	struct fog_ray {
		vec3 origin;
		vec3 dir;
		vec2 uv;
		float t_max;
	};

	uint fog_rng;

	float fog_random() {
		fog_rng = fog_rng * 747796405u + 2891336453u;
		uint w = ((fog_rng >> ((fog_rng >> 28u) + 4u)) ^ fog_rng) * 277803737u;
		return float((w >> 22u) ^ w) * (1.0 / 4294967296.0);
	}

	void fog_seed(ivec2 pos, uint pass_id) {
		uvec3 h = pcg3d(uvec3(uvec2(pos), uint(fog_restir_data.frame) * 8u + pass_id));
		fog_rng = h.x ^ h.y ^ h.z;
	}

	fog_ray fog_pixel_ray(ivec2 pos) {
		fog_ray r;
		r.uv = (vec2(pos) + 0.5) / fog_restir_data.size;
		vec3 view_dir = get_view_dir(r.uv);
		r.origin = fog_restir_data.camera_position.xyz;
		r.dir = normalize(mat3(fog_restir_data.inv_view) * view_dir);
		ivec2 depth_size = textureSize(TEXTURE(fog_restir_data.depth_tex), 0);
		float depth = gbuffer_depth(clamp(ivec2(r.uv * vec2(depth_size)), ivec2(0), depth_size - 1));
		r.t_max = depth > 0.0 ? min(get_view_depth(r.uv, depth) * length(view_dir), FOG_RESTIR_FAR) : FOG_RESTIR_FAR;
		return r;
	}

	fog_ray fog_pixel_ray_at(ivec2 pos, float t_max) {
		fog_ray r;
		r.uv = (vec2(pos) + 0.5) / fog_restir_data.size;
		r.origin = fog_restir_data.camera_position.xyz;
		r.dir = normalize(mat3(fog_restir_data.inv_view) * get_view_dir(r.uv));
		r.t_max = t_max;
		return r;
	}

	fog_ray fog_previous_pixel_ray(ivec2 pos, float t_max) {
		fog_ray r;
		r.uv = (vec2(pos) + 0.5) / fog_restir_data.size;
		mat4 inv_view = inverse(fog_restir_data.prev_view);
		vec4 p = inverse(fog_restir_data.prev_projection) * vec4(r.uv * 2.0 - 1.0, 0.0, 1.0);
		r.origin = inv_view[3].xyz;
		r.dir = normalize(mat3(inv_view) * (p.xyz / -p.z));
		r.t_max = t_max;
		return r;
	}

	uvec4 fog_pack_a(fog_sample s) {
		return uvec4(floatBitsToUint(s.t), s.code, floatBitsToUint(s.uv.x), floatBitsToUint(s.uv.y));
	}

	fog_reservoir fog_unpack(uvec4 a, vec4 b) {
		fog_reservoir r;
		r.s = fog_sample(uintBitsToFloat(a.x), a.y, vec2(uintBitsToFloat(a.z), uintBitsToFloat(a.w)));
		r.W = b.x;
		r.M = b.y;
		r.p = b.z;
		return r;
	}

	fog_reservoir fog_empty() {
		return fog_reservoir(fog_sample(0.0, FOG_RESTIR_EMPTY, vec2(0.0)), 0.0, 0.0, 0.0);
	}

	void fog_media(vec3 x, out vec3 fog_s, out vec3 mie_s, out vec3 rayleigh_s, out vec3 air_extinction) {
		vec3 point = get_atmosphere_camera_origin(x);
		float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
		float density_m = mie_density(point);
		float density_r = rayleigh_density(point);
		fog_s = get_ground_fog_lit_scatter(point, vec3(per_meter));
		mie_s = MIE_BETA * density_m * per_meter;
		rayleigh_s = RAYLEIGH_BETA * density_r * per_meter;
		air_extinction = (MIE_BETA_EXT * density_m + RAYLEIGH_BETA * density_r) * per_meter;
	}

	vec3 fog_phase(float mu, vec3 fog_s, vec3 mie_s, vec3 rayleigh_s) {
		return fog_s * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_s * mie_phase(mu) + rayleigh_s * phase_rayleigh(mu);
	}

	// from this frame's camera, whichever ray the point lies on: history pixels are evaluated on last frame's rays
	float fog_camera_transmittance(vec3 x) {
		vec4 clip = fog_restir_data.projection * fog_restir_data.view * vec4(x, 1.0);

		if (!(clip.w > 0.0)) return 1.0;

		vec3 transmittance;
		get_volumetric_fog(clamp(clip.xy / clip.w * 0.5 + 0.5, vec2(0.0), vec2(1.0)), distance(x, fog_restir_data.camera_position.xyz), transmittance);
		// a point behind what this view sees reads froxels marked unknown (-1): a negative target turns the MIS weights into gains and a sample's weight grows without bound as it spreads
		return clamp(dot(transmittance, vec3(1.0 / 3.0)), 0.0, 1.0);
	}

	vec3 fog_sphere_direction(vec2 u) {
		float z = 1.0 - 2.0 * u.x;
		float phi = 6.28318530718 * u.y;
		return vec3(sqrt(max(1.0 - z * z, 0.0)) * vec2(cos(phi), sin(phi)), z);
	}

	// light arriving at x from the sample's light, before the medium, the phase and visibility; shadow_target is where a shadow ray goes
	bool fog_light(fog_sample s, vec3 x, out vec3 radiance, out vec3 L, out float dist, out vec3 shadow_target) {
		radiance = vec3(0.0);
		L = vec3(0.0, 1.0, 0.0);
		dist = 0.0;
		shadow_target = x;

		if (s.code == FOG_RESTIR_EMPTY) return false;

		if ((s.code & FOG_RESTIR_EMITTER) != 0u) {
			int e = int(s.code & ~FOG_RESTIR_EMITTER);

			if (e >= fog_restir_data.emitter_count) return false;

			uint instance = emitter_instance(e);
			uint triangle_id = emitter_triangle(e);
			scene_triangle tri = scene_hit_tri(instance, triangle_id & ~EMITTER_DOUBLE_SIDED);
			vec3 point = emitter_point(tri, s.uv);
			vec3 to_point = point - x;
			float dist2 = dot(to_point, to_point);
			dist = sqrt(dist2);
			L = to_point / max(dist, 1e-6);
			float facing = dot(tri.normal, L);

			if ((triangle_id & EMITTER_DOUBLE_SIDED) != 0u) facing = abs(facing);

			if (facing <= 0.0) return false;

			ray_material material = ray_materials[tri.material];
			radiance = ray_hit_emission(tri, ray_material_albedo(material, point), point, instance, triangle_id & ~EMITTER_DOUBLE_SIDED, L) * facing / max(dist2, FOG_RESTIR_EMITTER_RADIUS * FOG_RESTIR_EMITTER_RADIUS);
			shadow_target = point;
			return true;
		}

		if (int(s.code) >= fog_restir_data.light_count) return false;

		lights_t light = scene_light(fog_restir_data.lights, int(s.code));

		if (get_light_type(light) == 0) return false;

		float attenuation;

		if (!get_light_vector_and_attenuation(light, x, L, attenuation) || attenuation <= 0.0) return false;

		float core_falloff = get_light_falloff(light, length(light.position.xyz - x));
		attenuation *= core_falloff / max(core_falloff + light.falloff.w * light.falloff.w, 0.0001);
		radiance = light.color.rgb * light.color.a * attenuation;
		dist = dot(light.position.xyz - x, L);
		shadow_target = light.position.xyz + fog_sphere_direction(s.uv) * light.direction.w;
		return true;
	}

	const int FOG_RESTIR_OCTAVES = 3;
	const float FOG_RESTIR_OCTAVE_SCATTER = 0.43;
	const float FOG_RESTIR_OCTAVE_EXTINCTION = 0.579;
	const float FOG_RESTIR_OCTAVE_THICKNESS = 0.936;

	// fixed steps, not jittered: the reuse weights need a sample's target to be the same each time it is evaluated
	vec3 fog_layer_depth(vec3 x, vec3 L, float dist) {
		const int STEPS = 8;
		float depth = 0.0;

		for (int i = 0; i < STEPS; i++) {
			depth += ground_fog_extinction(get_atmosphere_camera_origin(x + L * (dist * (float(i) + 0.5) / float(STEPS))));
		}

		return depth * dist / float(STEPS) * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER * GROUND_FOG_TINT;
	}

	// the light the sample scatters at x toward a camera looking along dir, as it leaves x: the camera transmittance only enters the multiple scattering octaves, whose extinction is scaled over the whole path
	vec3 fog_inscatter(vec3 x, vec3 dir, fog_sample s, float camera_transmittance, bool shadowed) {
		vec3 radiance;
		vec3 L;
		float dist;
		vec3 shadow_target;

		if (!fog_light(s, x, radiance, L, dist, shadow_target)) return vec3(0.0);

		vec3 fog_s;
		vec3 mie_s;
		vec3 rayleigh_s;
		vec3 air_extinction;
		fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
		float mu = dot(dir, L);
		vec3 fog_depth = fog_layer_depth(x, L, dist);
		vec3 light_transmittance = exp(-air_extinction * dist - fog_depth) * get_medium_volume_tint(x, L, dist, true, false, false);
		vec3 fog_part = fog_s * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) * light_transmittance;

		if (fog_restir_data.multiple_scattering != 0 && dot(fog_s, fog_s) > 0.0) {
			vec3 path_transmittance = light_transmittance * camera_transmittance;
			vec3 thickness = pow(1.0 - exp(-fog_depth) * camera_transmittance, vec3(FOG_RESTIR_OCTAVE_THICKNESS));
			float a = FOG_RESTIR_OCTAVE_SCATTER;
			float b = FOG_RESTIR_OCTAVE_EXTINCTION;

			for (int n = 1; n < FOG_RESTIR_OCTAVES; n++) {
				fog_part += a / (4.0 * PI) * thickness * fog_s * pow(path_transmittance, vec3(b)) / max(camera_transmittance, 1e-4);
				a *= FOG_RESTIR_OCTAVE_SCATTER;
				b *= FOG_RESTIR_OCTAVE_EXTINCTION;
			}
		}

		vec3 f = radiance * ((mie_s * mie_phase(mu) + rayleigh_s * phase_rayleigh(mu)) * light_transmittance + fog_part);

		if (dot(f, f) <= 0.0) return vec3(0.0);

		if (shadowed) {
			vec3 to_target = shadow_target - x;
			float target_dist = length(to_target);

			if (target_dist > 1e-4 && !scene_hit_visible(x, to_target / target_dist, max(target_dist - max(0.01, target_dist * 0.002), 0.0))) return vec3(0.0);
		}

		return f;
	}

	// the sample's contribution to the ray's in-scatter, as radiance at the camera
	vec3 fog_evaluate(fog_ray r, fog_sample s, bool shadowed) {
		if (s.code == FOG_RESTIR_EMPTY || !(s.t > 0.0) || s.t >= r.t_max) return vec3(0.0);

		vec3 x = r.origin + r.dir * s.t;
		float camera_transmittance = fog_camera_transmittance(x);
		return fog_inscatter(x, r.dir, s, camera_transmittance, shadowed) * camera_transmittance;
	}

	bool fog_stream(inout fog_reservoir r, inout float w_sum, fog_sample s, float w) {
		if (!(w > 0.0)) return false;

		w_sum += w;

		if (fog_random() * w_sum < w) {
			r.s = s;
			return true;
		}

		return false;
	}

		// the local lights in x's light grid cell by their unshadowed light, one kept in proportion when picking
		float fog_local_lights(vec3 dir, vec3 x, vec3 fog_s, vec3 mie_s, vec3 rayleigh_s, bool pick, out uint local_pick, out float local_weight) {
			float local_sum = 0.0;
			local_pick = FOG_RESTIR_EMPTY;
			local_weight = 0.0;
			int light_cell = light_grid_cell(x);

			for (int word = 0; word < light_grid_words(fog_restir_data.light_count); word++) {
				uint bits = light_grid_word(light_cell, word, fog_restir_data.light_count);

				while (bits != 0u) {
					int i = word * 32 + findLSB(bits);
					bits &= bits - 1u;
					vec3 radiance;
					vec3 L;
					float dist;
					vec3 shadow_target;

					if (!fog_light(fog_sample(0.0, uint(i), vec2(0.5)), x, radiance, L, dist, shadow_target)) continue;

					float w = luminance(radiance * fog_phase(dot(dir, L), fog_s, mie_s, rayleigh_s));

					if (!(w > 0.0)) continue;

					local_sum += w;

					if (pick && fog_random() * local_sum < w) {
						local_pick = uint(i);
						local_weight = w;
					}
				}
			}

			return local_sum;
		}

		float fog_emitter_area(int e) {
			scene_triangle tri = scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED);
			return max(0.5 * length(cross(tri.e1, tri.e2)), 1e-12);
		}

		vec3 fog_emitter_point(int e, vec2 uv) {
			return emitter_point(scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED), uv);
		}

]]
local initial_pass = {
	Name = "fog_restir_initial",
	ComputePass = true,
	IsEnabled = fog_restir.IsPixel,
	StorageImages = {
		state_image("out_a", "rgba32ui", "writeonly", "initial_a"),
		state_image("out_b", "rgba32f", "writeonly", "initial_b"),
	},
	UniformBuffers = {uniform(), scene_hits.GetRadianceCacheUniformBuffer()},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = pre_draw,
	OnDraw = dispatch,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. [[
		// distances along the ray in proportion to the angle they span seen from c, the shape of a point's in-scatter along a ray
		void fog_equiangular(fog_ray r, vec3 c, out float delta, out float D, out float theta_a, out float theta_b) {
			delta = dot(c - r.origin, r.dir);
			D = max(length(r.origin + r.dir * delta - c), 1e-3);
			theta_a = atan(-delta / D);
			theta_b = atan((r.t_max - delta) / D);
		}

		float fog_equiangular_pdf(fog_ray r, vec3 c, float t) {
			float delta;
			float D;
			float theta_a;
			float theta_b;
			fog_equiangular(r, c, delta, D, theta_a, theta_b);
			return theta_b > theta_a ? D / ((theta_b - theta_a) * (D * D + (t - delta) * (t - delta))) : 0.0;
		}

		// the pdf the depth first strategy gives an emitter sample: a distance by log depth, then the emitter from the tree at that point
		float fog_pdf_depth_first(fog_ray r, fog_sample s, float span) {
			vec3 x = r.origin + r.dir * s.t;
			vec3 fog_s;
			vec3 mie_s;
			vec3 rayleigh_s;
			vec3 air_extinction;
			fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
			float scatter = luminance(fog_s + mie_s + rayleigh_s);
			uint unused_pick;
			float unused_weight;
			float local_sum = fog_local_lights(r.dir, x, fog_s, mie_s, rayleigh_s, false, unused_pick, unused_weight);
			float emitter_estimate = emitter_bound(x, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS) * scatter / (4.0 * PI);

			if (!(emitter_estimate > 0.0)) return 0.0;

			int e = int(s.code & ~FOG_RESTIR_EMITTER);
			return emitter_estimate / (emitter_estimate + local_sum) * emitter_tree_pdf(e, x, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS) / fog_emitter_area(e) / (span * (FOG_RESTIR_KNEE + s.t));
		}

		// the pdf the emitter first strategy gives an emitter sample: the emitter from the tree at the camera, a point on it, a distance equiangular to that point
		float fog_pdf_emitter_first(fog_ray r, fog_sample s) {
			if ((s.code & FOG_RESTIR_EMITTER) == 0u) return 0.0;

			int e = int(s.code & ~FOG_RESTIR_EMITTER);
			return emitter_tree_pdf(e, r.origin, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS) / fog_emitter_area(e) * fog_equiangular_pdf(r, fog_emitter_point(e, s.uv), s.t);
		}

		void main() {
			ivec2 pos = ivec2(gl_GlobalInvocationID.xy);

			if (any(greaterThanEqual(pos, ivec2(fog_restir_data.size)))) return;

			fog_seed(pos, 0u);
			fog_ray r = fog_pixel_ray(pos);
			fog_reservoir res = fog_empty();
			float w_sum = 0.0;
			float chosen_target = 0.0;
			int depth_count = fog_restir_data.candidates;
			// distant emitters lie where few log depth distances go: a second strategy draws the distance around a point on an emitter, both weighed by the balance heuristic
			int emitter_count = fog_restir_data.emitter_count > 0 ? fog_restir_data.emitter_candidates : 0;
			float span = log(1.0 + r.t_max / FOG_RESTIR_KNEE);

			for (int k = 0; k < depth_count; k++) {
				float u = (float(k) + fog_random()) / float(depth_count);
				float t = FOG_RESTIR_KNEE * (exp(u * span) - 1.0);
				float source = 1.0 / (span * (FOG_RESTIR_KNEE + t));
				vec3 x = r.origin + r.dir * t;
				vec3 fog_s;
				vec3 mie_s;
				vec3 rayleigh_s;
				vec3 air_extinction;
				fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
				float scatter = luminance(fog_s + mie_s + rayleigh_s);

				if (!(scatter > 0.0)) continue;

				uint local_pick;
				float local_weight;
				float local_sum = fog_local_lights(r.dir, x, fog_s, mie_s, rayleigh_s, true, local_pick, local_weight);
				float emitter_estimate = fog_restir_data.emitter_count > 0 ? emitter_bound(x, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS) * scatter / (4.0 * PI) : 0.0;
				float emitter_share = emitter_estimate / max(emitter_estimate + local_sum, 1e-30);

				if (!(emitter_estimate + local_sum > 0.0)) continue;

				fog_sample s;
				s.t = t;
				s.uv = vec2(fog_random(), fog_random());
				float other = 0.0;

				if (fog_random() < emitter_share) {
					float tree_pdf;
					int e = emitter_tree_pick(fog_random(), fog_rng, fog_random() < 0.5, x, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS, tree_pdf);

					if (e < 0 || !(tree_pdf > 0.0)) continue;

					if (s.uv.x + s.uv.y > 1.0) s.uv = 1.0 - s.uv;

					s.code = uint(e) | FOG_RESTIR_EMITTER;
					source *= emitter_share * tree_pdf / fog_emitter_area(e);
					other = fog_pdf_emitter_first(r, s);
				} else {
					if (local_pick == FOG_RESTIR_EMPTY) continue;

					s.code = local_pick;
					source *= (1.0 - emitter_share) * local_weight / local_sum;
				}

				float target = luminance(fog_evaluate(r, s, false));

				if (fog_stream(res, w_sum, s, target / (float(depth_count) * source + float(emitter_count) * other))) chosen_target = target;
			}

			for (int k = 0; k < emitter_count; k++) {
				float tree_pdf;
				int e = emitter_tree_pick(fog_random(), fog_rng, fog_random() < 0.5, r.origin, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS, tree_pdf);

				if (e < 0 || !(tree_pdf > 0.0)) continue;

				fog_sample s;
				s.code = uint(e) | FOG_RESTIR_EMITTER;
				s.uv = vec2(fog_random(), fog_random());

				if (s.uv.x + s.uv.y > 1.0) s.uv = 1.0 - s.uv;

				vec3 c = fog_emitter_point(e, s.uv);
				float delta;
				float D;
				float theta_a;
				float theta_b;
				fog_equiangular(r, c, delta, D, theta_a, theta_b);

				if (!(theta_b > theta_a)) continue;

				s.t = delta + D * tan(mix(theta_a, theta_b, (float(k) + fog_random()) / float(emitter_count)));
				float source = tree_pdf / fog_emitter_area(e) * D / ((theta_b - theta_a) * (D * D + (s.t - delta) * (s.t - delta)));
				float target = luminance(fog_evaluate(r, s, false));

				if (!(target > 0.0)) continue;

				if (fog_stream(res, w_sum, s, target / (float(emitter_count) * source + float(depth_count) * fog_pdf_depth_first(r, s, span)))) chosen_target = target;
			}

			res.M = 1.0;

			if (chosen_target > 0.0) {
				float shadowed = luminance(fog_evaluate(r, res.s, true));
				res.W = shadowed > 0.0 ? w_sum / chosen_target : 0.0;
				res.p = shadowed;
			}

			imageStore(out_a, pos, fog_pack_a(res.s));
			imageStore(out_b, pos, vec4(res.W, res.M, res.p, r.t_max));
		}
	]],
}
-- pairwise MIS between a canonical reservoir and its neighbours (defensive, by confidence): unbiased with the shadowed targets, two target evaluations per neighbour
local temporal_pass = {
	Name = "fog_restir_temporal",
	ComputePass = true,
	IsEnabled = fog_restir.IsPixel,
	StorageImages = {
		state_image("in_a", "rgba32ui", "readonly", "initial_a"),
		state_image("in_b", "rgba32f", "readonly", "initial_b"),
		history_image("history_a", "rgba32ui", "a"),
		history_image("history_b", "rgba32f", "b"),
		temporal_image("out_a", "rgba32ui", "writeonly", "a", false),
		temporal_image("out_b", "rgba32f", "writeonly", "b", false),
	},
	UniformBuffers = {uniform(), scene_hits.GetRadianceCacheUniformBuffer()},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = pre_draw,
	OnDraw = dispatch,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. [[
		void main() {
			ivec2 pos = ivec2(gl_GlobalInvocationID.xy);

			if (any(greaterThanEqual(pos, ivec2(fog_restir_data.size)))) return;

			fog_seed(pos, 1u);
			vec4 center_b = imageLoad(in_b, pos);
			fog_reservoir c = fog_unpack(imageLoad(in_a, pos), center_b);
			fog_ray r = fog_pixel_ray_at(pos, center_b.w);
			fog_reservoir out_res = c;

			if (fog_restir_data.history_valid != 0) {
				vec3 anchor = r.origin + r.dir * (c.s.code != FOG_RESTIR_EMPTY ? c.s.t : min(r.t_max, 50.0));
				vec4 clip = fog_restir_data.prev_projection * fog_restir_data.prev_view * vec4(anchor, 1.0);
				vec2 prev_uv = clip.xy / clip.w * 0.5 + 0.5;
				ivec2 q = ivec2(floor(prev_uv * fog_restir_data.size));

				if (clip.w > 0.0 && all(greaterThanEqual(q, ivec2(0))) && all(lessThan(q, ivec2(fog_restir_data.size)))) {
					vec4 history_b = imageLoad(history_b, q);
					fog_reservoir h = fog_unpack(imageLoad(history_a, q), history_b);
					h.M = min(h.M, fog_restir_data.history);
					fog_ray hr = fog_previous_pixel_ray(q, history_b.w);
					float w_sum = 0.0;
					float M_c = c.M;
					out_res.s = c.s;
					float chosen_target = c.p;
					// the history's sample here, and the fresh sample at the history's pixel
					float pc_h = h.M > 0.0 ? luminance(fog_evaluate(r, h.s, true)) : 0.0;
					float ph_c = h.M > 0.0 && c.p > 0.0 ? luminance(fog_evaluate(hr, c.s, true)) : 0.0;
					float m_h = h.M * h.p / max(h.M * h.p + M_c * pc_h, 1e-30);
					float m_c = M_c * c.p / max(h.M * ph_c + M_c * c.p, 1e-30);
					fog_stream(out_res, w_sum, c.s, m_c * c.p * c.W);

					if (fog_stream(out_res, w_sum, h.s, m_h * pc_h * h.W)) chosen_target = pc_h;

					out_res.W = chosen_target > 0.0 ? w_sum / chosen_target : 0.0;
					out_res.p = chosen_target;
					out_res.M = M_c + h.M;
				}
			}

			imageStore(out_a, pos, fog_pack_a(out_res.s));
			imageStore(out_b, pos, vec4(out_res.W, out_res.M, out_res.p, r.t_max));
		}
	]],
}
local spatial_pass = {
	Name = "fog_restir_spatial",
	ComputePass = true,
	IsEnabled = fog_restir.IsPixel,
	StorageImages = {
		temporal_image("in_a", "rgba32ui", "readonly", "a", false),
		temporal_image("in_b", "rgba32f", "readonly", "b", false),
		spatial_image("out_a", "rgba32ui", "writeonly", "a", false),
		spatial_image("out_b", "rgba32f", "writeonly", "b", false),
		state_image("out_color", "rgba16f", "writeonly", "raw"),
	},
	UniformBuffers = {uniform(), scene_hits.GetRadianceCacheUniformBuffer()},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = pre_draw,
	OnDraw = function(self, cmd, fb, frame, desc)
		dispatch(self, cmd, fb, frame, desc)
		state.frames = state.frames + 1
	end,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. [[
		void main() {
			ivec2 pos = ivec2(gl_GlobalInvocationID.xy);

			if (any(greaterThanEqual(pos, ivec2(fog_restir_data.size)))) return;

			fog_seed(pos, 2u);
			vec4 center_b = imageLoad(in_b, pos);
			fog_reservoir c = fog_unpack(imageLoad(in_a, pos), center_b);
			fog_ray r = fog_pixel_ray_at(pos, center_b.w);
			int count = fog_restir_data.neighbours;
			fog_reservoir out_res = c;
			float w_sum = 0.0;
			float chosen_target = c.p;
			vec3 chosen_f = c.p > 0.0 ? fog_evaluate(r, c.s, true) : vec3(0.0);
			float m_c = count > 0 ? 0.0 : 1.0;
			float M = c.M;
			float angle = 6.28318530718 * fog_random();

			for (int k = 0; k < count; k++) {
				float radius = fog_restir_data.radius * sqrt((float(k) + fog_random()) / float(count));
				float a = angle + 2.39996323 * float(k);
				ivec2 q = pos + ivec2(round(vec2(cos(a), sin(a)) * radius));

				if (q == pos || any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, ivec2(fog_restir_data.size)))) {
					m_c += 1.0 / float(count);
					continue;
				}

				vec4 neighbour_b = imageLoad(in_b, q);
				fog_reservoir n = fog_unpack(imageLoad(in_a, q), neighbour_b);
				fog_ray nr = fog_pixel_ray_at(q, neighbour_b.w);
				vec3 f = n.M > 0.0 && n.W > 0.0 ? fog_evaluate(r, n.s, true) : vec3(0.0);
				float pc_n = luminance(f);
				float pn_c = c.p > 0.0 ? luminance(fog_evaluate(nr, c.s, true)) : 0.0;
				float M_share = c.M / float(count);
				float m_n = n.M * n.p / max(n.M * n.p + M_share * pc_n, 1e-30) / float(count);
				m_c += (c.p > 0.0 ? M_share * c.p / max(n.M * pn_c + M_share * c.p, 1e-30) : 1.0) / float(count);
				M += n.M;

				if (fog_stream(out_res, w_sum, n.s, m_n * pc_n * n.W)) {
					chosen_target = pc_n;
					chosen_f = f;
				}
			}

			if (fog_stream(out_res, w_sum, c.s, m_c * c.p * c.W)) {
				chosen_target = c.p;
				chosen_f = c.p > 0.0 ? fog_evaluate(r, c.s, true) : vec3(0.0);
			}

			out_res.W = chosen_target > 0.0 ? w_sum / chosen_target : 0.0;
			out_res.p = chosen_target;
			out_res.M = min(M, fog_restir_data.history);
			imageStore(out_a, pos, fog_pack_a(out_res.s));
			imageStore(out_b, pos, vec4(out_res.W, out_res.M, out_res.p, r.t_max));
			vec3 color = chosen_f * out_res.W;

			if (any(isnan(color)) || any(isinf(color))) color = vec3(0.0);

			imageStore(out_color, pos, vec4(min(color * get_pre_exposure(), vec3(65000.0)), r.t_max));
		}
	]],
}
local resolve_pass = {
	Name = "fog_restir_resolve",
	ComputePass = true,
	IsEnabled = fog_restir.IsPixel,
	StorageImages = {
		state_image("in_color", "rgba16f", "readonly", "raw"),
		spatial_image("in_a", "rgba32ui", "readonly", "a", false),
		image(
			"history",
			"rgba16f",
			"readonly",
			function()
				return state["accum" .. previous_index()]
			end
		),
		image(
			"out_history",
			"rgba16f",
			"writeonly",
			function()
				return state["accum" .. current_index()]
			end
		),
		image(
			"history_depth",
			"r32f",
			"readonly",
			function()
				return state["accum_depth" .. previous_index()]
			end
		),
		image(
			"out_history_depth",
			"r32f",
			"writeonly",
			function()
				return state["accum_depth" .. current_index()]
			end
		),
		state_image("out_color", "rgba16f", "writeonly", "color"),
	},
	UniformBuffers = {uniform(), scene_hits.GetRadianceCacheUniformBuffer()},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = pre_draw,
	OnDraw = dispatch,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. [[
		void main() {
			ivec2 pos = ivec2(gl_GlobalInvocationID.xy);
			ivec2 size = ivec2(fog_restir_data.size);

			if (any(greaterThanEqual(pos, size))) return;

			vec4 current = imageLoad(in_color, pos);
			vec3 mean = vec3(0.0);
			vec3 mean2 = vec3(0.0);
			float taps = 0.0;
			float depth_sum = 0.0;
			float depth_count = 0.0;

			vec3 wide = vec3(0.0);
			vec3 wide2 = vec3(0.0);
			float wide_taps = 0.0;

			for (int y = -2; y <= 2; y++) {
				for (int x = -2; x <= 2; x++) {
					ivec2 q = pos + ivec2(x, y);

					if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, size))) continue;

					vec3 v = imageLoad(in_color, q).rgb;
					wide += v;
					wide2 += v * v;
					wide_taps += 1.0;

					if (abs(x) > 1 || abs(y) > 1) continue;

					uvec4 a = imageLoad(in_a, q);

					if (a.y != FOG_RESTIR_EMPTY) {
						depth_sum += uintBitsToFloat(a.x);
						depth_count += 1.0;
					}

					mean += v;
					mean2 += v * v;
					taps += 1.0;
				}
			}

			// a lone pixel far above its neighbours is a rare sample that found the light through a gap: trimmed to what they spread to, or it lingers as a speck in the history
			vec3 around = (mean - current.rgb) / max(taps - 1.0, 1.0);
			vec3 around2 = (mean2 - current.rgb * current.rgb) / max(taps - 1.0, 1.0);
			current.rgb = min(current.rgb, around + 3.0 * sqrt(max(around2 - around * around, vec3(0.0))) + 1e-6);
			mean = (around * (taps - 1.0) + current.rgb) / taps;
			mean2 = (around2 * (taps - 1.0) + current.rgb * current.rgb) / taps;
			vec3 spread = sqrt(max(mean2 - mean * mean, vec3(0.0)));
			vec4 result = vec4(current.rgb, 1.0);

			if (fog_restir_data.history_valid != 0) {
				fog_ray r = fog_pixel_ray_at(pos, current.a);
				// the light of a ray is spread along it: reprojected through the depth its neighbours' samples sit at on average, one pixel's random sample depth smears the history
				vec3 anchor = r.origin + r.dir * (depth_count > 0.0 ? depth_sum / depth_count : min(current.a, 50.0));
				vec4 clip = fog_restir_data.prev_projection * fog_restir_data.prev_view * vec4(anchor, 1.0);
				vec2 prev = (clip.xy / clip.w * 0.5 + 0.5) * fog_restir_data.size - 0.5;

				if (clip.w > 0.0 && all(greaterThanEqual(prev, vec2(0.0))) && all(lessThan(prev, fog_restir_data.size - 1.0))) {
					ivec2 base = ivec2(floor(prev));
					vec2 f = prev - vec2(base);
					vec3 previous_origin = inverse(fog_restir_data.prev_view)[3].xyz;
					float expected = current.a + dot(r.origin - previous_origin, r.dir);
					vec4 kept = vec4(0.0);
					float weight = 0.0;

					for (int i = 0; i < 4; i++) {
						ivec2 offset = ivec2(i & 1, i >> 1);
						vec2 w2 = mix(1.0 - f, f, vec2(offset));
						float w = w2.x * w2.y;
						float depth = imageLoad(history_depth, base + offset).r;

						if (abs(depth - expected) > 0.1 * expected + 0.5) continue;

						kept += imageLoad(history, base + offset) * w;
						weight += w;
					}

					if (weight > 1e-3 && !any(isnan(kept)) && !any(isinf(kept))) {
						kept /= weight;
						float moved = length(prev + 0.5 - (vec2(pos) + 0.5));
						float frames = min(kept.a + 1.0, max(fog_restir_data.accumulate / (1.0 + 0.15 * moved), 1.0));
						vec3 wide_mean = wide / wide_taps;
						vec3 wide_spread = sqrt(max(wide2 / wide_taps - wide_mean * wide_mean, vec3(0.0)));
						vec3 clipped = clamp(kept.rgb, wide_mean - 1.5 * wide_spread, wide_mean + 1.5 * wide_spread);
						result = vec4(mix(clipped, current.rgb, 1.0 / frames), frames);
					}
				}
			}

			imageStore(out_history, pos, result);
			imageStore(out_history_depth, pos, vec4(current.a));
			imageStore(out_color, pos, vec4(result.rgb, current.a));
		}
	]],
}

do
	local last_view = {}

	local function view_changed()
		local camera = render3d.GetCamera()
		local p, r = camera:GetPosition(), camera:GetRotation()
		local key = {
			p.x,
			p.y,
			p.z,
			r.x,
			r.y,
			r.z,
			r.w,
			fog_restir.reference_bounces:Get(),
			state.width,
			state.height,
			#render3d.GetLights(),
			scene_emitters.GetActiveCount(),
		}
		local changed = false

		for i, v in ipairs(key) do
			if last_view[i] ~= v then changed = true end

			last_view[i] = v
		end

		return changed
	end

	function fog_restir.ResetReference()
		state.reference_count = 0
	end

	fog_restir.reference_pass = {
		Name = "fog_restir_reference",
		ComputePass = true,
		IsEnabled = function()
			return fog_restir.IsActive() and fog_restir.reference:Get() ~= "off"
		end,
		StorageImages = {
			state_image("accum", "rgba32f", nil, "reference"),
			state_image("out_color", "rgba16f", nil, "color"),
		},
		UniformBuffers = {uniform(), scene_hits.GetRadianceCacheUniformBuffer()},
		DescriptorSets = descriptor_sets(),
		StorageBuffers = {{binding_index = BINDING_EMITTERS}},
		OnPreDraw = function(self, cmd, frame, desc)
			pre_draw(self, cmd, frame, desc)

			if view_changed() then state.reference_count = 0 end
		end,
		OnDraw = function(self, cmd, fb, frame, desc)
			dispatch(self, cmd, fb, frame, desc)
			state.reference_count = (state.reference_count or 0) + fog_restir.reference_samples:Get()
		end,
		CustomDeclarations = DECLARATIONS,
		Shader = COMMON_GLSL .. [[
			void fog_reference_medium(vec3 x, out vec3 extinction, out vec3 fog_s, out vec3 mie_s, out vec3 rayleigh_s) {
				vec3 air_extinction;
				fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
				extinction = ground_fog_extinction(get_atmosphere_camera_origin(x)) * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER * GROUND_FOG_TINT + air_extinction;
			}

			float fog_reference_majorant(vec3 camera) {
				float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
				vec3 ground = get_atmosphere_camera_origin(vec3(camera.x, min(camera.y, 0.0) - 50.0, camera.z));
				vec3 tint = GROUND_FOG_TINT;
				float fog = (ATMOSPHERE_GROUND_FOG_EXTINCTION * (1.0 + GROUND_FOG_NOISE_DENSITY) + ATMOSPHERE_PRECIPITATION_EXTINCTION) * per_meter * max(max(tint.r, tint.g), tint.b);
				vec3 air = (MIE_BETA_EXT * mie_density(ground) + RAYLEIGH_BETA * rayleigh_density(ground)) * per_meter;
				return 1.05 * (fog + max(max(air.r, air.g), air.b)) + 1e-9;
			}

			vec3 fog_reference_transmittance(vec3 origin, vec3 dir, float dist, float majorant) {
				vec3 transmittance = vec3(1.0);
				float t = 0.0;

				for (int i = 0; i < 4096; i++) {
					t -= log(1.0 - fog_random()) / majorant;

					if (t >= dist) break;

					vec3 extinction;
					vec3 fog_s;
					vec3 mie_s;
					vec3 rayleigh_s;
					fog_reference_medium(origin + dir * t, extinction, fog_s, mie_s, rayleigh_s);
					transmittance *= max(1.0 - extinction / majorant, vec3(0.0));

					if (max(max(transmittance.r, transmittance.g), transmittance.b) < 1e-4) return vec3(0.0);
				}

				return transmittance;
			}

			vec3 fog_reference_phase(float mu, vec3 fog_s, vec3 mie_s, vec3 rayleigh_s) {
				return fog_s * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_s * mie_phase(mu) + rayleigh_s * phase_rayleigh(mu);
			}

			vec3 fog_reference_sample_hg(vec3 forward, float g) {
				float u = fog_random();
				float cos_theta;

				if (abs(g) < 1e-3) {
					cos_theta = 1.0 - 2.0 * u;
				} else {
					float square = (1.0 - g * g) / (1.0 - g + 2.0 * g * u);
					cos_theta = (1.0 + g * g - square * square) / (2.0 * g);
				}

				float sin_theta = sqrt(max(1.0 - cos_theta * cos_theta, 0.0));
				float phi = 6.28318530718 * fog_random();
				vec3 t = normalize(abs(forward.y) < 0.99 ? cross(forward, vec3(0.0, 1.0, 0.0)) : cross(forward, vec3(1.0, 0.0, 0.0)));
				vec3 b = cross(forward, t);
				return normalize(t * (sin_theta * cos(phi)) + b * (sin_theta * sin(phi)) + forward * cos_theta);
			}

			vec3 fog_reference_light(vec3 x, vec3 dir, vec3 fog_s, vec3 mie_s, vec3 rayleigh_s, float majorant) {
				fog_ray r;
				r.origin = x;
				r.dir = dir;
				r.uv = vec2(0.5);
				r.t_max = FOG_RESTIR_FAR;
				float scatter = luminance(fog_s + mie_s + rayleigh_s);
				float local_sum = 0.0;
				uint local_pick = FOG_RESTIR_EMPTY;
				float local_weight = 0.0;
				int light_cell = light_grid_cell(x);

				for (int word = 0; word < light_grid_words(fog_restir_data.light_count); word++) {
					uint bits = light_grid_word(light_cell, word, fog_restir_data.light_count);

					while (bits != 0u) {
						int i = word * 32 + findLSB(bits);
						bits &= bits - 1u;
						vec3 radiance;
						vec3 L;
						float dist;
						vec3 shadow_target;

						if (!fog_light(fog_sample(0.0, uint(i), vec2(0.5)), x, radiance, L, dist, shadow_target)) continue;

						float w = luminance(radiance * fog_reference_phase(dot(dir, L), fog_s, mie_s, rayleigh_s));

						if (!(w > 0.0)) continue;

						local_sum += w;

						if (fog_random() * local_sum < w) {
							local_pick = uint(i);
							local_weight = w;
						}
					}
				}

				float emitter_estimate = fog_restir_data.emitter_count > 0 ? emitter_bound(x, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS) * scatter / (4.0 * PI) : 0.0;

				if (!(emitter_estimate + local_sum > 0.0)) return vec3(0.0);

				float emitter_share = emitter_estimate / (emitter_estimate + local_sum);
				fog_sample s;
				s.t = 0.0;
				s.uv = vec2(fog_random(), fog_random());
				float pdf;

				if (fog_random() < emitter_share) {
					float tree_pdf;
					int e = emitter_tree_pick(fog_random(), fog_rng, fog_random() < 0.5, x, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS, tree_pdf);

					if (e < 0 || !(tree_pdf > 0.0)) return vec3(0.0);

					if (s.uv.x + s.uv.y > 1.0) s.uv = 1.0 - s.uv;

					s.code = uint(e) | FOG_RESTIR_EMITTER;
					scene_triangle tri = scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED);
					pdf = emitter_share * tree_pdf / max(0.5 * length(cross(tri.e1, tri.e2)), 1e-12);
				} else {
					if (local_pick == FOG_RESTIR_EMPTY) return vec3(0.0);

					s.code = local_pick;
					pdf = (1.0 - emitter_share) * local_weight / local_sum;
				}

				vec3 radiance;
				vec3 L;
				float dist;
				vec3 shadow_target;

				if (!fog_light(s, x, radiance, L, dist, shadow_target)) return vec3(0.0);

				vec3 to_target = shadow_target - x;
				float target_dist = length(to_target);

				if (target_dist > 1e-4 && !scene_hit_visible(x, to_target / target_dist, max(target_dist - max(0.01, target_dist * 0.002), 0.0))) return vec3(0.0);

				return radiance * fog_reference_phase(dot(dir, L), fog_s, mie_s, rayleigh_s) * fog_reference_transmittance(x, L, dist, majorant) / pdf;
			}

			vec3 fog_reference_path(fog_ray camera_ray, float majorant) {
				vec3 radiance = vec3(0.0);
				vec3 throughput = vec3(1.0);
				vec3 origin = camera_ray.origin;
				vec3 dir = camera_ray.dir;
				float segment = camera_ray.t_max;

				for (int bounce = 0; bounce < fog_restir_data.reference_bounces; bounce++) {
					float t = 0.0;
					bool collided = false;
					vec3 x;
					vec3 fog_s;
					vec3 mie_s;
					vec3 rayleigh_s;

					for (int i = 0; i < 4096; i++) {
						t -= log(1.0 - fog_random()) / majorant;

						if (t >= segment) break;

						x = origin + dir * t;
						vec3 extinction;
						fog_reference_medium(x, extinction, fog_s, mie_s, rayleigh_s);
						float real = clamp(max(max(extinction.r, extinction.g), extinction.b) / majorant, 0.0, 1.0);

						if (fog_random() < real) {
							throughput /= majorant * real;
							collided = true;
							break;
						}

						throughput *= max(vec3(majorant) - extinction, vec3(0.0)) / (majorant * (1.0 - real));
					}

					if (!collided) break;

					radiance += throughput * fog_reference_light(x, dir, fog_s, mie_s, rayleigh_s, majorant);
					float fog_w = luminance(fog_s);
					float mie_w = luminance(mie_s);
					float rayleigh_w = luminance(rayleigh_s);
					float total = fog_w + mie_w + rayleigh_w;

					if (!(total > 0.0)) break;

					float pick = fog_random() * total;
					vec3 next = pick < fog_w ? fog_reference_sample_hg(dir, GROUND_FOG_MIE_G) : (pick < fog_w + mie_w ? fog_reference_sample_hg(dir, MIE_G) : fog_reference_sample_hg(dir, 0.0));
					float mu = dot(dir, next);
					float pdf = (fog_w * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_w * phase_henyey_greenstein(mu, MIE_G) + rayleigh_w / (4.0 * PI)) / total;

					if (!(pdf > 0.0)) break;

					throughput *= fog_reference_phase(mu, fog_s, mie_s, rayleigh_s) / pdf;

					if (bounce >= 3) {
						float survive = clamp(max(max(throughput.r, throughput.g), throughput.b), 0.05, 0.95);

						if (fog_random() >= survive) break;

						throughput /= survive;
					}

					origin = x;
					dir = next;
					segment = scene_hit_distance(origin, dir, FOG_RESTIR_FAR);
				}

				return radiance;
			}

			void main() {
				ivec2 pos = ivec2(gl_GlobalInvocationID.xy);

				if (any(greaterThanEqual(pos, ivec2(fog_restir_data.size)))) return;

				vec4 shown = imageLoad(out_color, pos);
				fog_ray r = fog_pixel_ray_at(pos, shown.a);
				float majorant = fog_reference_majorant(r.origin);
				vec3 sum = vec3(0.0);

				for (int k = 0; k < fog_restir_data.reference_samples; k++) {
					uvec3 h = pcg3d(uvec3(uvec2(pos), uint(fog_restir_data.reference_count + k) * 7919u + 13u));
					fog_rng = h.x ^ h.y ^ h.z;
					sum += fog_reference_path(r, majorant);
				}

				if (any(isnan(sum)) || any(isinf(sum))) sum = vec3(0.0);

				vec4 mean = fog_restir_data.reference_count > 0 ? imageLoad(accum, pos) : vec4(0.0);
				float count = mean.a + float(fog_restir_data.reference_samples);
				mean = vec4(mean.rgb + (sum - mean.rgb * float(fog_restir_data.reference_samples)) / count, count);
				imageStore(accum, pos, mean);

				if (fog_restir_data.reference_show != 0) imageStore(out_color, pos, vec4(min(mean.rgb * get_pre_exposure(), vec3(65000.0)), shown.a));
			}
		]],
	}
end

local FROXEL_GLSL = [[
		// s.t is the share of the froxel's depth its point sat at: near a surface the point is pulled in front of it, and last frame's point has to be rebuilt where it was
		struct froxel_reservoir {
			fog_sample s;
			float W;
			float M;
			float p;
		};

		// the light's uv is kept at 10 bits, so a candidate is quantized before its target is evaluated: the same sample gives the same target every frame
		vec2 froxel_quantize(vec2 uv) {
			return (floor(clamp(uv, vec2(0.0), vec2(0.99999)) * 1024.0) + 0.5) / 1024.0;
		}

		uvec4 froxel_pack(froxel_reservoir r) {
			uvec2 q = uvec2(r.s.uv * 1024.0);
			uint depth_share = uint(round(clamp(r.s.t, 0.0, 1.0) * 255.0));
			return uvec4(r.s.code, q.x | (q.y << 10u) | (uint(min(r.M, 15.0)) << 20u) | (depth_share << 24u), floatBitsToUint(r.W), floatBitsToUint(r.p));
		}

		froxel_reservoir froxel_unpack(uvec4 a) {
			froxel_reservoir r;
			r.s = fog_sample(float(a.y >> 24u) / 255.0, a.x, (vec2(a.y & 1023u, (a.y >> 10u) & 1023u) + 0.5) / 1024.0);
			r.M = float((a.y >> 20u) & 15u);
			r.W = uintBitsToFloat(a.z);
			r.p = uintBitsToFloat(a.w);
			return r;
		}

		bool froxel_stream(inout froxel_reservoir r, inout float w_sum, fog_sample s, float w) {
			if (!(w > 0.0)) return false;

			w_sum += w;

			if (fog_random() * w_sum < w) {
				r.s = s;
				return true;
			}

			return false;
		}

		vec3 froxel_jitter(ivec3 cell, uint frame) {
			uvec3 h = pcg3d(uvec3(uvec2(cell.xy), uint(cell.z) + frame * 128u));
			return vec3(h & 0xffffu) / 65535.0 - 0.5;
		}

		vec3 froxel_view_dir(vec2 uv, mat4 inv_projection) {
			vec4 p = inv_projection * vec4(uv * 2.0 - 1.0, 0.0, 1.0);
			return p.xyz / -p.z;
		}

		vec2 froxel_uv(ivec3 cell, vec3 jitter) {
			return (vec2(cell.xy) + 0.5 + jitter.xy) * fog_restir_data.froxel_divisor / fog_restir_data.froxel_size;
		}

		// the in-scatter at x toward the camera at origin, as a luminance target
		vec3 froxel_target(vec3 x, vec3 origin, fog_sample s, bool shadowed) {
			return fog_inscatter(x, normalize(x - origin), s, fog_camera_transmittance(x), shadowed);
		}

]]
-- a reservoir per froxel at half the grid's width and height: fresh candidates at its world position, pairwise MIS with last frame's reservoir at the same place (shadowed targets), then its light
fog_restir.froxel_pass = {
	Name = "fog_restir_froxels",
	ComputePass = true,
	IsEnabled = fog_restir.IsFroxel,
	StorageImages = {
		{
			Name = "history_a",
			Format = "rgba32ui",
			Access = "readonly",
			Type = "uimage3D",
			DstStage = "compute",
			GetTexture = function()
				return state["froxel_a" .. previous_index()]
			end,
		},
		{
			Name = "out_a",
			Format = "rgba32ui",
			Access = "writeonly",
			Type = "uimage3D",
			DstStage = "compute",
			GetTexture = function()
				return state["froxel_a" .. current_index()]
			end,
		},
		{
			Name = "out_light",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state["froxel_light" .. current_index()]
			end,
		},
		{
			Name = "out_local",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state.froxel_local
			end,
		},
		{
			Name = "out_sum",
			Format = "rg32f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state["froxel_sum" .. current_index()]
			end,
		},
	},
	SampledImages = {
		{
			Name = "tile_depth",
			GetDescriptor = function()
				return {froxels.depth:GetView(), froxels.depth_sampler}
			end,
		},
		{
			Name = "history_light",
			Type = "sampler3D",
			GetDescriptor = function()
				return fog_restir.GetFroxelDescriptor("froxel_light", true)
			end,
		},
		{
			Name = "history_sum",
			Type = "sampler3D",
			GetDescriptor = function()
				return fog_restir.GetFroxelDescriptor("froxel_sum", true)
			end,
		},
	},
	UniformBuffers = {uniform(), scene_hits.GetRadianceCacheUniformBuffer()},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = function(self, cmd, frame, desc)
		fog_restir.EnsureFroxelResources()
		pre_draw(self, cmd, frame, desc)
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(
			cmd,
			state.froxel_light1:GetWidth(),
			state.froxel_light1:GetHeight(),
			froxel_fog.SLICES,
			desc,
			self.dynamic_offsets
		)
		state.froxel_frames = state.froxel_frames + 1
	end,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. FROXEL_GLSL .. [[
		void main() {
			ivec3 cell = ivec3(gl_GlobalInvocationID);
			ivec3 size = imageSize(out_a);

			if (any(greaterThanEqual(cell, size))) return;

			uint frame = uint(fog_restir_data.frame);
			uvec3 h = pcg3d(uvec3(uvec2(cell.xy), uint(cell.z) + frame * 128u + 7u));
			fog_rng = h.x ^ h.y ^ h.z;
			vec3 jitter = froxel_jitter(cell, frame);
			vec2 uv = froxel_uv(cell, jitter);
			ivec2 column = clamp(ivec2(uv * fog_restir_data.froxel_size), ivec2(0), ivec2(fog_restir_data.froxel_size) - 1);
			float surface = texelFetch(tile_depth, column, 0).r;
			froxel_reservoir c = froxel_reservoir(fog_sample(1.0, FOG_RESTIR_EMPTY, vec2(0.5)), 0.0, 0.0, 0.0);

			if (froxel_slice_depth(float(cell.z) - 2.0) > surface * 1.1) {
				imageStore(out_a, cell, froxel_pack(c));
				imageStore(out_light, cell, vec4(0.0));
				imageStore(out_local, cell, vec4(0.0));
				imageStore(out_sum, cell, vec4(0.0, uintBitsToFloat(FOG_RESTIR_EMPTY), 0.0, 0.0));
				return;
			}

			vec3 origin = fog_restir_data.camera_position.xyz;
			vec3 view_dir = froxel_view_dir(uv, fog_restir_data.froxel_inv_projection);
			float slice_depth = froxel_slice_depth(float(cell.z) + 0.5 + jitter.z);
			float depth_share = round(min(froxel_surface_limit(surface) / slice_depth, 1.0) * 255.0) / 255.0;
			vec3 x = (fog_restir_data.inv_view * vec4(view_dir * slice_depth * depth_share, 1.0)).xyz;
			vec3 dir = normalize(x - origin);
			vec3 fog_s;
			vec3 mie_s;
			vec3 rayleigh_s;
			vec3 air_extinction;
			fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
			float scatter = luminance(fog_s + mie_s + rayleigh_s);
			float w_sum = 0.0;
			float chosen_target = 0.0;
			int count = fog_restir_data.candidates;
			// local lights are few per cell: each is evaluated with its own shadow ray, so a froxel that forgot its history after a light moved shows that light at once, where a random pick among them shows whichever it drew (often one that is shadowed here) and the froxel goes dark for a frame
			vec3 local_light = vec3(0.0);
			uint dominant = FOG_RESTIR_EMPTY;
			float dominant_light = 0.0;

			if (scatter > 0.0) {
				int light_cell = light_grid_cell(x);

				for (int word = 0; word < light_grid_words(fog_restir_data.light_count); word++) {
					uint bits = light_grid_word(light_cell, word, fog_restir_data.light_count);

					while (bits != 0u) {
						int i = word * 32 + findLSB(bits);
						bits &= bits - 1u;
						vec3 f = froxel_target(x, origin, fog_sample(1.0, uint(i), vec2(fog_random(), fog_random())), true);
						local_light += f;

						if (luminance(f) > dominant_light) {
							dominant_light = luminance(f);
							dominant = uint(i);
						}
					}
				}

				for (int k = 0; k < (fog_restir_data.emitter_count > 0 ? count : 0); k++) {
					fog_sample s;
					s.t = 1.0;
					s.uv = vec2(fog_random(), fog_random());
					float tree_pdf;
					int e = emitter_tree_pick(fog_random(), fog_rng, fog_random() < 0.5, x, vec3(0.0), FOG_RESTIR_EMITTER_RADIUS, tree_pdf);

					if (e < 0 || !(tree_pdf > 0.0)) continue;

					if (s.uv.x + s.uv.y > 1.0) s.uv = 1.0 - s.uv;

					s.code = uint(e) | FOG_RESTIR_EMITTER;
					s.uv = froxel_quantize(s.uv);
					float target = luminance(froxel_target(x, origin, s, false));

					if (froxel_stream(c, w_sum, s, target / (float(count) * tree_pdf / fog_emitter_area(e)))) chosen_target = target;
				}
			}

			c.M = 1.0;
			vec3 chosen_f = vec3(0.0);

			if (chosen_target > 0.0) {
				chosen_f = froxel_target(x, origin, c.s, true);
				c.p = luminance(chosen_f);
				c.W = c.p > 0.0 ? w_sum / chosen_target : 0.0;
			}

			froxel_reservoir out_res = c;
			float change = 0.0;

			if (fog_restir_data.froxel_history_valid != 0) {
				vec4 clip = fog_restir_data.prev_projection * fog_restir_data.prev_view * vec4(x, 1.0);
				vec3 previous = vec3((clip.xy / clip.w * 0.5 + 0.5) * vec2(size.xy), froxel_slice_coord(clip.w));
				ivec3 q = ivec3(floor(previous));

				if (clip.w > 0.0 && all(greaterThanEqual(q, ivec3(0))) && all(lessThan(q, size))) {
					froxel_reservoir hr = froxel_unpack(imageLoad(history_a, q));
					// where the history reservoir sat last frame: its cell's jittered point seen by the previous camera
					vec3 prev_jitter = froxel_jitter(q, (frame + 65535u) % 65536u);
					mat4 prev_inv_view = inverse(fog_restir_data.prev_view);
					vec3 prev_x = (prev_inv_view * vec4(froxel_view_dir(froxel_uv(q, prev_jitter), fog_restir_data.froxel_prev_inv_projection) * froxel_slice_depth(float(q.z) + 0.5 + prev_jitter.z) * hr.s.t, 1.0)).xyz;
					vec3 prev_origin = prev_inv_view[3].xyz;
					if (hr.s.code != FOG_RESTIR_EMPTY && hr.M > 0.0) {
						hr.M = min(hr.M, fog_restir_data.froxel_history);
						vec3 f_h = froxel_target(x, origin, hr.s, true);
						float pc_h = luminance(f_h);
						float ph_c = c.p > 0.0 ? luminance(froxel_target(prev_x, prev_origin, c.s, true)) : 0.0;
						// last frame's sample where it was, under this frame's lights: a light that moved, turned or changed shows as a difference, and the accumulated light forgets it
						float ph_h = luminance(froxel_target(prev_x, prev_origin, hr.s, true));
						change = max(change, abs(ph_h - hr.p) / max(max(ph_h, hr.p), 1e-30));
						float m_h = hr.M * hr.p / max(hr.M * hr.p + c.M * pc_h, 1e-30);
						float m_c = c.p > 0.0 ? c.M * c.p / max(hr.M * ph_c + c.M * c.p, 1e-30) : 0.0;
						w_sum = 0.0;
						out_res.s = c.s;
						chosen_target = c.p;
						froxel_stream(out_res, w_sum, c.s, m_c * c.p * c.W);

						if (froxel_stream(out_res, w_sum, hr.s, m_h * pc_h * hr.W)) {
							chosen_target = pc_h;
							chosen_f = f_h;
						}

						out_res.W = chosen_target > 0.0 ? w_sum / chosen_target : 0.0;
						out_res.p = chosen_target;
						out_res.M = c.M + hr.M;
					}
				}
			}

			vec3 light = chosen_f * out_res.W;

			if (any(isnan(light)) || any(isinf(light))) light = vec3(0.0);

			if (any(isnan(local_light)) || any(isinf(local_light))) local_light = vec3(0.0);

			float frames = 1.0;
			// reprojected from the froxel's centre, not its jittered point: a still camera then reads the history texel itself, where a jittered lookup blends its neighbours in every frame and blurs the light more with every frame it is kept
			vec2 centre_uv = froxel_uv(cell, vec3(0.0));
			vec3 centre = (fog_restir_data.inv_view * vec4(froxel_view_dir(centre_uv, fog_restir_data.froxel_inv_projection) * froxel_slice_depth(float(cell.z) + 0.5), 1.0)).xyz;
			// all local lights at the centre, unshadowed, against what they gave there last frame, read where the history is read: a moving or turning light shows whichever light the reservoir holds, where the sample alone misses a light it did not pick or that was shadowed
			vec3 centre_fog_s;
			vec3 centre_mie_s;
			vec3 centre_rayleigh_s;
			vec3 centre_air_extinction;
			fog_media(centre, centre_fog_s, centre_mie_s, centre_rayleigh_s, centre_air_extinction);
			uint unused_pick;
			float unused_weight;
			float lights_centre = fog_local_lights(normalize(centre - origin), centre, centre_fog_s, centre_mie_s, centre_rayleigh_s, false, unused_pick, unused_weight);

			if (fog_restir_data.froxel_history_valid != 0) {
				vec4 clip = fog_restir_data.prev_projection * fog_restir_data.prev_view * vec4(centre, 1.0);
				vec3 previous = vec3(clip.xy / clip.w * 0.5 + 0.5, froxel_slice_coord(clip.w) / FROXEL_SLICES);

				if (clip.w > 0.0 && all(greaterThanEqual(previous, vec3(0.0))) && all(lessThanEqual(previous, vec3(1.0)))) {
					// the cells around weighed by position only, and the fewest frames among them: weighed by their frames, a cell that just forgot a moved light is outvoted by neighbours that still hold it, and the old light flows back in
					vec3 history_coord = previous * vec3(size) - 0.5;
					ivec3 history_base = ivec3(floor(history_coord));
					vec3 history_f = history_coord - vec3(history_base);
					vec3 history_light_sum = vec3(0.0);
					float history_weight = 0.0;
					float history_frames = 1e9;

					for (int i = 0; i < 8; i++) {
						ivec3 corner = ivec3(i & 1, (i >> 1) & 1, i >> 2);
						vec4 h = texelFetch(history_light, clamp(history_base + corner, ivec3(0), size - 1), 0);

						if (!(h.a > 0.0)) continue;

						vec3 w3 = mix(1.0 - history_f, history_f, vec3(corner));
						float w = w3.x * w3.y * w3.z;

						if (!(w > 0.01)) continue;

						history_light_sum += h.rgb * w;
						history_weight += w;
						history_frames = min(history_frames, h.a);
					}

					if (history_weight > 1e-4) {
						vec3 history = history_light_sum / history_weight;
						// the nearest of last frame's cells at its own centre, now and then: across a cone's or a shaft's edge last frame's totals interpolated to this point differ from the total here, and a moving camera would read as a changing light
						ivec3 nearest = clamp(ivec3(floor(history_coord + 0.5)), ivec3(0), size - 1);
						mat4 prev_inv_view = inverse(fog_restir_data.prev_view);
						vec3 nearest_point = (prev_inv_view * vec4(froxel_view_dir(froxel_uv(nearest, vec3(0.0)), fog_restir_data.froxel_prev_inv_projection) * froxel_slice_depth(float(nearest.z) + 0.5), 1.0)).xyz;
						vec3 nearest_fog_s;
						vec3 nearest_mie_s;
						vec3 nearest_rayleigh_s;
						vec3 nearest_air_extinction;
						fog_media(nearest_point, nearest_fog_s, nearest_mie_s, nearest_rayleigh_s, nearest_air_extinction);
						float lights_now = fog_local_lights(normalize(nearest_point - prev_inv_view[3].xyz), nearest_point, nearest_fog_s, nearest_mie_s, nearest_rayleigh_s, false, unused_pick, unused_weight);
						float lights_then = texelFetch(history_sum, nearest, 0).r;
						// measured against the light this froxel holds, not the total: a bright light that is mostly shadowed here (a lamp inside its housing) would otherwise hide a beam that moved
						change = max(change, abs(lights_now - lights_then) / max(max(luminance(history), luminance(light)) + luminance(local_light), 1e-30));
						frames = max(min(min(history_frames + 1.0, fog_restir_data.froxel_accumulate), 1.0 / (fog_restir_data.froxel_response * change)), 1.0);
						light = mix(history, light, 1.0 / frames);
					}
				}
			}

			out_res.s.t = depth_share;
			imageStore(out_a, cell, froxel_pack(out_res));
			// the history holds the emitters' light only: the local lights are exact each frame and a moving one is never carried over
			imageStore(out_light, cell, vec4(min(light, vec3(65000.0)), frames));
			imageStore(out_local, cell, vec4(min(local_light, vec3(65000.0)), 1.0));
			imageStore(out_sum, cell, vec4(lights_centre, uintBitsToFloat(dominant), 0.0, 0.0));
		}
	]],
}
-- filters each froxel's light along the line to its reservoir's light: how much of the light gets through stays the same along that line until something blocks it, so a shaft keeps its edge
fog_restir.froxel_filter_pass = {
	Name = "fog_restir_froxel_filter",
	ComputePass = true,
	IsEnabled = fog_restir.IsFroxel,
	StorageImages = {
		{
			Name = "in_a",
			Format = "rgba32ui",
			Access = "readonly",
			Type = "uimage3D",
			DstStage = "compute",
			GetTexture = function()
				return state["froxel_a" .. current_index()]
			end,
		},
		{
			Name = "out_filtered",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state.froxel_filtered
			end,
		},
	},
	SampledImages = {
		{
			Name = "light_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return fog_restir.GetFroxelDescriptor("froxel_light", false)
			end,
		},
		{
			Name = "local_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				fog_restir.EnsureFroxelResources()
				return {state.froxel_local:GetView(), state.froxel_light_sampler}
			end,
		},
		{
			Name = "sum_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return fog_restir.GetFroxelDescriptor("froxel_sum", false)
			end,
		},
	},
	UniformBuffers = {uniform(), scene_hits.GetRadianceCacheUniformBuffer()},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = function(self, cmd, frame, desc)
		fog_restir.EnsureFroxelResources()
		pre_draw(self, cmd, frame, desc)
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(
			cmd,
			state.froxel_filtered:GetWidth(),
			state.froxel_filtered:GetHeight(),
			froxel_fog.SLICES,
			desc,
			self.dynamic_offsets
		)
	end,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. FROXEL_GLSL .. [[
		void main() {
			ivec3 cell = ivec3(gl_GlobalInvocationID);
			ivec3 size = imageSize(out_filtered);

			if (any(greaterThanEqual(cell, size))) return;

			vec4 shadowed = texelFetch(light_volume, cell, 0);
			shadowed.rgb += texelFetch(local_volume, cell, 0).rgb;
			froxel_reservoir r = froxel_unpack(imageLoad(in_a, cell));
			uint dominant = floatBitsToUint(texelFetch(sum_volume, cell, 0).g);

			// the line to the light that gives most here: the brightest local light, or the reservoir's emitter where none reaches
			if (dominant != FOG_RESTIR_EMPTY) r.s.code = dominant;
			vec2 uv = froxel_uv(cell, vec3(0.0));
			vec3 view_dir = froxel_view_dir(uv, fog_restir_data.froxel_inv_projection);
			float depth = froxel_slice_depth(float(cell.z) + 0.5) * r.s.t;
			vec3 origin = fog_restir_data.camera_position.xyz;
			vec3 x = (fog_restir_data.inv_view * vec4(view_dir * depth, 1.0)).xyz;
			vec3 radiance;
			vec3 L;
			float dist;
			vec3 shadow_target;

			if (fog_restir_data.froxel_filter <= 0 || !(shadowed.a > 0.0) || !fog_light(r.s, x, radiance, L, dist, shadow_target)) {
				imageStore(out_filtered, cell, vec4(shadowed.rgb * shadowed.a, shadowed.a));
				return;
			}

			vec3 fog_s;
			vec3 mie_s;
			vec3 rayleigh_s;
			vec3 air_extinction;
			fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
			// the light's own falloff, cone and phase at a point on the line, with the medium's extinction taken as here: smooth and exact, it carries a step's shadowed light to this froxel
			float extinction = luminance(air_extinction + fog_s / max(luminance(GROUND_FOG_ALBEDO), 1e-3));
			float here = luminance(radiance * fog_phase(dot(normalize(x - origin), L), fog_s, mie_s, rayleigh_s));

			if (!(here > 0.0)) {
				imageStore(out_filtered, cell, vec4(shadowed.rgb * shadowed.a, shadowed.a));
				return;
			}

			// one froxel's width at this depth, the step along the line
			float step_length = max(length(froxel_view_dir(froxel_uv(cell + ivec3(1, 0, 0), vec3(0.0)), fog_restir_data.froxel_inv_projection) - view_dir) * depth, 1e-3);
			mat4 view_projection = fog_restir_data.projection * fog_restir_data.view;
			float taps = float(fog_restir_data.froxel_filter);
			vec3 sum_shadowed = shadowed.rgb;
			float sum_exact = here;

			for (int k = 1; k <= fog_restir_data.froxel_filter; k++) {
				float w = exp(-2.0 * float(k * k) / (taps * taps));

				for (int side = -1; side <= 1; side += 2) {
					float t = float(k * side) * step_length;

					if (t > 0.9 * dist) continue;

					vec3 p = x + L * t;
					vec4 clip = view_projection * vec4(p, 1.0);

					if (!(clip.w > 0.0)) continue;

					vec3 coord = vec3(clip.xy / clip.w * 0.5 + 0.5, froxel_slice_coord(clip.w) / FROXEL_SLICES);

					if (any(lessThan(coord, vec3(0.0))) || any(greaterThan(coord, vec3(1.0)))) continue;

					// the nearest cell, not a blend: cells behind a surface hold no light, and a blend that takes them in darkens the steps near geometry while the exact light beside them does not
					ivec3 tap = clamp(ivec3(coord * vec3(size)), ivec3(0), size - 1);
					vec4 a = texelFetch(light_volume, tap, 0);
					a.rgb += texelFetch(local_volume, tap, 0).rgb;
					vec3 p_radiance;
					vec3 p_L;
					float p_dist;
					vec3 p_target;

					if (!(a.a > 0.0) || !fog_light(r.s, p, p_radiance, p_L, p_dist, p_target)) continue;

					vec3 p_fog_s;
					vec3 p_mie_s;
					vec3 p_rayleigh_s;
					vec3 p_air_extinction;
					fog_media(p, p_fog_s, p_mie_s, p_rayleigh_s, p_air_extinction);
					float exact = luminance(p_radiance * fog_phase(dot(normalize(p - origin), p_L), p_fog_s, p_mie_s, p_rayleigh_s)) * exp(extinction * t);

					if (!(exact > 0.0)) continue;

					sum_shadowed += a.rgb * w;
					sum_exact += exact * w;
				}
			}

			// within a few froxels of its light the light changes across one froxel: the froxel's light is its mean over the froxel and no longer matches the exact light at its point
			vec3 light = mix(shadowed.rgb, sum_shadowed * (here / sum_exact), smoothstep(4.0, 16.0, dist / step_length));

			if (any(isnan(light)) || any(isinf(light))) light = shadowed.rgb;

			imageStore(out_filtered, cell, vec4(min(light * shadowed.a, vec3(65000.0)), shadowed.a));
		}
	]],
}
fog_restir.pipelines = {
	initial_pass,
	temporal_pass,
	spatial_pass,
	resolve_pass,
	fog_restir.reference_pass,
}

function fog_restir.GetCompositeGLSL(block)
	return [[
		vec3 fog_restir_inscatter(vec2 uv, float hit_distance) {
			if (]] .. block .. [[.fog_restir_tex < 0) return vec3(0.0);

			float target = hit_distance < 0.0 ? ]] .. string.format("%.1f", fog_restir.FAR) .. [[ : min(hit_distance, ]] .. string.format("%.1f", fog_restir.FAR) .. [[);
			vec2 size = vec2(textureSize(TEXTURE(]] .. block .. [[.fog_restir_tex), 0));
			vec2 p = uv * size - 0.5;
			vec2 base = floor(p);
			vec2 f = p - base;
			vec3 sum = vec3(0.0);
			float total = 0.0;

			for (int i = 0; i < 4; i++) {
				vec2 corner = vec2(i & 1, i >> 1);
				vec4 v = texelFetch(TEXTURE(]] .. block .. [[.fog_restir_tex), ivec2(clamp(base + corner, vec2(0.0), size - 1.0)), 0);
				vec2 w2 = mix(1.0 - f, f, corner);
				float w = w2.x * w2.y * exp(-abs(v.a - target) / max(0.05 * target, 0.05)) + 1e-6;
				sum += v.rgb * w;
				total += w;
			}

			return sum / total;
		}
	]]
end

function fog_restir.WriteCompositeBlock(self, block, key)
	block[key] = (
			fog_restir.IsPixel() or
			fog_restir.IsActive() and
			fog_restir.reference:Get() == "show"
		)
		and
		state.color and
		self:GetTextureIndex(state.color) or
		-1
end

return fog_restir
