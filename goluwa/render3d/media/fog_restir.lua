local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local Texture = import("goluwa/render/texture.lua")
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
	help = "local lights and emitters light the fog per pixel by volumetric ReSTIR (a distance along the view ray and a point on a light per pixel, reused over frames and neighbours) instead of in the froxels. needs ray queries",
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
pvars.EndGroup()
fog_restir.FAR = 10000
local state = {width = 0, height = 0, frames = 0}
fog_restir.state = state

function fog_restir.IsActive()
	return fog_restir.enabled:Get() and render.GetDevice().ray_query_supported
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
	{"temporal_a", "r32g32b32a32_uint"},
	{"temporal_b", "r32g32b32a32_sfloat"},
	{"spatial_a1", "r32g32b32a32_uint"},
	{"spatial_b1", "r32g32b32a32_sfloat"},
	{"spatial_a2", "r32g32b32a32_uint"},
	{"spatial_b2", "r32g32b32a32_sfloat"},
	{"raw", "r16g16b16a16_sfloat"},
	{"accum1", "r16g16b16a16_sfloat"},
	{"accum2", "r16g16b16a16_sfloat"},
	{"color", "r16g16b16a16_sfloat"},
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

	// the sample's contribution to the ray's in-scatter, as radiance at the camera
	vec3 fog_evaluate(fog_ray r, fog_sample s, bool shadowed) {
		if (s.code == FOG_RESTIR_EMPTY || !(s.t > 0.0) || s.t >= r.t_max) return vec3(0.0);

		vec3 x = r.origin + r.dir * s.t;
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
		vec3 f = radiance * fog_phase(dot(r.dir, L), fog_s, mie_s, rayleigh_s);

		if (dot(f, f) <= 0.0) return vec3(0.0);

		f *= fog_camera_transmittance(x) * exp(-air_extinction * dist) * get_medium_volume_tint(x, L, dist, true, true, false);

		if (shadowed && dot(f, f) > 0.0) {
			vec3 to_target = shadow_target - x;
			float target_dist = length(to_target);

			if (target_dist > 1e-4 && !scene_hit_visible(x, to_target / target_dist, max(target_dist - max(0.01, target_dist * 0.002), 0.0))) return vec3(0.0);
		}

		return f;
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
]]
local initial_pass = {
	Name = "fog_restir_initial",
	ComputePass = true,
	IsEnabled = fog_restir.IsActive,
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
		// the local lights in x's light grid cell by their unshadowed light, one kept in proportion when picking
		float fog_local_lights(fog_ray r, vec3 x, vec3 fog_s, vec3 mie_s, vec3 rayleigh_s, bool pick, out uint local_pick, out float local_weight) {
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

					float w = luminance(radiance * fog_phase(dot(r.dir, L), fog_s, mie_s, rayleigh_s));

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
			float local_sum = fog_local_lights(r, x, fog_s, mie_s, rayleigh_s, false, unused_pick, unused_weight);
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
				float local_sum = fog_local_lights(r, x, fog_s, mie_s, rayleigh_s, true, local_pick, local_weight);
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
	IsEnabled = fog_restir.IsActive,
	StorageImages = {
		state_image("in_a", "rgba32ui", "readonly", "initial_a"),
		state_image("in_b", "rgba32f", "readonly", "initial_b"),
		spatial_image("history_a", "rgba32ui", "readonly", "a", true),
		spatial_image("history_b", "rgba32f", "readonly", "b", true),
		state_image("out_a", "rgba32ui", "writeonly", "temporal_a"),
		state_image("out_b", "rgba32f", "writeonly", "temporal_b"),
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
	IsEnabled = fog_restir.IsActive,
	StorageImages = {
		state_image("in_a", "rgba32ui", "readonly", "temporal_a"),
		state_image("in_b", "rgba32f", "readonly", "temporal_b"),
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
	IsEnabled = fog_restir.IsActive,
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

			for (int y = -1; y <= 1; y++) {
				for (int x = -1; x <= 1; x++) {
					ivec2 q = pos + ivec2(x, y);

					if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, size))) continue;

					vec3 v = imageLoad(in_color, q).rgb;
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
					vec4 history = mix(mix(imageLoad(history, base), imageLoad(history, base + ivec2(1, 0)), f.x), mix(imageLoad(history, base + ivec2(0, 1)), imageLoad(history, base + ivec2(1, 1)), f.x), f.y);
					if (any(isnan(history)) || any(isinf(history))) history = vec4(current.rgb, 0.0);

					float frames = min(history.a + 1.0, fog_restir_data.accumulate);
					vec3 clipped = clamp(history.rgb, mean - spread, mean + spread);
					result = vec4(mix(clipped, current.rgb, 1.0 / frames), frames);
				}
			}

			imageStore(out_history, pos, result);
			imageStore(out_color, pos, vec4(result.rgb, current.a));
		}
	]],
}
fog_restir.pipelines = {initial_pass, temporal_pass, spatial_pass, resolve_pass}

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
	block[key] = fog_restir.IsActive() and state.color and self:GetTextureIndex(state.color) or -1
end

return fog_restir
