local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local light_occlusion = import("goluwa/render3d/lighting/light_occlusion.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local froxel_fog = import("goluwa/render3d/media/froxel_fog.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local medium_lighting = import("goluwa/render3d/media/medium_lighting.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local fluid_volumes = import("goluwa/render3d/media/fluid_volumes.lua")
local fluid_volume_passes = import("goluwa/render3d/media/fluid_volume_passes.lua")
local froxel_lights = import("goluwa/render3d/media/froxel_lights.lua")
local media_reference = import("goluwa/render3d/media/media_reference.lua")
local media = import("goluwa/render3d/media/media.lua")
local LOCAL_LIGHT_LIMIT = 8
local BINDING_LIGHT_GRID = 7
local BINDING_SCENE = 8
local BINDING_EMITTERS = 13
local BINDING_OPTICAL = 15
local GI_SCENE_BINDINGS = {scene = BINDING_SCENE, hit = 30, materials = 11, light_grid = 12}
local VISIBILITY_RAYS = render.GetDevice().ray_query_supported
local froxels = froxel_fog.froxels
local FROXEL_SLICES = froxel_fog.SLICES
local HIDDEN_GLSL = [[
	bool froxel_is_hidden(ivec3 id, float tile_depth_max) {
		return froxel_slice_depth(float(id.z) - 2.0) > tile_depth_max * 1.1;
	}
]]

local function write_gi_screen_texture(self, block, key)
	local texture = gi.GetScreenTexture()
	block[key] = texture and self:GetTextureIndex(texture) or -1
end

local function write_water_distance_texture(self, block, key)
	if
		render3d.IsWaterEnabled() and
		render3d.IsPassEnabled("water") and
		render3d.pipelines.water.framebuffers
	then
		block[key] = self:GetTextureIndex(
			render3d.pipelines.water:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("water_distance")
		)
	else
		block[key] = -1
	end
end

local depth_pass = {
	Name = "volumetric_froxel_depth",
	ComputePass = true,
	StorageImages = {
		{
			Name = "out_depth",
			Format = "r32f",
			Access = "writeonly",
			DstStage = "compute",
			GetTexture = function()
				return froxels.depth
			end,
		},
	},
	UniformBuffers = {
		{
			Name = "froxel_data",
			Block = {
				render3d.camera_block,
				gbuffer_layout.block,
				{"froxel_size", "vec2"},
			},
			Write = function(self, block)
				block.froxel_size[0] = froxels.width
				block.froxel_size[1] = froxels.height
				return block
			end,
		},
	},
	OnPreDraw = function(self)
		froxel_fog.EnsureResources()
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, froxels.width, froxels.height, 1, desc, self.dynamic_offsets)
	end,
	Shader = compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("froxel_data") .. [[

		void main() {
			ivec2 id = ivec2(gl_GlobalInvocationID.xy);

			if (any(greaterThanEqual(id, ivec2(froxel_data.froxel_size)))) return;

			ivec2 size = textureSize(TEXTURE(froxel_data.depth_tex), 0);
			vec2 tile_size = vec2(size) / froxel_data.froxel_size;
			ivec2 margin = ivec2(ceil(tile_size));
			ivec2 first = ivec2(floor(vec2(id) * tile_size)) - margin;
			ivec2 last = ivec2(ceil(vec2(id + 1) * tile_size)) + margin;
			float farthest = 1.0;

			for (int y = first.y; y < last.y; y++) {
				for (int x = first.x; x < last.x; x++) {
					farthest = min(farthest, gbuffer_depth(clamp(ivec2(x, y), ivec2(0), size - 1)));
				}
			}

			float view_depth = 1e30;

			if (farthest > 0.0) {
				mat4 inv_projection = froxel_data.inv_projection;
				view_depth = -(inv_projection[2][2] * farthest + inv_projection[3][2]) / (inv_projection[2][3] * farthest + inv_projection[3][3]);
			}

			imageStore(out_depth, id, vec4(view_depth));
		}
	]],
}
local gi_pass = {
	Name = "volumetric_froxel_gi",
	ComputePass = true,
	StorageImages = {
		{
			Name = "out_gi",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return froxels.gi
			end,
		},
		{
			Name = "out_gi_emitter",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return froxels.gi_emitter
			end,
		},
		{
			Name = "out_gi_direct",
			Format = "r11f_g11f_b10f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return froxels.gi_direct
			end,
		},
		{
			Name = "out_gi_local",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return froxels.gi_local
			end,
		},
		{
			Name = "out_gi_sun_tint",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return froxels.gi_sun_tint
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
	},
	UniformBuffers = {
		{
			Name = "radiance_cache_data",
			Block = gi.GetProbeBlockLayout(),
			Write = gi.WriteProbeBlock,
		},
		{
			Name = "froxel_data",
			Block = {
				render3d.camera_block,
				gbuffer_layout.block,
				post_source.pre_exposure_block,
				{"froxel_size", "vec2"},
				{"frame", "int"},
				{"gi_screen_tex", "int"},
				{"water_distance_tex", "int"},
				scene_hits.block,
				atmosphere.GetBlockLayout(),
				{"primary_sun_illuminance", "float"},
				{"env_tex", "int"},
				{"froxel_lights", "int"},
				{"probe_emitters", "int"},
			},
			Write = function(self, block)
				block.froxel_size[0] = froxels.width
				block.froxel_size[1] = froxels.height
				block.frame = system.GetFrameNumber()
				block.probe_emitters = froxel_lights.IsActive() and
					froxel_lights.GetEmitterCount() == 0 and
					not media_reference.IsShown()
					and
					1 or
					0
				write_gi_screen_texture(self, block, "gi_screen_tex")
				write_water_distance_texture(self, block, "water_distance_tex")
				local lights = render3d.GetLights()
				atmosphere.WriteBlock(
					self,
					block,
					render3d.GetCamera():GetPosition(),
					directional_shadows.GetPrimarySunDirection(lights)
				)
				block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
				block.froxel_lights = froxel_lights.IsActive() and 1 or 0
				block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
				return block
			end,
		},
	},
	DescriptorSets = VISIBILITY_RAYS and
		scene_hits.GetDescriptorSets(GI_SCENE_BINDINGS, "compute") or
		nil,
	StorageBuffers = VISIBILITY_RAYS and {{binding_index = BINDING_EMITTERS}} or nil,
	OnPreDraw = function(self, cmd, frame, desc)
		froxel_fog.EnsureResources()

		if VISIBILITY_RAYS then
			scene_hits.Bind(self, cmd, desc, GI_SCENE_BINDINGS)
			local emitters = scene_emitters.BuildActive(cmd)
			self:UpdateDescriptorSet("storage_buffer", desc, BINDING_EMITTERS, 0, emitters, emitters:GetSize())
		end
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(
			cmd,
			froxels.gi:GetWidth(),
			froxels.gi:GetHeight(),
			FROXEL_SLICES,
			desc,
			self.dynamic_offsets
		)
	end,
	CustomDeclarations = (
			VISIBILITY_RAYS and
			scene_hits.GetDeclarationGLSL(GI_SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS)
			or
			""
		) .. [[
	]],
	Shader = glsl_common.GetHashGLSL() .. glsl_common.GetConstantsGLSL() .. render3d.GetEmissiveGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. ibl.GetEnvironmentGLSLCode() .. (
			VISIBILITY_RAYS and
			"#define SCENE_HIT_SKY_RAYS 1\n#define SCENE_HIT_EMISSION (radiance_cache_data.radiance_cache_emitter_count == 0)\n" .. string.format("#define SCENE_HIT_MASK 0x%02X\n", scene_instances.MASK_SURFACES) .. post_source.GetPreExposureGLSL("froxel_data") .. atmosphere.GetGLSLDefines("froxel_data", "froxel_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. scene_hits.GetGLSL("froxel_data") .. scene_emitters.GetGLSL() .. scene_emitters.GetLightGLSL()
			or
			gi.GetCommonGLSL()
		) .. gi.GetMediumGLSL() .. froxel_fog.GetSliceGLSL("froxel_data") .. HIDDEN_GLSL .. froxel_fog.GetViewDirGLSL("froxel_data") .. froxel_fog.GetPointGLSL("froxel_data") .. (
			VISIBILITY_RAYS and
			[[
		// how much more of the emitters' light the fog scatters toward the camera than if it came from all ways alike: light whose directions spread with mean cosine R around where it comes from, scattered by a phase with g, scatters about like light from that one way by a phase with g * R (the mean cosines of a lobe and a phase convolved multiply), so a lone small emitter keeps the fog's whole forward peak and the light of many around none of it
		float fog_emitter_phase_gain(vec3 ray_dir, vec3 emitters_toward) {
			float concentration = length(emitters_toward);

			if (!(concentration > 0.0)) return 1.0;

			float g = GROUND_FOG_MIE_G * min(concentration, 1.0);
			float mu = dot(ray_dir, emitters_toward / concentration);
			return (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5);
		}
	]] or
			[[
		float fog_emitter_phase_gain(vec3 ray_dir, vec3 emitters_toward) {
			return 1.0;
		}
	]]
		) .. [[
		uint froxel_hash(uvec3 v) {
			uvec3 h = pcg3d(v);
			return h.x ^ h.y ^ h.z;
		}

		const int SCREEN_SUN_STEPS = 24;
		const int FROXEL_EMITTER_SAMPLES = 1;
		const float FROXEL_EMITTER_RADIUS = 0.1;
		const float SCREEN_SUN_NEAR = 100.0;
		const float SCREEN_SUN_FAR = 150000.0;

		float screen_sun_visibility(vec3 P, vec3 sun_dir, float jitter) {
			vec3 origin = (froxel_data.view * vec4(P, 1.0)).xyz;
			vec3 dir = mat3(froxel_data.view) * sun_dir;

			if (dir.z > -0.05 || origin.z > -0.1) return 1.0;

			float start_depth = -origin.z;

			for (int i = 0; i < SCREEN_SUN_STEPS; i++) {
				vec3 p = origin + dir * (SCREEN_SUN_NEAR * pow(SCREEN_SUN_FAR / SCREEN_SUN_NEAR, (float(i) + jitter) / float(SCREEN_SUN_STEPS)));
				vec4 clip = froxel_data.projection * vec4(p, 1.0);
				vec2 uv = clip.xy / clip.w * 0.5 + 0.5;

				if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) break;

				float depth = textureLod(TEXTURE(froxel_data.depth_tex), uv, 0.0).r;

				if (depth <= 0.0) continue;

				float scene_depth = get_view_depth(uv, depth);
				float ray_depth = -p.z;

				if (scene_depth > start_depth && scene_depth < ray_depth && ray_depth - scene_depth < scene_depth) return 0.0;
			}

			return 1.0;
		}

		void main() {
			ivec3 quad = ivec3(gl_GlobalInvocationID);
			ivec2 size = ivec2(froxel_data.froxel_size);

			if (any(greaterThanEqual(quad.xy * 2, size))) return;

			imageStore(out_gi_emitter, quad, vec4(-1.0, -1.0, 0.0, -1.0));
			imageStore(out_gi_local, quad, vec4(0.0));
			imageStore(out_gi_sun_tint, quad, vec4(1.0));

			for (int k = 0; k < 4; k++) {
				ivec3 child = ivec3(quad.xy * 2 + ivec2(k & 1, k >> 1), quad.z);

				if (any(greaterThanEqual(child.xy, size))) continue;

				vec3 direct = vec3(0.0);

				#ifdef SCENE_HITS
				if (froxel_data.froxel_lights == 0 && radiance_cache_data.radiance_cache_emitter_count > 0 && !froxel_is_hidden(child, texelFetch(tile_depth, child.xy, 0).r)) {
					uint child_seed = froxel_hash(uvec3(child.xy, uint(child.z) + uint(froxel_data.frame) * 128u));
					vec3 child_jitter = vec3(uvec3(child_seed, child_seed >> 10u, child_seed >> 20u) & 1023u) / 1023.0 - 0.5;
					vec2 child_uv = (vec2(child.xy) + 0.5 + child_jitter.xy) / froxel_data.froxel_size;
					bool child_covered;
					vec3 view_dir = get_view_dir(child_uv);
					vec3 C = (froxel_data.inv_view * vec4(view_dir * froxel_point(child, child_uv, froxel_slice_depth(float(child.z) + 0.5 + child_jitter.z), child_covered), 1.0)).xyz;
					vec3 view_ray = normalize(mat3(froxel_data.inv_view) * view_dir);
					vec3 medium_point = get_atmosphere_camera_origin(C);
					float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
					vec3 fog_scatter = get_ground_fog_lit_scatter(medium_point, vec3(per_meter));
					vec3 mie_scatter = MIE_BETA * mie_density(medium_point) * per_meter;
					vec3 rayleigh_scatter = RAYLEIGH_BETA * rayleigh_density(medium_point) * per_meter;
					uint emitter_index = (uint(child.z) * uint(size.y) + uint(child.y)) * uint(size.x) + uint(child.x);

					for (int n = 0; n < FROXEL_EMITTER_SAMPLES; n++) {
						vec3 L;
						float dist;
						vec3 light = emitter_sample_light(emitter_index * uint(FROXEL_EMITTER_SAMPLES) + uint(n), uint(froxel_data.frame), C, vec3(0.0), FROXEL_EMITTER_RADIUS * froxel_data.view_scale, L, dist);

						if (dot(light, light) <= 0.0 || !scene_hit_visible(C, L, dist * 0.995)) continue;

						float mu = dot(view_ray, L);
						direct += light * get_medium_volume_tint(C, L, dist, true, true, false) * (fog_scatter * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_scatter * mie_phase(mu) + rayleigh_scatter * phase_rayleigh(mu));
					}

					direct /= float(FROXEL_EMITTER_SAMPLES);
				}
				#endif

				imageStore(out_gi_direct, child, vec4(direct, 0.0));
			}

			uint start = froxel_hash(uvec3(quad.xy, uint(quad.z) + uint(froxel_data.frame) * 128u));
			ivec3 id = ivec3(-1);

			for (uint i = 0u; i < 4u; i++) {
				uint k = (start + i) & 3u;
				ivec3 candidate = ivec3(quad.xy * 2 + ivec2(k & 1u, k >> 1u), quad.z);

				if (all(lessThan(candidate.xy, size)) && !froxel_is_hidden(candidate, texelFetch(tile_depth, candidate.xy, 0).r)) {
					id = candidate;
					break;
				}
			}

			if (id.x < 0) {
				imageStore(out_gi, quad, vec4(-1.0));
				return;
			}

			uint seed = froxel_hash(uvec3(id.xy, uint(id.z) + uint(froxel_data.frame) * 128u));
			vec3 jitter = vec3(uvec3(seed, seed >> 10u, seed >> 20u) & 1023u) / 1023.0 - 0.5;
			vec2 uv = (vec2(id.xy) + 0.5 + jitter.xy) / froxel_data.froxel_size;
			bool covered;
			float depth = froxel_point(id, uv, froxel_slice_depth(float(id.z) + 0.5 + jitter.z), covered);
			vec3 P = (froxel_data.inv_view * vec4(get_view_dir(uv) * depth, 1.0)).xyz;
			float other_visibility = -1.0;

			vec3 glow_body = froxel_data.atmosphere_sun_direction.y > -0.2 ? froxel_data.atmosphere_sun_direction : froxel_data.atmosphere_moon_direction;
			float other_elevation = max(glow_body.y, 0.1);
			vec2 other_horizontal = normalize(glow_body.xz + vec2(1e-6));
			uint on = froxel_hash(uvec3(seed, id.z, 11u));
			vec3 cone = vec3(float(on & 0x3ffu), float((on >> 10u) & 0x3ffu), float((on >> 20u) & 0x3ffu)) / 511.5 - 1.0;
			vec3 glow_dir = normalize(vec3(other_horizontal.x * sqrt(1.0 - other_elevation * other_elevation), other_elevation, other_horizontal.y * sqrt(1.0 - other_elevation * other_elevation)) + cone * 0.1);
			float sun_visibility = screen_sun_visibility(P, glow_body, jitter.z + 0.5);
			float glow_screen_visibility = screen_sun_visibility(P, glow_dir, jitter.x + 0.5);
			imageStore(out_gi_emitter, quad, vec4(sun_visibility, glow_screen_visibility, 0.0, -1.0));

			#ifdef SCENE_HITS
			{
				other_visibility = scene_hit_visible(P, glow_dir, SCENE_HIT_MAX_DISTANCE) ? 1.0 : 0.0;
				vec3 sun_ray = normalize(glow_body + cone.zxy * 0.005);
				sun_visibility *= scene_hit_visible(P, sun_ray, SCENE_HIT_MAX_DISTANCE) ? 1.0 : 0.0;
				imageStore(out_gi_emitter, quad, vec4(sun_visibility, glow_screen_visibility, 0.0, other_visibility));

				if (sun_visibility > 0.0 && froxel_data.light_transmittance != 0) imageStore(out_gi_sun_tint, quad, vec4(get_optical_tint_ray(P, sun_ray, SCENE_HIT_MAX_DISTANCE, false, false), 1.0));
			}
			#endif

			if (gi_available()) {
				if (!gi_in_volume(P)) {
					imageStore(out_gi, quad, vec4(-1.0));
					return;
				}

				float weight;
				vec3 local;
				vec3 emitters;
				vec3 emitters_toward;
				vec4 gi = gi_sample_medium(P, weight, local, emitters, emitters_toward);

				if (weight > 0.0) {
					imageStore(out_gi, quad, vec4(max(gi.rgb - local, vec3(0.0)) / PI, saturate(gi.a)));
					// the emitters' light from the probes where the froxel lights leave the emitters to them: like the local lights' share, it is not held back where the sky is open
					imageStore(out_gi_local, quad, vec4((local + (froxel_data.probe_emitters != 0 ? emitters * fog_emitter_phase_gain(normalize(mat3(froxel_data.inv_view) * get_view_dir(uv)), emitters_toward) : vec3(0.0))) / PI, 0.0));
					return;
				}
			}

			if (froxel_data.gi_screen_tex < 0) {
				imageStore(out_gi, quad, vec4(-1.0));
				return;
			}

			vec4 gi = texture(TEXTURE(froxel_data.gi_screen_tex), uv);
			imageStore(out_gi, quad, vec4(gi.rgb / PI, saturate(gi.a)));
		}
	]],
}
local scatter_pass = {
	Name = "volumetric_froxel_scatter",
	ComputePass = true,
	StorageImages = {
		{
			Name = "out_scatter",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return froxels.raw
			end,
		},
	},
	SampledImages = {
		{
			Name = "light_oct_map",
			Type = "sampler2DArray",
			GetDescriptor = light_occlusion.GetOcclusionDescriptor,
		},
		{
			Name = "tile_depth",
			GetDescriptor = function()
				return {froxels.depth:GetView(), froxels.depth_sampler}
			end,
		},
		{
			Name = "froxel_gi",
			Type = "sampler3D",
			GetDescriptor = function()
				return {froxels.gi:GetView(), froxels.gi_sampler}
			end,
		},
		{
			Name = "froxel_gi_emitter",
			Type = "sampler3D",
			GetDescriptor = function()
				return {froxels.gi_emitter:GetView(), froxels.gi_emitter_sampler}
			end,
		},
		{
			Name = "froxel_gi_local",
			Type = "sampler3D",
			GetDescriptor = function()
				return {froxels.gi_local:GetView(), froxels.gi_local_sampler}
			end,
		},
		{
			Name = "froxel_gi_sun_tint",
			Type = "sampler3D",
			GetDescriptor = function()
				return {froxels.gi_sun_tint:GetView(), froxels.gi_sun_tint_sampler}
			end,
		},
		{
			Name = "froxel_gi_direct",
			Type = "sampler3D",
			GetDescriptor = function()
				return {froxels.gi_direct:GetView(), froxels.gi_direct_sampler}
			end,
		},
		{
			Name = "froxel_lights_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetLightDescriptor()
			end,
		},
		unpack(fluid_volume_passes.GetSampledImages()),
	},
	UniformBuffers = {
		{
			Name = "froxel_data",
			Block = {
				render3d.camera_block,
				gbuffer_layout.block,
				{"froxel_size", "vec2"},
				{"frame", "int"},
				{"water_distance_tex", "int"},
				{"lights", "uint64_t"},
				{"light_count", "int"},
				{"emitter_count", "int"},
				{"froxel_lights", "int"},
				{"froxel_lights_spread", "int"},
				{"shadows", scene_lights.BuildShadowsBlockLayout()},
				medium_lighting.GetFroxelLightBlockField(),
				atmosphere.GetBlockLayout(),
				unpack(light_occlusion.GetBlockLayout()),
			},
			Write = function(self, block)
				block.froxel_size[0] = froxels.width
				block.froxel_size[1] = froxels.height
				block.frame = system.GetFrameNumber()
				write_water_distance_texture(self, block, "water_distance_tex")
				block.froxel_lights = media_reference.IsShown() and 2 or froxel_lights.IsActive() and 1 or 0
				block.froxel_lights_spread = froxel_lights.IsSpreading() and not media_reference.IsShown() and 1 or 0
				block.emitter_count = scene_emitters.GetActiveCount()
				medium_lighting.WriteLightsBlock(self, block)
				light_occlusion.WriteOcclusionBlock(block)
				return block
			end,
		},
	},
	StorageBuffers = {
		{binding_index = BINDING_LIGHT_GRID},
		{binding_index = BINDING_OPTICAL},
		{binding_index = fluid_volume_passes.BINDING_RECORDS},
	},
	OnPreDraw = function(self, cmd, frame, desc)
		froxel_fog.EnsureResources()
		light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
		ray_materials.BindOpticalVolumes(self, desc, BINDING_OPTICAL)
		fluid_volume_passes.BindRecords(self, desc)
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, froxels.width, froxels.height, FROXEL_SLICES, desc, self.dynamic_offsets)
	end,
	CustomDeclarations = [[
	]] .. light_grid.GetGLSL(BINDING_LIGHT_GRID) .. ray_materials.GetOpticalDeclarationsGLSL(BINDING_OPTICAL) .. fluid_volume_passes.GetDeclarationGLSL(),
	Shader = glsl_common.GetHashGLSL() .. glsl_common.GetConstantsGLSL() .. render3d.GetEmissiveGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. ibl.GetEnvironmentGLSLCode() .. light_occlusion.GetSamplingGLSL("froxel_data") .. scene_lights.GetLightGLSLCode() .. medium_lighting.GetSunHelpersGLSL("froxel_data") .. atmosphere.GetGLSLDefines("froxel_data", "get_current_primary_sun_illuminance()") .. atmosphere.GetAerialPerspectiveGLSLCode() .. directional_shadows.GetMediumDirectionalShadowGLSL("froxel_data", "get_fog_sun_visibility") .. scene_lights.GetPointShadowGLSL("froxel_data") .. ray_materials.GetOpticalTintGLSL() .. medium_lighting.GetLocalLightsGLSL(
			"froxel_data",
			LOCAL_LIGHT_LIMIT,
			{
				params = "vec3 fog_scatter, vec3 mie_scatter, vec3 rayleigh_scatter, vec3 air_extinction",
				phase = "(fog_scatter * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_scatter * mie_phase(mu) + rayleigh_scatter * phase_rayleigh(mu))",
				attenuation = "exp(-air_extinction * max(dist, 0.0)) * (optical_layer >= 0 ? optical_volume_tint(optical_layer, world_pos, L, max(dist, 0.0), true, true, false) : vec3(1.0))",
			}
		) .. medium_lighting.GetLocalLightsGLSL(
			"froxel_data",
			LOCAL_LIGHT_LIMIT,
			{
				visibility = false,
				emitters = true,
				field = true,
				name = "get_volume_light_scattering",
				attenuation = "optical_range_tint(optical_ranges.z, optical_ranges.w, world_pos, L, max(dist, 0.0), false, false, false)",
			}
		) .. fluid_volumes.GetGLSL() .. froxel_fog.GetSliceGLSL("froxel_data") .. HIDDEN_GLSL .. froxel_fog.GetViewDirGLSL("froxel_data") .. froxel_fog.GetPointGLSL("froxel_data") .. [[
		uint froxel_hash(uvec3 v) {
			uvec3 h = pcg3d(v);
			return h.x ^ h.y ^ h.z;
		}

		shared vec3 shared_sky_ambient;

		void main() {
			ivec3 id = ivec3(gl_GlobalInvocationID);

			if (gl_LocalInvocationIndex == 0u) shared_sky_ambient = get_ground_fog_sky_ambient(get_atmosphere_camera_origin(froxel_data.camera_position.xyz));

			barrier();

			if (any(greaterThanEqual(id.xy, ivec2(froxel_data.froxel_size)))) return;

			if (ATMOSPHERE_ENABLED == 0 || froxel_is_hidden(id, texelFetch(tile_depth, id.xy, 0).r)) {
				imageStore(out_scatter, id, vec4(0.0));
				return;
			}

			uint seed = froxel_hash(uvec3(id.xy, uint(id.z) + uint(froxel_data.frame) * 128u));
			vec3 jitter = vec3(uvec3(seed, seed >> 10u, seed >> 20u) & 1023u) / 1023.0 - 0.5;
			float slice_depth = froxel_slice_depth(float(id.z) + 0.5 + jitter.z);
			vec2 uv = (vec2(id.xy) + 0.5 + jitter.xy) / froxel_data.froxel_size;
			bool covered;
			float depth = froxel_point(id, uv, slice_depth, covered);
			vec3 view_dir = get_view_dir(uv);
			vec3 world_pos = (froxel_data.inv_view * vec4(view_dir * depth, 1.0)).xyz;
			vec3 air_pos = (froxel_data.inv_view * vec4(view_dir * slice_depth, 1.0)).xyz;
			if (air_pos.y < world_pos.y) air_pos = world_pos;
			vec3 ray_dir = normalize(mat3(froxel_data.inv_view) * view_dir);
			vec3 segment_origin = froxel_data.camera_position.xyz;
			bool unused_covered;
			float segment_end = min(froxel_slice_depth(float(id.z + 1)), froxel_point(id, uv, 1e30, unused_covered)) * length(view_dir);
			float segment_start = min(froxel_slice_depth(float(id.z)) * length(view_dir), segment_end);
			vec3 sun_dir = get_current_primary_sun_direction();
			vec3 fog_point = get_atmosphere_camera_origin(air_pos);
			float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
			float fog_extinction = ground_fog_extinction(fog_point) * per_meter;
			float density_r = rayleigh_density(fog_point);
			float density_m = mie_density(fog_point);
			vec3 air_scattering = (RAYLEIGH_BETA * density_r + MIE_BETA * density_m) * per_meter;
			float mu = dot(ray_dir, sun_dir);
			vec3 raymarched_shadow = fluid_sun_transmittance(world_pos, sun_dir, -1, FLUID_MODE_FROXELS);
			vec3 froxel_fluid_shadow = fluid_sun_transmittance(world_pos, sun_dir, -1, FLUID_MODE_RAYMARCH);
			vec4 gi_emitter = texelFetch(froxel_gi_emitter, ivec3(id.xy >> 1, id.z), 0);
			float sun_ray_weight = gi_emitter.r < 0.0 ? 0.0 : 1.0;
			float sun_visibility = get_fog_sun_visibility(world_pos, sun_dir) * mix(1.0, gi_emitter.r, sun_ray_weight) * dot(raymarched_shadow, vec3(1.0 / 3.0));
			vec3 sun_tint = texelFetch(froxel_gi_sun_tint, ivec3(id.xy >> 1, id.z), 0).rgb;
			vec3 fluid_sun = ATMOSPHERE_SUN_ILLUMINANCE * SUN_COLOR * sample_transmittance_lut(fog_point, sun_dir) * get_ground_fog_sun_transmittance(fog_point, sun_dir) * sun_visibility * sun_tint;
			sun_visibility *= dot(froxel_fluid_shadow, vec3(1.0 / 3.0));
			vec4 gi = texelFetch(froxel_gi, ivec3(id.xy >> 1, id.z), 0);
			float open_sky = gi.a < 0.0 ? 1.0 : gi.a;
			vec3 probe_ambient = gi.a < 0.0 ? shared_sky_ambient : gi.rgb;
			vec3 local_ambient = texelFetch(froxel_gi_local, ivec3(id.xy >> 1, id.z), 0).rgb;
			vec3 ambient = mix(probe_ambient, shared_sky_ambient, open_sky) + local_ambient;
			vec3 scattering = get_ground_fog_lit_scatter(fog_point, ambient) * per_meter;
			vec3 air_up = fog_point / length(fog_point);
			float glow_visibility = (gi_emitter.a >= 0.0 ? gi_emitter.a : 1.0) * mix(0.15, 1.0, get_terrain_shadow(world_pos)) * (gi_emitter.g < 0.0 ? 1.0 : gi_emitter.g);
			bool primary_is_sun = dot(sun_dir, ATMOSPHERE_SKY_SUN_DIRECTION) > 0.9999;
			vec3 sky_multi = vec3(0.0);

			for (int body = 0; body < 2; body++) {
				bool is_sun = body == 0;
				vec3 body_dir = is_sun ? ATMOSPHERE_SKY_SUN_DIRECTION : ATMOSPHERE_MOON_DIRECTION;
				float body_illuminance = is_sun ? ATMOSPHERE_SUN_DISC_ILLUMINANCE : ATMOSPHERE_SUN_DISC_ILLUMINANCE * ATMOSPHERE_MOON_SKY_SCALE;
				float body_visibility = is_sun == primary_is_sun ? sun_visibility : glow_visibility;
				vec3 body_tint = is_sun == primary_is_sun ? sun_tint : vec3(1.0);
				float body_mu = dot(ray_dir, body_dir);
				vec3 body_light = body_illuminance * SUN_COLOR * per_meter;
				scattering += body_light * sample_transmittance_lut(fog_point, body_dir) * get_ground_fog_sun_transmittance(fog_point, body_dir) * body_visibility * body_tint * (RAYLEIGH_BETA * (density_r * phase_rayleigh(body_mu)) + MIE_BETA * (density_m * mie_phase(body_mu)));
				scattering += get_ground_fog_lit_scatter(fog_point, get_ground_fog_sun(fog_point, ray_dir, body_dir, body_illuminance) * clamp(body_visibility, 0.0, 1.0) * body_tint) * per_meter;

				if (ATMOSPHERE_SCATTERING_SOURCE_TEXTURE_INDEX != -1) {
					sky_multi += sc_lookup(ATMOSPHERE_SCATTERING_SOURCE_TEXTURE_INDEX, length(fog_point), dot(air_up, ray_dir), dot(air_up, body_dir), body_mu) * body_light;
				}
			}

			if (ATMOSPHERE_SCATTERING_SOURCE_TEXTURE_INDEX == -1) sky_multi = ambient * air_scattering;

			scattering += mix(probe_ambient * air_scattering, sky_multi, open_sky * glow_visibility) + local_ambient * air_scattering;

			if (froxel_data.froxel_lights == 0) scattering += get_local_light_scattering(ray_dir, world_pos, fog_extinction * GROUND_FOG_TINT * GROUND_FOG_ALBEDO, MIE_BETA * density_m * per_meter, RAYLEIGH_BETA * density_r * per_meter, (MIE_BETA_EXT * density_m + RAYLEIGH_BETA * density_r) * per_meter);
			vec3 direct_sum = vec3(0.0);
			float direct_weight = 0.0;

			for (int i = 0; i < (froxel_data.emitter_count > 0 && froxel_data.froxel_lights == 0 ? 27 : 0); i++) {
				ivec3 offset = ivec3(i % 3, (i / 3) % 3, i / 9) - 1;
				ivec3 neighbor = id + offset;

				if (any(lessThan(neighbor, ivec3(0))) || any(greaterThanEqual(neighbor.xy, ivec2(froxel_data.froxel_size))) || neighbor.z >= int(FROXEL_SLICES) || froxel_is_hidden(neighbor, texelFetch(tile_depth, neighbor.xy, 0).r)) continue;

				float w = exp2(-float(abs(offset.x) + abs(offset.y) + abs(offset.z)));
				direct_sum += texelFetch(froxel_gi_direct, neighbor, 0).rgb * w;
				direct_weight += w;
			}

			scattering += direct_sum / max(direct_weight, 1e-6);

			if (froxel_data.froxel_lights == 1) {
				vec4 lights = textureLod(froxel_lights_volume, vec3(uv, (float(id.z) + 0.5 + jitter.z) / FROXEL_SLICES), 0.0);
				scattering += lights.rgb / max(lights.a, 1e-3);
			}

			if (froxel_data.froxel_lights_spread != 0) scattering += froxel_multiple_scattering(world_pos, -ray_dir, GROUND_FOG_MIE_G) * fog_extinction * GROUND_FOG_TINT * GROUND_FOG_ALBEDO;

			for (int i = 0; i < fluid_counts.x; i++) {
				fluid_record v = fluid_records[i];

				if (v.mode != FLUID_MODE_FROXELS) continue;

				vec4 f;
				vec4 l;
				float coverage = fluid_segment_sample(v, segment_origin, ray_dir, segment_start, segment_end, f, l);
				float smoke = f.x * coverage;
				float flame = f.w * coverage;

				if (smoke + flame <= 0.0) continue;

				scattering += smoke * v.scattering * (fluid_sun * v.sun_scattering * fluid_sun_phase(v, l, mu) + ambient * fluid_ambient_transmittance(v, l) + get_volume_light_scattering(ray_dir, world_pos, v.g));
				scattering += min((smoke * v.absorption + flame * v.flame_absorption) * fluid_emission(f.y), vec3(60000.0));
			}

			imageStore(out_scatter, id, vec4(scattering, covered ? 0.0 : 1.0));
		}
	]],
}
local temporal_pass = {
	Name = "volumetric_froxel_temporal",
	ComputePass = true,
	StorageImages = {
		{
			Name = "out_scatter",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return froxel_fog.GetScatterTexture(froxels.current)
			end,
		},
	},
	SampledImages = {
		{
			Name = "raw_scatter",
			Type = "sampler3D",
			GetDescriptor = function()
				return {froxels.raw:GetView(), froxels.raw_sampler}
			end,
		},
		{
			Name = "history_scatter",
			Type = "sampler3D",
			GetDescriptor = function()
				local texture, sampler = froxel_fog.GetScatterTexture(3 - froxels.current)
				return {texture:GetView(), sampler}
			end,
		},
		{
			Name = "froxel_lights_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetLightDescriptor()
			end,
		},
		{
			Name = "tile_depth",
			GetDescriptor = function()
				return {froxels.depth:GetView(), froxels.depth_sampler}
			end,
		},
	},
	UniformBuffers = {
		{
			Name = "froxel_data",
			Block = {
				render3d.camera_block,
				render3d.prev_camera_block,
				gbuffer_layout.block,
				{"froxel_size", "vec2"},
				{"water_distance_tex", "int"},
				{"history", "float"},
				{"froxel_lights", "int"},
			},
			Write = function(self, block)
				block.froxel_size[0] = froxels.width
				block.froxel_size[1] = froxels.height
				write_water_distance_texture(self, block, "water_distance_tex")
				block.froxel_lights = froxel_lights.IsActive() and 1 or 0
				block.history = froxels.history_valid and
					froxel_fog.history:Get() ^ (
						math.min(system.GetFrameTime(), 0.1) * 60
					)
					or
					0
				return block
			end,
		},
	},
	OnPreDraw = function(self)
		froxels.current = 3 - froxels.current
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, froxels.width, froxels.height, FROXEL_SLICES, desc, self.dynamic_offsets)
		froxels.history_valid = true
	end,
	Shader = froxel_fog.GetSliceGLSL("froxel_data") .. HIDDEN_GLSL .. froxel_fog.GetViewDirGLSL("froxel_data") .. froxel_fog.GetPointGLSL("froxel_data") .. [[
		const float LIGHTS_SETTLED_FRAMES = 16.0;

		void main() {
			ivec3 id = ivec3(gl_GlobalInvocationID);
			ivec3 size = ivec3(froxel_data.froxel_size, int(FROXEL_SLICES));

			if (any(greaterThanEqual(id.xy, size.xy))) return;

			if (froxel_is_hidden(id, texelFetch(tile_depth, id.xy, 0).r)) {
				imageStore(out_scatter, id, vec4(0.0));
				return;
			}

			vec4 current = texelFetch(raw_scatter, id, 0);

			if (current.a == 0.0) {
				imageStore(out_scatter, id, vec4(0.0));
				return;
			}

			if (froxel_data.history <= 0.0) {
				imageStore(out_scatter, id, current);
				return;
			}

			vec4 low = current;
			vec4 high = current;

			for (int i = 0; i < 27; i++) {
				vec4 v = texelFetch(raw_scatter, clamp(id + ivec3(i % 3, (i / 3) % 3, i / 9) - 1, ivec3(0), size - 1), 0);

				if (v.a > 0.0) {
					low = min(low, v);
					high = max(high, v);
				}
			}

			vec2 uv = (vec2(id.xy) + 0.5) / froxel_data.froxel_size;
			bool covered;
			float depth = froxel_point(id, uv, froxel_slice_depth(float(id.z) + 0.5), covered);
			vec3 center = (froxel_data.inv_view * vec4(get_view_dir(uv) * depth, 1.0)).xyz;

			vec4 around = current * 3.0;
			float around_weight = 3.0;

			for (int i = 0; i < 6; i++) {
				ivec3 offset = ivec3(i == 0 ? -1 : (i == 1 ? 1 : 0), i == 2 ? -1 : (i == 3 ? 1 : 0), i == 4 ? -1 : (i == 5 ? 1 : 0));
				ivec3 neighbor = clamp(id + offset, ivec3(0), size - 1);
				vec4 v = texelFetch(raw_scatter, neighbor, 0);
				around += v * v.a;
				around_weight += v.a;
			}

			current = around / around_weight;
			vec4 clip = froxel_data.prev_projection * froxel_data.prev_view * vec4(center, 1.0);
			vec3 previous = vec3(clip.xy / clip.w * 0.5 + 0.5, froxel_slice_coord(clip.w) / FROXEL_SLICES);
			vec4 result = current;

			if (clip.w > 0.0 && all(greaterThanEqual(previous, vec3(0.0))) && all(lessThanEqual(previous, vec3(1.0)))) {
				vec4 history = textureLod(history_scatter, previous, 0.0);
				float keep = froxel_data.history * history.a;

				// the froxel lights forget where their light changed: this history forgets there too, or it keeps the trail they no longer have. the fewest frames of the cells around, not a blend: a thin beam that moved resets cells whose neighbours still hold many frames
				if (froxel_data.froxel_lights != 0) {
					ivec3 lights_size = textureSize(froxel_lights_volume, 0);
					vec3 lights_coord = vec3(uv, (float(id.z) + 0.5) / FROXEL_SLICES) * vec3(lights_size) - 0.5;
					ivec3 lights_base = ivec3(floor(lights_coord));
					float lights_frames = 1e9;

					for (int i = 0; i < 8; i++) {
						ivec3 corner = clamp(lights_base + ivec3(i & 1, (i >> 1) & 1, i >> 2), ivec3(0), lights_size - 1);
						float a = texelFetch(froxel_lights_volume, corner, 0).a;

						if (a > 0.0) lights_frames = min(lights_frames, a);
					}

					keep *= min(lights_frames / LIGHTS_SETTLED_FRAMES, 1.0);
				}

				result.rgb = mix(current.rgb, clamp(history.rgb / max(history.a, 1e-3), low.rgb, high.rgb), keep);
			}

			result.a = 1.0;

			imageStore(out_scatter, id, result);
		}
	]],
}
local integrate_pass = {
	Name = "volumetric_froxel_integrate",
	ComputePass = true,
	StorageImages = {
		{
			Name = "out_integrated",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "fragment",
			GetTexture = function()
				return froxels.integrated
			end,
		},
		{
			Name = "out_halo",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "compute",
			GetTexture = function()
				return froxels.halo
			end,
		},
		{
			Name = "out_droplet",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "compute",
			GetTexture = function()
				return froxels.droplet
			end,
		},
		{
			Name = "out_scatter_distance",
			Format = "r16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "fragment",
			GetTexture = function()
				return froxels.scatter_distance
			end,
		},
	},
	SampledImages = {
		{
			Name = "scatter",
			Type = "sampler3D",
			GetDescriptor = function()
				local texture, sampler = froxel_fog.GetScatterTexture(froxels.current)
				return {texture:GetView(), sampler}
			end,
		},
		{
			Name = "froxel_lights_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetLightDescriptor()
			end,
		},
		unpack(fluid_volume_passes.GetSampledImages()),
	},
	UniformBuffers = {
		{
			Name = "froxel_data",
			Block = {
				render3d.camera_block,
				gbuffer_layout.block,
				post_source.pre_exposure_block,
				{"froxel_size", "vec2"},
				{"halo", "int"},
				{"halo_cell_radius", "float"},
				{"droplet", "int"},
				{"source_tex", "int"},
				atmosphere.GetBlockLayout(),
			},
			Write = function(self, block)
				block.froxel_size[0] = froxels.width
				block.froxel_size[1] = froxels.height
				block.halo = froxel_lights.HasHalo() and not media_reference.IsShown() and 1 or 0
				block.halo_cell_radius = froxel_lights.IsSpreading() and froxel_lights.GetSpreadCellRadius() or 0
				block.droplet = froxel_fog.droplet_spread:Get() and 1 or 0
				block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("volumetric_fog"))
				atmosphere.WriteBlock(
					self,
					block,
					render3d.GetCamera():GetPosition(),
					directional_shadows.GetPrimarySunDirection(render3d.GetLights())
				)
				return block
			end,
		},
	},
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, froxels.width, froxels.height, 1, desc, self.dynamic_offsets)
	end,
	StorageBuffers = {
		{binding_index = BINDING_OPTICAL},
		{binding_index = fluid_volume_passes.BINDING_RECORDS},
	},
	OnPreDraw = function(self, cmd, frame, desc)
		ray_materials.BindOpticalVolumes(self, desc, BINDING_OPTICAL)
		fluid_volume_passes.BindRecords(self, desc)
	end,
	CustomDeclarations = [[
	]] .. ray_materials.GetOpticalDeclarationsGLSL(BINDING_OPTICAL) .. fluid_volume_passes.GetDeclarationGLSL(),
	Shader = atmosphere.GetGLSLDefines("froxel_data", "froxel_data.atmosphere_sun_disc_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. fluid_volumes.GetGLSL() .. froxel_fog.GetSliceGLSL("froxel_data") .. froxel_fog.GetViewDirGLSL("froxel_data") .. post_source.GetPreExposureGLSL("froxel_data") .. gbuffer_layout.GetDecodeGLSL("froxel_data") .. screen_reconstruct.GetViewDepthGLSL("froxel_data") .. [[
		const int HALO_SURFACE_SAMPLES = 16;

		// the light scattered on the way, per light that got through: every scattering without the spread volume (e^tau - 1, each scattering widening the phase), only the first with it, since it carries the rest spread wide
		float halo_scattered(float tau) {
			return froxel_data.halo_cell_radius > 0.0 ? tau : exp(tau) - 1.0;
		}

		void main() {
			ivec2 id = ivec2(gl_GlobalInvocationID.xy);

			if (any(greaterThanEqual(id, ivec2(froxel_data.froxel_size)))) return;

			vec3 view_dir = get_view_dir((vec2(id) + 0.5) / froxel_data.froxel_size);
			float ray_scale = length(view_dir);
			float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
			vec3 scattered = vec3(0.0);
			vec3 transmittance = vec3(1.0);
			float layer_transmittance = 1.0;
			vec3 ray_origin = froxel_data.camera_position.xyz;
			vec3 ray_dir = normalize(mat3(froxel_data.inv_view) * view_dir);
			vec2 lights_uv = (vec2(id) + 0.5) / froxel_data.froxel_size;
			// the froxel lights' light that the fog toward the camera scatters again: neighbouring rays scatter as much into this one, from around where it came from, so the composite spreads it over the screen by the fog's phase. alpha holds the scatterings on the way, weighed by the light. the spread volume already carries every scattering but at the size of its cells, so with it only the turns within a cell's radius of where the light was scattered are left to the halo, once, and alpha holds how far toward the camera they reach (the u in the composite)
			float halo_albedo = dot(GROUND_FOG_ALBEDO, vec3(0.2126, 0.7152, 0.0722));
			vec3 halo = vec3(0.0);
			float halo_scatterings = 0.0;
			float scattered_luminance = 0.0;
			float scattered_distance = 0.0;
			// the surfaces seen through this column, on a grid of 4 by 4 pixels: the part of their reflected light the fog scattered on the way spreads the same way, so a sunlit wall or a lit window blooms in dense fog. emission is left out, the froxel lights already scatter the emitters' light. each takes the transmittance where the march passes its depth
			float surface_slice[HALO_SURFACE_SAMPLES];
			vec3 surface_transmittance[HALO_SURFACE_SAMPLES];
			float surface_tau[HALO_SURFACE_SAMPLES];

			for (int i = 0; i < HALO_SURFACE_SAMPLES; i++) {
				vec2 uv = (vec2(id) + (vec2(i & 3, i >> 2) + 0.5) / 4.0) / froxel_data.froxel_size;
				float depth = froxel_data.halo != 0 || froxel_data.droplet != 0 ? textureLod(TEXTURE(froxel_data.depth_tex), uv, 0.0).r : 0.0;
				surface_slice[i] = depth > 0.0 ? froxel_slice_coord(get_view_depth(uv, depth)) : -1.0;
				surface_transmittance[i] = vec3(1.0);
				surface_tau[i] = 0.0;
			}

			for (int k = 0; k < int(FROXEL_SLICES); k++) {
				vec4 froxel = texelFetch(scatter, ivec3(id, k), 0);
				float step_length = (froxel_slice_depth(float(k + 1)) - froxel_slice_depth(float(k))) * ray_scale;
				vec3 mid = (froxel_data.inv_view * vec4(view_dir * froxel_slice_depth(float(k) + 0.5), 1.0)).xyz;
				vec3 point = get_atmosphere_camera_origin(mid);
				float layer_extinction = ground_fog_extinction(point) * per_meter;
				float t0 = froxel_slice_depth(float(k)) * ray_scale;
				float t1 = froxel_slice_depth(float(k + 1)) * ray_scale;
				vec3 volume_extinction = fluid_froxel_segment_extinction(ray_origin, ray_dir, t0, t1);
				vec3 extinction = compute_view_tau(rayleigh_density(point), mie_density(point), ozone_density(point)) * per_meter + layer_extinction * GROUND_FOG_TINT + volume_extinction;

				if (ATMOSPHERE_ENABLED == 0) extinction = vec3(0.0);
				vec3 step_transmittance = exp(-extinction * step_length);
				vec3 weight = mix(vec3(step_length), (1.0 - step_transmittance) / max(extinction, vec3(1e-12)), greaterThan(extinction, vec3(1e-9)));
				scattered += transmittance * froxel.rgb * weight;
				float luminance_here = dot(transmittance * froxel.rgb * weight, vec3(0.2126, 0.7152, 0.0722));

				if (froxel_data.halo != 0) {
					vec4 lights = textureLod(froxel_lights_volume, vec3(lights_uv, (float(k) + 0.5) / FROXEL_SLICES), 0.0);
					float tau = -log(max(layer_transmittance, 1e-6)) + 0.5 * layer_extinction * step_length;
					float distance_here = froxel_slice_depth(float(k) + 0.5) * ray_scale;

					if (froxel_data.halo_cell_radius > 0.0) tau = min(tau, layer_extinction * froxel_data.halo_cell_radius);

					vec3 h = lights.rgb / max(lights.a, 1e-3) * weight * transmittance * halo_scattered(tau * halo_albedo);

					if (all(greaterThanEqual(h, vec3(0.0))) && !any(isinf(h))) {
						halo += h;
						halo_scatterings += dot(h, vec3(0.2126, 0.7152, 0.0722)) * (froxel_data.halo_cell_radius > 0.0 ? min(froxel_data.halo_cell_radius / distance_here, 1.0) : tau * halo_albedo);
						luminance_here += dot(h, vec3(0.2126, 0.7152, 0.0722));
					}
				}

				if (luminance_here > 0.0 && !isinf(luminance_here)) {
					scattered_luminance += luminance_here;
					scattered_distance += luminance_here * froxel_slice_depth(float(k) + 0.5) * ray_scale;
				}

				for (int i = 0; i < HALO_SURFACE_SAMPLES; i++) {
					if (surface_slice[i] >= float(k)) {
						float part = clamp(surface_slice[i] - float(k), 0.0, 1.0);
						surface_transmittance[i] = transmittance * pow(step_transmittance, vec3(part));
						surface_tau[i] = -log(max(layer_transmittance, 1e-6)) + layer_extinction * step_length * part;
					}
				}

				transmittance *= step_transmittance;
				layer_transmittance *= exp(-(layer_extinction + dot(volume_extinction, vec3(1.0 / 3.0))) * step_length);
				imageStore(out_integrated, ivec3(id, k), vec4(scattered, froxel.a));
				imageStore(out_integrated, ivec3(id, k + int(FROXEL_SLICES)), vec4(transmittance, layer_transmittance));
			}

			vec3 droplet = vec3(0.0);
			float droplet_depth = 0.0;

			for (int i = 0; i < HALO_SURFACE_SAMPLES; i++) {
				if (surface_slice[i] < 0.0) continue;

				vec2 uv = (vec2(id) + (vec2(i & 3, i >> 2) + 0.5) / 4.0) / froxel_data.froxel_size;
				vec3 source = textureLod(TEXTURE(froxel_data.source_tex), uv, 0.0).rgb / get_pre_exposure();

				if (froxel_data.droplet != 0) {
					float sharp_share;
					float radius;
					get_view_droplet_spread(surface_tau[i], sharp_share, radius);
					vec3 d = source * surface_transmittance[i] * (1.0 - sharp_share) / float(HALO_SURFACE_SAMPLES);

					if (all(greaterThanEqual(d, vec3(0.0))) && !any(isinf(d))) {
						droplet += d;
						droplet_depth += dot(d, vec3(0.2126, 0.7152, 0.0722)) * surface_tau[i];
					}
				}

				if (froxel_data.halo == 0) continue;

				vec3 h = max(source - gbuffer_emissive(uv), vec3(0.0)) * surface_transmittance[i] * halo_scattered(surface_tau[i] * halo_albedo) / float(HALO_SURFACE_SAMPLES);

				if (all(greaterThanEqual(h, vec3(0.0))) && !any(isinf(h))) {
					halo += h;
					halo_scatterings += dot(h, vec3(0.2126, 0.7152, 0.0722)) * (froxel_data.halo_cell_radius > 0.0 ? 1.0 : surface_tau[i] * halo_albedo);
				}
			}

			imageStore(out_halo, id, vec4(min(halo, vec3(65000.0)), min(halo_scatterings, 65000.0)));
			imageStore(out_droplet, id, vec4(min(droplet, vec3(65000.0)), min(droplet_depth, 65000.0)));
			imageStore(out_scatter_distance, id, vec4(min(scattered_luminance > 0.0 ? scattered_distance / scattered_luminance : FROXEL_FAR * ray_scale, 65000.0)));
		}
	]],
}

-- box averages of a froxel column texture, a level per power of two, laid out like a mip chain in one texture: level 1 right of level 0, each further level below the last. every level reads each source texel once
local function pyramid_pass(name, key, is_enabled)
	return {
		Name = name,
		ComputePass = true,
		IsEnabled = is_enabled,
		StorageImages = {
			{
				Name = "out_pyramid",
				Format = "rgba16f",
				Access = "writeonly",
				Type = "image2D",
				DstStage = "fragment",
				GetTexture = function()
					return froxels[key .. "_pyramid"]
				end,
			},
		},
		SampledImages = {
			{
				Name = "source",
				GetDescriptor = function()
					return {froxels[key]:GetView(), froxels.depth_sampler}
				end,
			},
		},
		UniformBuffers = {
			{
				Name = "pyramid_data",
				Block = {{"size", "vec2"}},
				Write = function(self, block)
					block.size[0] = froxels.width
					block.size[1] = froxels.height
					return block
				end,
			},
		},
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			self.pipeline:DispatchForSize(
				cmd,
				froxels[key .. "_pyramid"]:GetWidth(),
				froxels[key .. "_pyramid"]:GetHeight(),
				1,
				desc,
				self.dynamic_offsets
			)
		end,
		Shader = "const int HALO_PYRAMID_MARGIN = " .. froxel_fog.HALO_PYRAMID_MARGIN .. ";\n" .. [[
		void main() {
			ivec2 p = ivec2(gl_GlobalInvocationID.xy);
			ivec2 size = ivec2(pyramid_data.size);

			if (p.x >= size.x + (size.x + 1) / 2 || p.y >= size.y + HALO_PYRAMID_MARGIN) return;

			if (p.x < size.x && p.y >= size.y) return;

			if (p.x < size.x) {
				imageStore(out_pyramid, p, texelFetch(source, p, 0));
				return;
			}

			int x = p.x - size.x;
			int y = p.y;
			int level = 1;
			ivec2 level_size = (size + 1) / 2;

			while (y >= level_size.y && level < 12) {
				y -= level_size.y;
				level++;
				level_size = (size + (1 << level) - 1) >> level;
			}

			if (x >= level_size.x || y >= level_size.y || level_size.x < 1) {
				imageStore(out_pyramid, p, vec4(0.0));
				return;
			}

			int block = 1 << level;
			// large blocks are read on a grid of at most 16 a side: what spreads that far is smooth at those scales
			int samples = min(block, 16);
			int stride = block / samples;
			vec4 sum = vec4(0.0);
			float count = 0.0;

			for (int by = 0; by < samples; by++) {
				for (int bx = 0; bx < samples; bx++) {
					ivec2 q = ivec2(x, y) * block + ivec2(bx, by) * stride + stride / 2;

					if (any(greaterThanEqual(q, size))) continue;

					sum += texelFetch(source, q, 0);
					count += 1.0;
				}
			}

			imageStore(out_pyramid, p, sum / max(count, 1.0));
		}
	]],
	}
end

local halo_pyramid_pass = pyramid_pass("volumetric_froxel_halo", "halo", function()
	return froxel_lights.HasHalo()
end)
local droplet_pyramid_pass = pyramid_pass("volumetric_froxel_droplet", "droplet", function()
	return froxel_fog.droplet_spread:Get()
end)
local PYRAMID_LEVEL_GLSL = [[
	vec4 pyramid_level(int tex, vec2 size, vec2 uv, int level) {
		vec2 atlas = vec2(size.x + ceil(size.x / 2.0), size.y + ]] .. froxel_fog.HALO_PYRAMID_MARGIN .. [[.0);
		vec2 origin = vec2(0.0);
		vec2 level_size = size;

		if (level > 0) {
			origin.x = size.x;
			level_size = ceil(size / 2.0);

			for (int i = 1; i < level; i++) {
				origin.y += level_size.y;
				level_size = ceil(size / exp2(float(i + 1)));
			}
		}

		// a texel of level k averages a block of 2^k source texels, so the last one of a row reaches past the source's edge
		return texture_bspline(tex, uv * size / exp2(float(level)), origin, level_size, atlas);
	}
]]
-- the halo at each froxel column: every level of the pyramid weighed by the fog's phase. it changes slowly across the screen, so the composite reads it at this size
local halo_resolve_pass = {
	Name = "volumetric_froxel_halo_resolve",
	ComputePass = true,
	IsEnabled = function()
		return froxel_lights.HasHalo()
	end,
	StorageImages = {
		{
			Name = "out_halo",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "fragment",
			GetTexture = function()
				return froxels.halo_resolved
			end,
		},
	},
	UniformBuffers = {
		{
			Name = "halo_resolve_data",
			Block = {
				render3d.camera_block,
				{"halo_tex", "int"},
				{"halo_size", "vec2"},
				{"halo_spread", "int"},
			},
			Write = function(self, block)
				block.halo_tex = self:GetTextureIndex(froxels.halo_pyramid)
				block.halo_size[0] = froxels.width
				block.halo_size[1] = froxels.height
				block.halo_spread = froxel_lights.IsSpreading() and 1 or 0
				return block
			end,
		},
	},
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, froxels.width, froxels.height, 1, desc, self.dynamic_offsets)
	end,
	Shader = string.format(
			"#define PI 3.14159265359\nconst float GROUND_FOG_MIE_G = %.4f;\n",
			media.presets.fog.PhaseG
		) .. froxel_fog.GetViewDirGLSL("halo_resolve_data") .. froxel_fog.BSPLINE_GLSL .. PYRAMID_LEVEL_GLSL .. [[
			// the fraction of light the phase sends within angle theta of its direction (the Henyey-Greenstein phase in closed form)
			float froxel_halo_within(float theta, float g) {
				if (abs(g) < 1e-3) return 0.5 * (1.0 - cos(theta));

				return (1.0 - g * g) / (2.0 * g) * (1.0 / (1.0 - g) - 1.0 / sqrt(1.0 + g * g - 2.0 * g * cos(theta)));
			}

			// the froxel lights' light scattered again on its way here, spread over the screen by the fog's phase: every level of the halo pyramid weighed by the share of the phase in the ring of screen angles it reaches. light turned by theta at a fraction u of the way from where it left toward the camera shows theta u away from there, and the turn is as likely at any optical depth on the way, so the share is averaged over u. repeated scattering widens the phase, about g to the power of the scatterings; with the spread volume the halo holds single turns that reach only part of the way, alpha holding how far
			const int HALO_DEPTH_SAMPLES = 8;

			vec3 froxel_halo(vec2 uv) {
				float max_level = floor(log2(max(halo_resolve_data.halo_size.x, halo_resolve_data.halo_size.y)));
				// alpha from a coarse level that reaches far: a fine one has none away from the source
				vec4 around = pyramid_level(halo_resolve_data.halo_tex, halo_resolve_data.halo_size, uv, int(max(max_level - 2.0, 0.0)));
				float light = dot(around.rgb, vec3(0.2126, 0.7152, 0.0722));
				float mean = light > 0.0 ? around.a / light : 1.0;
				float g = halo_resolve_data.halo_spread != 0 ? GROUND_FOG_MIE_G : pow(GROUND_FOG_MIE_G, max(mean, 1.0));
				float reach = halo_resolve_data.halo_spread != 0 ? clamp(mean, 1e-3, 1.0) : 1.0;
				float texel_angle = length(get_view_dir(uv + vec2(0.0, 1.0 / halo_resolve_data.halo_size.y)) - get_view_dir(uv)) / length(get_view_dir(uv));
				vec3 halo = vec3(0.0);
				float inner = 0.0;

				for (int level = 0; level <= int(max_level); level++) {
					// a box of 2^k texels read through the cubic B-spline spreads as wide as a disc of 1.29 times 2^k texels (equal second moments)
					float outer = 1.29 * exp2(float(level)) * texel_angle;
					float share = 0.0;

					for (int i = 0; i < HALO_DEPTH_SAMPLES; i++) {
						float u = reach * (float(i) + 0.5) / float(HALO_DEPTH_SAMPLES);
						share += froxel_halo_within(min(outer / u, PI), g) - froxel_halo_within(min(inner / u, PI), g);
					}

					halo += pyramid_level(halo_resolve_data.halo_tex, halo_resolve_data.halo_size, uv, level).rgb * share / float(HALO_DEPTH_SAMPLES);
					inner = outer;
				}

				return max(halo, vec3(0.0));
			}

		void main() {
			ivec2 id = ivec2(gl_GlobalInvocationID.xy);

			if (any(greaterThanEqual(id, ivec2(halo_resolve_data.halo_size)))) return;

			imageStore(out_halo, id, vec4(min(froxel_halo((vec2(id) + 0.5) / halo_resolve_data.halo_size), vec3(65000.0)), 1.0));
		}
	]],
}
local droplet_resolve_pass = {
	Name = "volumetric_froxel_droplet_resolve",
	ComputePass = true,
	IsEnabled = function()
		return froxel_fog.droplet_spread:Get()
	end,
	StorageImages = {
		{
			Name = "out_droplet",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "fragment",
			GetTexture = function()
				return froxels.droplet_resolved
			end,
		},
	},
	UniformBuffers = {
		{
			Name = "droplet_resolve_data",
			Block = {
				render3d.camera_block,
				{"droplet_tex", "int"},
				{"size", "vec2"},
			},
			Write = function(self, block)
				block.droplet_tex = self:GetTextureIndex(froxels.droplet_pyramid)
				block.size[0] = froxels.width
				block.size[1] = froxels.height
				return block
			end,
		},
	},
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, froxels.width, froxels.height, 1, desc, self.dynamic_offsets)
	end,
	Shader = atmosphere.DROPLET_SPREAD_GLSL .. froxel_fog.GetViewDirGLSL("droplet_resolve_data") .. froxel_fog.BSPLINE_GLSL .. PYRAMID_LEVEL_GLSL .. [[
		float droplet_within(float r, float radius) {
			return min(r * r / (radius * radius), 1.0);
		}

		vec3 froxel_droplet_spread(vec2 uv) {
			vec2 size = droplet_resolve_data.size;
			float max_level = floor(log2(max(size.x, size.y)));
			float texel_angle = length(get_view_dir(uv + vec2(0.0, 1.0 / size.y)) - get_view_dir(uv)) / length(get_view_dir(uv));
			// the optical depth from a level as wide as the spread gets: a fine one has none away from the source
			float reach_level = clamp(ceil(log2(2.0 * DROPLET_PEAK_RADIUS / (1.29 * texel_angle))), 0.0, max_level);
			vec4 around = pyramid_level(droplet_resolve_data.droplet_tex, size, uv, int(reach_level));
			float light = dot(around.rgb, vec3(0.2126, 0.7152, 0.0722));

			if (light <= 0.0) return vec3(0.0);

			float sharp_share;
			float radius;
			get_view_droplet_spread(around.a / light, sharp_share, radius);
			vec3 spread = vec3(0.0);
			float inner = 0.0;

			for (int level = 0; level <= int(max_level); level++) {
				// a box of 2^k texels read through the cubic B-spline spreads as wide as a disc of 1.29 times 2^k texels (equal second moments)
				float outer = 1.29 * exp2(float(level)) * texel_angle;
				spread += pyramid_level(droplet_resolve_data.droplet_tex, size, uv, level).rgb * (droplet_within(outer, radius) - droplet_within(inner, radius));
				inner = outer;

				if (inner >= radius) break;
			}

			return max(spread, vec3(0.0));
		}

		void main() {
			ivec2 id = ivec2(gl_GlobalInvocationID.xy);

			if (any(greaterThanEqual(id, ivec2(droplet_resolve_data.size)))) return;

			imageStore(out_droplet, id, vec4(min(froxel_droplet_spread((vec2(id) + 0.5) / droplet_resolve_data.size), vec3(65000.0)), 1.0));
		}
	]],
}
local composite_pass = {
	Name = "volumetric_fog",
	ComputePass = true,
	StorageImages = {{Attachment = "color"}, {Attachment = "medium"}},
	ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}, {"r16g16_sfloat", {"medium", "rg"}}},
	DescriptorSets = {
		{
			type = "combined_image_sampler",
			binding_index = 0,
			set_index = 2,
			args = froxel_fog.GetVolumeDescriptor,
		},
	},
	CustomDeclarations = [[
			layout(set = 2, binding = 0) uniform sampler3D froxel_volume;
		]],
	UniformBuffers = {
		{
			Name = "fog_data",
			Block = {
				render3d.camera_block,
				gbuffer_layout.block,
				{"source_tex", "int"},
				{"water_distance_tex", "int"},
				{"gi_screen_tex", "int"},
				{"lights", "uint64_t"},
				{"light_count", "int"},
				{"shadows", scene_lights.BuildShadowsBlockLayout()},
				medium_lighting.GetFroxelLightBlockField(),
				atmosphere.GetBlockLayout(),
				post_source.pre_exposure_block,
				{"cloud_view_tex", "int"},
				{"cloud_view_depth_tex", "int"},
				{"frame", "int"},
				{"fluid_scatter_tex", "int"},
				{"fluid_transmittance_tex", "int"},
				{"media_reference_tex", "int"},
				{"scatter_distance_tex", "int"},
				froxel_fog.halo_block,
			},
			Write = function(self, block)
				local cloud_view, cloud_view_depth = clouds.GetViewTextures()
				block.cloud_view_tex = cloud_view and self:GetTextureIndex(cloud_view) or -1
				block.cloud_view_depth_tex = cloud_view and self:GetTextureIndex(cloud_view_depth) or -1
				block.frame = system.GetFrameNumber() % 64
				block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("volumetric_fog"))

				if fluid_volumes.HasRaymarched() then
					local scatter, transmittance = fluid_volume_passes.GetViewTextures()
					block.fluid_scatter_tex = self:GetTextureIndex(scatter)
					block.fluid_transmittance_tex = self:GetTextureIndex(transmittance)
				else
					block.fluid_scatter_tex = -1
					block.fluid_transmittance_tex = -1
				end

				write_water_distance_texture(self, block, "water_distance_tex")
				write_gi_screen_texture(self, block, "gi_screen_tex")
				medium_lighting.WriteLightsBlock(self, block)
				media_reference.WriteCompositeBlock(self, block, "media_reference_tex")
				froxel_fog.WriteHaloBlock(
					self,
					block,
					froxel_lights.HasHalo() and not media_reference.IsShown(),
					froxel_fog.droplet_spread:Get()
				)
				block.scatter_distance_tex = self:GetTextureIndex(froxels.scatter_distance)
				return block
			end,
		},
	},
	Shader = [[
			#define ATMOSPHERE_LOG_MARCH 1
		]] .. scene_lights.GetLightGLSLCode() .. medium_lighting.GetSunHelpersGLSL("fog_data") .. [[

			float get_cloud_shadow_km(vec3 point);
			bool fog_cloud_shadows = true;
			float fog_jitter = 0.5;
			vec3 skybox_feel = vec3(1.0);
			#define ATMOSPHERE_CLOUD_SHADOW(point) (fog_cloud_shadows ? get_cloud_shadow_km(point) : 1.0)
			#define ATMOSPHERE_SCATTER_JITTER fog_jitter
		]] .. atmosphere.GetGLSLDefines("fog_data", "get_current_primary_sun_illuminance()") .. atmosphere.GetAerialPerspectiveGLSLCode() .. clouds.GetShadowGLSL("fog_data.shadows") .. [[
			float get_cloud_shadow_km(vec3 point) {
				return get_cloud_shadow(vec3(point.x, point.y - PLANET_RADIUS - SEA_LEVEL_HEIGHT, point.z) / (CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER));
			}

			float get_planet_distance(vec3 dir) {
				float t = ray_sphere_intersect(get_atmosphere_camera_origin(fog_data.camera_position.xyz), dir, PLANET_RADIUS).x;
				return t > 0.0 ? t : 1e30;
			}
		]] .. froxel_fog.GetSliceGLSL("fog_data") .. froxel_fog.GetViewDirGLSL("fog_data") .. screen_reconstruct.GetViewDepthGLSL("fog_data") .. froxel_fog.GetGLSL("fog_data") .. post_source.GetPreExposureGLSL("fog_data") .. media_reference.GetCompositeGLSL("fog_data") .. [[
]] .. froxel_fog.GetHaloGLSL("fog_data") .. [[

			vec3 integrate_air(vec3 origin, vec3 dir, float t_near, float t_far, vec3 primary_dir, int steps, out vec3 view_transmittance) {
				vec3 scattered = integrate_scattering(origin, dir, t_near, t_far, primary_dir, steps, vec2(1.0), 1.0, view_transmittance);

				bool primary_is_sun = dot(primary_dir, ATMOSPHERE_SKY_SUN_DIRECTION) > 0.9999;
				vec3 other_dir = primary_is_sun ? ATMOSPHERE_MOON_DIRECTION : ATMOSPHERE_SKY_SUN_DIRECTION;
				vec3 unused;
				scattered += integrate_scattering(origin, dir, t_near, t_far, other_dir, steps, vec2(1.0), 1.0, unused) * ((primary_is_sun ? ATMOSPHERE_SUN_DISC_ILLUMINANCE * ATMOSPHERE_MOON_SKY_SCALE : ATMOSPHERE_SUN_DISC_ILLUMINANCE) / ATMOSPHERE_SUN_ILLUMINANCE);

				return scattered;
			}

			vec3 far_air_source(vec3 p, vec3 up, vec3 ray_dir, vec3 light_dir, float density_r, float density_m, float elevation_jitter) {
				float mu = dot(ray_dir, light_dir);
				vec3 single = (RAYLEIGH_BETA * (density_r * phase_rayleigh(mu)) + MIE_BETA * (density_m * mie_phase(mu))) * sample_transmittance_lut(p, light_dir) * ATMOSPHERE_CLOUD_SHADOW(p);
				vec3 multi = ATMOSPHERE_SCATTERING_SOURCE_TEXTURE_INDEX != -1 ? sc_lookup_jittered(ATMOSPHERE_SCATTERING_SOURCE_TEXTURE_INDEX, length(p), dot(up, ray_dir), dot(up, light_dir), mu, elevation_jitter) : vec3(0.0);
				return (single + multi) * SUN_COLOR;
			}

			// past the handover distance (meters along the ray) the air in front of geometry is marched per pixel instead of read from the froxels, whose log slices cannot resolve air far from a high camera; it marches back to front from the hit so the steps crowd where the air is dense, and integrates the multiple scattering source, since the difference of two path lookups breaks for rays that end on the ground
			const int FAR_AIR_STEPS = 24;

			vec3 apply_far_air(vec3 color, vec3 ray_dir, vec3 sun_dir, float from_m, float to_m) {
				float scale = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
				vec3 origin = get_atmosphere_camera_origin(fog_data.camera_position.xyz);
				float fog_near;
				float fog_length;

				if (get_ground_fog_segment_with_ground_clip(origin, ray_dir, to_m * scale, false, fog_near, fog_length)) {
					float fog_far = fog_near + fog_length;
					fog_near = max(fog_near, from_m * scale);

					if (fog_far > fog_near) color = apply_ground_fog_segment(color, origin, ray_dir, fog_near, fog_far - fog_near, sun_dir, get_fog_sun_horizon_visibility(sun_dir), vec3(0.0), 1.0);
				}

				vec2 shell = ray_sphere_intersect(origin, ray_dir, ATMOSPHERE_RADIUS);
				float t_near = max(from_m * scale, shell.x);
				float t_far = min(to_m * scale, shell.y);

				if (t_far <= t_near) return color;

				bool primary_is_sun = dot(sun_dir, ATMOSPHERE_SKY_SUN_DIRECTION) > 0.9999;
				vec3 other_dir = primary_is_sun ? ATMOSPHERE_MOON_DIRECTION : ATMOSPHERE_SKY_SUN_DIRECTION;
				float other_illuminance = primary_is_sun ? ATMOSPHERE_SUN_DISC_ILLUMINANCE * ATMOSPHERE_MOON_SKY_SCALE : ATMOSPHERE_SUN_DISC_ILLUMINANCE;
				float segment = t_far - t_near;
				float elevation_jitter = fract(fog_jitter * 7.31 + 0.37) - 0.5;

				for (int i = 0; i < FAR_AIR_STEPS; i++) {
					float d0 = get_march_distance(float(i) / float(FAR_AIR_STEPS), segment);
					float d1 = get_march_distance(float(i + 1) / float(FAR_AIR_STEPS), segment);
					float step_size = d1 - d0;
					vec3 p = origin + ray_dir * (t_far - d0 - fog_jitter * step_size);
					vec3 up = normalize(p);
					float density_r = rayleigh_density(p);
					float density_m = mie_density(p);
					vec3 extinction = compute_view_tau(density_r, density_m, ozone_density(p));
					vec3 step_transmittance = exp(-extinction * step_size);
					vec3 source = far_air_source(p, up, ray_dir, sun_dir, density_r, density_m, elevation_jitter) * ATMOSPHERE_SUN_ILLUMINANCE + far_air_source(p, up, ray_dir, other_dir, density_r, density_m, elevation_jitter) * other_illuminance;
					vec3 weight = mix(vec3(step_size), (1.0 - step_transmittance) / max(extinction, vec3(1e-9)), greaterThan(extinction, vec3(1e-9)));
					color = color * step_transmittance + source * weight * skybox_feel;
				}

				return color;
			}

			void main() {
				if (!pass_init()) return;
				float pre_exposure = get_pre_exposure();
				vec4 scene = texture(TEXTURE(fog_data.source_tex), in_uv);
				scene.rgb /= pre_exposure;
				float depth = texture(TEXTURE(fog_data.depth_tex), in_uv).r;
				float air_distance = fog_data.water_distance_tex != -1 ? texture(TEXTURE(fog_data.water_distance_tex), in_uv).b : -1.0;
				vec3 view_dir = get_view_dir(in_uv);
				float hit_distance = -1.0;

				if (depth > 0.0) {
					hit_distance = get_view_depth(in_uv, depth) * length(view_dir);
				}

				if (air_distance >= 0.0) {
					hit_distance = hit_distance >= 0.0 ? min(air_distance, hit_distance) : air_distance;
				}

				float scale = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
				float froxel_end = FROXEL_FAR * length(view_dir) * scale;
				vec3 sun_dir = get_current_primary_sun_direction();
				vec3 ray_dir = normalize(mat3(fog_data.inv_view) * view_dir);
				skybox_feel = get_skybox_feel(ray_dir, fog_data.camera_position.xyz);
				fog_jitter = fract(52.9829189 * fract(dot(pass_coord + 5.588238 * float(fog_data.frame), vec2(0.06711056, 0.00583715))));
				vec4 cloud = vec4(0.0, 0.0, 0.0, 1.0);
				float cloud_depth = 1e30;
				vec3 cloud_front = vec3(0.0);
				vec3 seen_behind = vec3(0.0);

				if (fog_data.cloud_view_tex >= 0) {
					cloud = textureLod(TEXTURE(fog_data.cloud_view_tex), in_uv, 0.0);
					cloud.rgb /= CLOUD_RADIANCE_SCALE;
					cloud_depth = textureLod(TEXTURE(fog_data.cloud_view_depth_tex), in_uv, 0.0).r;

					if (hit_distance >= 0.0 && hit_distance < cloud_depth) cloud = vec4(0.0, 0.0, 0.0, 1.0);
				}

				vec3 color;

				if (hit_distance < 0.0 && ATMOSPHERE_ENABLED != 0) {
					vec3 origin = get_atmosphere_camera_origin(fog_data.camera_position.xyz);
					vec3 sky_dir = get_sky_lookup_dir(ray_dir, origin, sun_dir);
					float ground = get_planet_distance(sky_dir);
					float edge = min(ray_sphere_intersect(origin, sky_dir, ATMOSPHERE_RADIUS).y, ground);
					float cloud_km = min(cloud_depth * scale, edge);
					vec3 full_transmittance;
					vec3 full_scattered = get_volumetric_fog(in_uv, -1.0, full_transmittance);
					float layer_transmittance = get_fog_layer_transmittance(in_uv, -1.0);
					vec3 front_transmittance = full_transmittance;
					vec3 front_scattered = full_scattered;
					vec3 behind_scattered = vec3(0.0);
					bool air_past_volume = edge > froxel_end;
					fog_cloud_shadows = false;

					if (cloud_km <= froxel_end) {
						front_scattered = get_volumetric_fog(in_uv, cloud_depth, front_transmittance);
						behind_scattered = full_scattered - front_scattered;

						if (air_past_volume) {
							vec3 tail_transmittance;
							behind_scattered += full_transmittance * integrate_air(origin, sky_dir, froxel_end, edge, sun_dir, 32, tail_transmittance);
						}
					} else if (air_past_volume) {
						vec3 before_transmittance;
						vec3 before = integrate_air(origin, sky_dir, froxel_end, cloud_km, sun_dir, 24, before_transmittance);
						front_scattered = full_scattered + full_transmittance * before;
						front_transmittance = full_transmittance * before_transmittance;
						vec3 after_transmittance;
						behind_scattered = front_transmittance * integrate_air(origin, sky_dir, cloud_km, edge, sun_dir, 24, after_transmittance);
					}

					color = (front_scattered + front_transmittance * cloud.rgb + cloud.a * behind_scattered) * skybox_feel + cloud.a * layer_transmittance * scene.rgb + media_reference_inscatter(in_uv, hit_distance) / pre_exposure + froxel_halo(in_uv) + froxel_droplet(in_uv);
					seen_behind = front_transmittance * cloud.rgb * skybox_feel + cloud.a * layer_transmittance * scene.rgb;
				} else {
					float froxel_distance = hit_distance;

					if (hit_distance >= 0.0) {
						float camera_altitude = length(get_atmosphere_camera_origin(fog_data.camera_position.xyz)) - PLANET_RADIUS;
						float handover = FROXEL_FAR * length(view_dir) * (1.0 - smoothstep(4.0, 16.0, camera_altitude));

						if (ATMOSPHERE_ENABLED != 0 && hit_distance > handover) {
							if (cloud.a < 1.0 && cloud_depth > handover) {
								scene.rgb = apply_far_air(scene.rgb, ray_dir, sun_dir, cloud_depth, hit_distance) * cloud.a + cloud.rgb * skybox_feel;
								scene.rgb = apply_far_air(scene.rgb, ray_dir, sun_dir, handover, cloud_depth);
								cloud = vec4(0.0, 0.0, 0.0, 1.0);
							} else {
								scene.rgb = apply_far_air(scene.rgb, ray_dir, sun_dir, handover, hit_distance);
							}

							froxel_distance = handover;
						}

						cloud_front = cloud.rgb * skybox_feel;
						scene.rgb *= cloud.a;
					}

					vec3 fog_transmittance;
					vec3 fog_scattered = get_volumetric_fog(in_uv, froxel_distance, fog_transmittance);
					vec3 sharp = scene.rgb * fog_transmittance;

					if (fog_data.droplet_tex >= 0 && hit_distance >= 0.0) {
						float sharp_share;
						float radius;
						get_view_droplet_spread(-log(max(get_fog_layer_transmittance(in_uv, froxel_distance), 1e-30)), sharp_share, radius);
						sharp *= sharp_share;
					}

					color = sharp + fog_scattered * skybox_feel + media_reference_inscatter(in_uv, hit_distance) / pre_exposure + froxel_halo(in_uv) + froxel_droplet(in_uv);
					seen_behind = sharp;

					if (fog_data.cloud_view_tex >= 0 && cloud.a < 1.0) {
						vec3 front_transmittance;
						vec3 front_scattered = get_volumetric_fog(in_uv, froxel_distance >= 0.0 ? min(cloud_depth, froxel_distance) : cloud_depth, front_transmittance);
						color = (front_scattered + cloud.a * (fog_scattered - front_scattered)) * skybox_feel + front_transmittance * cloud_front + sharp + froxel_droplet(in_uv);
					}
				}

				if (fog_data.fluid_scatter_tex >= 0) {
					vec4 fluid = textureLod(TEXTURE(fog_data.fluid_scatter_tex), in_uv, 0.0);

					if (fluid.a >= 0.0) {
						vec3 fluid_transmittance = textureLod(TEXTURE(fog_data.fluid_transmittance_tex), in_uv, 0.0).rgb;
						vec3 front_transmittance;
						vec3 front_scattered = get_volumetric_fog(in_uv, fluid.a, front_transmittance);
						color = front_scattered * skybox_feel + front_transmittance * fluid.rgb / pre_exposure + fluid_transmittance * (color - front_scattered * skybox_feel);
					}
				}

				set_color(vec4(min(color * pre_exposure, vec3(65504.0)), scene.a));
				float shown = dot(color, vec3(0.2126, 0.7152, 0.0722));
				set_medium(vec2(shown > 0.0 ? clamp(1.0 - dot(seen_behind, vec3(0.2126, 0.7152, 0.0722)) / shown, 0.0, 1.0) : 0.0, textureLod(TEXTURE(fog_data.scatter_distance_tex), in_uv, 0.0).r));
			}
		]],
	OnPreDraw = function(self, cmd, frame, desc)
		froxel_fog.BindVolume(self, desc)
	end,
}
return RenderPass.RegisterPass{
	Name = "volumetric_fog",
	Group = "volumetrics",
	SceneColorFramebuffer = function()
		return render3d.IsPassEnabled("volumetric_fog") and
			render3d.pipelines.volumetric_fog:GetFramebuffer() or
			nil
	end,
	Pipelines = {
		depth_pass,
		gi_pass,
		froxel_lights.pass,
		froxel_lights.filter_pass,
		froxel_lights.spread_pass,
		media_reference.pass,
		scatter_pass,
		temporal_pass,
		integrate_pass,
		halo_pyramid_pass,
		halo_resolve_pass,
		droplet_pyramid_pass,
		droplet_resolve_pass,
		fluid_volume_passes.view,
		composite_pass,
	},
}
