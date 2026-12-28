local Vec3 = import("goluwa/structs/vec3.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local ShadowMap = import("goluwa/render3d/shadows/map.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local terrain_shadow = import("goluwa/render3d/shadows/terrain_shadow.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local directional_shadows = {}
directional_shadows.MAX_CASCADES = 4
directional_shadows.bias = {normal = 1, light = 1, contact = 8}

function directional_shadows.GetPrimarySun(lights)
	for i, light in ipairs(lights) do
		if light.Type == "light_sun" then return light, i - 1 end
	end

	return nil, -1
end

function directional_shadows.GetPrimarySunDirection(lights)
	local sun_dir = Vec3(0, 1, 0)
	local sun = directional_shadows.GetPrimarySun(lights)

	if sun then sun_dir = sun.Owner.transform:GetRotation():GetBackward() end

	return sun_dir
end

function directional_shadows.GetPrimarySunIlluminance(lights)
	local sun = directional_shadows.GetPrimarySun(lights)

	if sun then return sun:GetPhotometricAmount() end

	return atmosphere.GetSunIlluminance()
end

function directional_shadows.GetPrimarySunColor(lights)
	local sun = directional_shadows.GetPrimarySun(lights)

	if sun then return Vec3(sun.Color.r, sun.Color.g, sun.Color.b) end

	return Vec3(1, 1, 1)
end

function directional_shadows.BuildFogShadowBlockLayout()
	local max_cascades = directional_shadows.MAX_CASCADES
	local layout = {
		{"light_space_matrices", "mat4", max_cascades},
		{"cascade_splits", "float", max_cascades},
		{"cascade_texel_world_sizes", "float", max_cascades},
		{"shadow_map_indices", "int", max_cascades},
		{"cascade_count", "int"},
		unpack(clouds.GetShadowBlockLayout()),
	}

	for _, field in ipairs(terrain_shadow.GetShadowBlockLayout()) do
		layout[#layout + 1] = field
	end

	return layout
end

function directional_shadows.WriteFogShadowBlock(self, shadow_block, lights)
	local sun = directional_shadows.GetPrimarySun(lights)
	local max_cascades = directional_shadows.MAX_CASCADES

	for i = 0, max_cascades - 1 do
		shadow_block.shadow_map_indices[i] = -1
		shadow_block.cascade_splits[i] = -1
		shadow_block.cascade_texel_world_sizes[i] = 0
	end

	shadow_block.cascade_count = 0
	clouds.WriteShadowBlock(self, shadow_block)
	terrain_shadow.WriteShadowBlock(self, shadow_block)

	if not sun then return end

	local cascade_slot = 1
	local sun_entity = sun.Owner

	for _, shadow_map in ipairs(ShadowMap.GetActiveMaps()) do
		if shadow_map:IsEnabled() and shadow_map.light == sun_entity then
			for i = 1, shadow_map:GetCascadeCount() do
				if cascade_slot > directional_shadows.MAX_CASCADES then break end

				shadow_block.shadow_map_indices[cascade_slot - 1] = self:GetTextureIndex(shadow_map:GetDepthTexture(i))
				shadow_map:GetLightSpaceMatrix(i):CopyToFloatPointer(shadow_block.light_space_matrices[cascade_slot - 1])
				shadow_block.cascade_splits[cascade_slot - 1] = shadow_map:GetCascadeSplits()[i] or -1
				shadow_block.cascade_texel_world_sizes[cascade_slot - 1] = shadow_map:GetCascadeTexelWorldSize(i)
				cascade_slot = cascade_slot + 1
			end
		end
	end

	shadow_block.cascade_count = cascade_slot - 1
end

directional_shadows.SUN_DROPLET_DEPTH_GLSL = [[
	float get_sun_droplet_depth(float3 world_pos, float3 sun_dir) {
		return -log(max(get_cloud_shadow(world_pos), 1e-30)) - log(max(get_ground_fog_sun_transmittance(get_atmosphere_camera_origin(world_pos), sun_dir).g, 1e-30));
	}
]]
local POISSON_DISK_VALUES = [==[
				float2(-0.326, -0.406),
				float2(-0.840, -0.074),
				float2(-0.696,  0.457),
				float2(-0.203,  0.621),
				float2( 0.962, -0.195),
				float2( 0.473, -0.480),
				float2( 0.519,  0.767),
				float2( 0.185, -0.893),
				float2( 0.507,  0.064),
				float2( 0.896,  0.412),
				float2(-0.322, -0.933),
				float2(-0.792, -0.598)
]==]

local function getCascadeIndexGLSL(block_macro)
	local src = [==[
			int getCascadeIndex(float3 world_pos) {
				float dist = -(mul(float4(world_pos, 1.0), @@BLOCK@@.view)).z;

				for (int i = 0; i < @@BLOCK@@.shadows.cascade_count; i++) {
					if (dist < @@BLOCK@@.shadows.cascade_splits[i]) {
						return i;
					}
				}

				return @@BLOCK@@.shadows.cascade_count - 1;
			}
]==]
	return (src:gsub("@@BLOCK@@", block_macro))
end

local function shadowSearchBodyGLSL(block_macro, cascade_call)
	local src = [==[
			int cascade_count = @@BLOCK@@.shadows.cascade_count;

			if (cascade_count <= 0) return 1.0;

			int cascade_idx = max(getCascadeIndex(world_pos), 0);
			float dist = -(mul(float4(world_pos, 1.0), @@BLOCK@@.view)).z;
			float shadow = -1.0;

			for (; cascade_idx < cascade_count; cascade_idx++) {
				shadow = @@CASCADE_MAIN@@;
				if (shadow >= 0.0) break;
			}

			if (shadow < 0.0) return get_terrain_shadow(world_pos);

			shadow_texel_world_size = @@BLOCK@@.shadows.cascade_texel_world_sizes[cascade_idx];

			if (cascade_idx < cascade_count - 1) {
				float previous_split = cascade_idx > 0 ? @@BLOCK@@.shadows.cascade_splits[cascade_idx - 1] : 0.0;
				float current_split = @@BLOCK@@.shadows.cascade_splits[cascade_idx];
				float cascade_span = max(current_split - previous_split, 0.0001);
				float blend_band = max(cascade_span * 0.15, shadow_texel_world_size * 48.0);
				float blend_start = current_split - blend_band;

				if (dist > blend_start) {
					float next_shadow = @@CASCADE_NEXT@@;

					if (next_shadow >= 0.0) {
						float blend = clamp((dist - blend_start) / max(current_split - blend_start, 0.0001), 0.0, 1.0);
						shadow = lerp(shadow, next_shadow, blend);
						shadow_texel_world_size = @@BLOCK@@.shadows.cascade_texel_world_sizes[cascade_idx + 1];
					}
				}
			}

			shadow = min(shadow, get_terrain_shadow(world_pos));

			return shadow;
]==]
	src = (src:gsub("@@BLOCK@@", block_macro))
	src = (src:gsub("@@CASCADE_MAIN@@", string.format(cascade_call, "cascade_idx")))
	src = (src:gsub("@@CASCADE_NEXT@@", string.format(cascade_call, "cascade_idx + 1")))
	return src
end

function directional_shadows.GetMediumDirectionalShadowGLSL(block_name, result_fn_name)
	result_fn_name = result_fn_name or "get_fog_sun_visibility"
	local header = "\t\t\t#define MEDIUM_DIRECTIONAL_SHADOW_BLOCK " .. block_name .. "\n" .. "\t\t\t#define MEDIUM_DIRECTIONAL_SHADOW_FN " .. result_fn_name .. "\n\n"
	local body = shadowSearchBodyGLSL(
		"MEDIUM_DIRECTIONAL_SHADOW_BLOCK",
		"sampleMediumShadowCascade(%s, world_pos, light_dir)"
	)
	return header .. clouds.GetShadowGLSL("MEDIUM_DIRECTIONAL_SHADOW_BLOCK.shadows") .. terrain_shadow.GetShadowGLSL("MEDIUM_DIRECTIONAL_SHADOW_BLOCK.shadows") .. getCascadeIndexGLSL("MEDIUM_DIRECTIONAL_SHADOW_BLOCK") .. [[

			static float shadow_texel_world_size = 0.0;


			bool projectMediumShadowMap(float4x4 light_space_matrix, float3 world_pos, out float3 proj_coords) {
				float4 light_space_pos = mul(float4(world_pos, 1.0), light_space_matrix);
				proj_coords = light_space_pos.xyz / light_space_pos.w;
				proj_coords.xy = proj_coords.xy * 0.5 + 0.5;
				return !(
					proj_coords.z > 1.0 ||
					proj_coords.z < 0.0 ||
					proj_coords.x < 0.002 ||
					proj_coords.x > 0.998 ||
					proj_coords.y < 0.002 ||
					proj_coords.y > 0.998
				);
			}

			float sampleMediumShadowProjection(int shadow_map_idx, float3 proj_coords, float filter_radius_texels) {
				float2 shadow_size = float2(texture_size(TEXTURE(shadow_map_idx), 0));
				float2 texel_size = 1.0 / shadow_size;
				float current_depth = proj_coords.z;
				float receiver_bias = 0.00002;
				float visibility = 0.0;
				const float2 POISSON_DISK[12] = float2[12](
					]] .. POISSON_DISK_VALUES .. [[
				);

				for (int i = 0; i < 12; ++i) {
					float2 offset = POISSON_DISK[i] * filter_radius_texels * texel_size;
					float pcf_depth = TEXTURE(shadow_map_idx).SampleLevel(proj_coords.xy + offset, 0.0).r;
					visibility += current_depth - receiver_bias > pcf_depth ? 0.0 : 1.0;
				}

				return visibility / 12.0;
			}

			float sampleMediumShadowCascade(int cascade_idx, float3 world_pos, float3 light_dir) {
				if (cascade_idx < 0 || cascade_idx >= MEDIUM_DIRECTIONAL_SHADOW_BLOCK.shadows.cascade_count) return -1.0;

				int shadow_map_idx = MEDIUM_DIRECTIONAL_SHADOW_BLOCK.shadows.shadow_map_indices[cascade_idx];
				if (shadow_map_idx < 0) return -1.0;

				float3 proj_coords;

				if (!projectMediumShadowMap(MEDIUM_DIRECTIONAL_SHADOW_BLOCK.shadows.light_space_matrices[cascade_idx], world_pos, proj_coords)) {
					return -1.0;
				}

				return sampleMediumShadowProjection(shadow_map_idx, proj_coords, 1.35);
			}

			float ]] .. result_fn_name .. [[_without_clouds(float3 world_pos, float3 light_dir) {
				]] .. body .. [[
			}

			float MEDIUM_DIRECTIONAL_SHADOW_FN(float3 world_pos, float3 light_dir) {
				if (get_fog_sun_horizon_visibility(light_dir) <= 0.0001) {
					return 0.0;
				}

				float cloud_shadow = get_cloud_shadow(world_pos);

				if (cloud_shadow <= 0.0001) return 0.0;

				return cloud_shadow * ]] .. result_fn_name .. [[_without_clouds(world_pos, light_dir);
			}

				#undef MEDIUM_DIRECTIONAL_SHADOW_FN
				#undef MEDIUM_DIRECTIONAL_SHADOW_BLOCK
		]]
end

local SHADOW_PROJECTION_GLSL = glsl_common.GetHashGLSL() .. [[
			static float shadow_ray_reach = 0.0;
			// how far into what casts the shadow the light fades by a factor of e, in world units, for a body of hair that is no solid surface. 0 for a hard edge
			static float shadow_fade_depth = 0.0;

			static const float SOFT_SHADOW_MAX_BLOCKER_DISTANCE = 30.0;
			static const float SOFT_SHADOW_MAX_TEXELS = 32.0;
			static const float SOFT_SHADOW_WIDE_MAX_TEXELS = 128.0;

			float sampleSoftShadowMap(
				int shadow_map_idx,
				float3 proj_coords,
				float2 shadow_size,
				float texel_world_size,
				float depth_per_meter,
				float tan_slope,
				float3 world_pos,
				float filter_radius_texels,
				float sun_radius_tan,
				float max_texels,
				float noise_phase
			) {
				float search_texels = min(sun_radius_tan * SOFT_SHADOW_MAX_BLOCKER_DISTANCE / texel_world_size, max_texels);

				if (search_texels <= filter_radius_texels) return -1.0;

				float angle = (pcg_unorm(pcg3d(asuint(world_pos)).x) + noise_phase) * 6.2831853;
				float2x2 rotation = float2x2(cos(angle), sin(angle), -sin(angle), cos(angle));
				float tolerance_per_meter = tan_slope * depth_per_meter;
				const float2 SEARCH[5] = float2[5](float2(0.0), float2(0.7, 0.0), float2(-0.7, 0.0), float2(0.0, 0.7), float2(0.0, -0.7));
				float blocker_sum = 0.0;
				float blocker_count = 0.0;

				for (int i = 0; i < 5; i++) {
					float2 offset = mul(SEARCH[i], rotation) * search_texels;
					float tolerance = length(offset) * texel_world_size * tolerance_per_meter;
					float4 depths = TEXTURE(shadow_map_idx).GatherRed(proj_coords.xy + offset / shadow_size);
					float4 blocker = float4((depths < float4(proj_coords.z - tolerance)));
					blocker_sum += dot(blocker, depths);
					blocker_count += dot(blocker, float4(1.0));
				}

				if (blocker_count <= 0.0) return -1.0;

				float blocker_distance = (proj_coords.z - blocker_sum / blocker_count) / depth_per_meter;
				float radius_texels = min(blocker_distance * sun_radius_tan / texel_world_size, max_texels);

				if (radius_texels <= filter_radius_texels) return -1.0;

				shadow_ray_reach = max(shadow_ray_reach, max(max(search_texels * 0.7, radius_texels) * texel_world_size * tan_slope, min(blocker_distance, texel_world_size / sun_radius_tan)));

				const float2 POISSON_DISK[12] = float2[12](
					]] .. POISSON_DISK_VALUES .. [[
				);
				float visibility = 0.0;

				for (int i = 0; i < 12; i++) {
					float2 offset = mul(POISSON_DISK[i], rotation) * radius_texels;
					float tolerance = length(offset) * texel_world_size * tolerance_per_meter;
					float2 st = (proj_coords.xy + offset / shadow_size) * shadow_size - 0.5;
					float2 f = frac(st);
					float4 depths = TEXTURE(shadow_map_idx).GatherRed((floor(st) + 1.0) / shadow_size);
					float4 lit = step(float4(proj_coords.z - tolerance), depths);
					visibility += lerp(lerp(lit.w, lit.z, f.x), lerp(lit.x, lit.y, f.x), f.y);
				}

				return visibility / 12.0;
			}

			float sampleShadowMap(
				int shadow_map_idx,
				float4x4 light_space_matrix,
				float texel_world_size,
				float depth_quantum,
				float3 world_pos,
				float3 normal,
				float3 light_dir,
				float filter_radius_texels,
				float sun_radius_tan,
				float max_texels,
				float noise_phase,
				float normal_bias,
				float light_bias
			) {
				// a fade finer than the map would be as good as a hard edge
				if (shadow_fade_depth > 0.0) {
					shadow_fade_depth = max(shadow_fade_depth, texel_world_size);
					filter_radius_texels = max(filter_radius_texels, 3.0);
					sun_radius_tan = 0.0;
				}

				float n_dot_l = clamp(dot(normal, light_dir), 0.0, 1.0);
				float slope = sqrt(1.0 - n_dot_l * n_dot_l);
				float3 depth_row = float3(light_space_matrix[0].z, light_space_matrix[1].z, light_space_matrix[2].z);
				float depth_step_world = 2.0 * depth_quantum / max(length(depth_row), 1e-8);
				float3 offset_pos = world_pos +
					normal * (texel_world_size * (0.5 + 1.5 * slope) * filter_radius_texels * normal_bias) +
					light_dir * max(texel_world_size * 0.25, depth_step_world) * light_bias;
				float4 light_space_pos = mul(float4(offset_pos, 1.0), light_space_matrix);
				float3 proj_coords = light_space_pos.xyz / light_space_pos.w;
				proj_coords.xy = proj_coords.xy * 0.5 + 0.5;
				float2 shadow_size = float2(texture_size(TEXTURE(shadow_map_idx), 0));
				float footprint_texels = sun_radius_tan > 0.0 ? max_texels : filter_radius_texels;
				float2 edge = (footprint_texels + 1.0) / shadow_size;

				if (
					proj_coords.z > 1.0 ||
					proj_coords.z < 0.0 ||
					any((proj_coords.xy < edge)) ||
					any((proj_coords.xy > 1.0 - edge))
				) {
					return -1.0;
				}

				if (sun_radius_tan > 0.0) {
					float soft = sampleSoftShadowMap(
						shadow_map_idx,
						proj_coords,
						shadow_size,
						texel_world_size,
						max(length(depth_row), 1e-8),
						min(slope / max(n_dot_l, 0.2), 5.0),
						world_pos,
						filter_radius_texels,
						sun_radius_tan,
						max_texels,
						noise_phase
					);

					if (soft >= 0.0) return soft;
				}

				float visibility = 0.0;

				// wide and smooth, so that nothing shows of the texels as what is thinner than one moves across them
				if (shadow_fade_depth > 0.0) {
					for (int k = 0; k < 9; ++k) {
						float2 tap = float2(k % 3, k / 3) - 1.0;
						float2 st = (proj_coords.xy + tap * filter_radius_texels * 0.4 / shadow_size) * shadow_size - 0.5;
						float2 f = frac(st);
						float4 depths = TEXTURE(shadow_map_idx).GatherRed((floor(st) + 1.0) / shadow_size);
						float4 lit = exp(min(depths - proj_coords.z, float4(0.0)) / (max(length(depth_row), 1e-8) * shadow_fade_depth));
						visibility += lerp(lerp(lit.w, lit.z, f.x), lerp(lit.x, lit.y, f.x), f.y) * (2.0 - abs(tap.x)) * (2.0 - abs(tap.y));
					}

					return visibility / 16.0;
				}

				for (int j = 0; j < 2; ++j) {
					for (int i = 0; i < 2; ++i) {
						float2 st = (proj_coords.xy + (float2(i, j) - 0.5) * filter_radius_texels / shadow_size) * shadow_size - 0.5;
						float2 f = frac(st);
						float4 depths = TEXTURE(shadow_map_idx).GatherRed((floor(st) + 1.0) / shadow_size);
						float4 lit = step(float4(proj_coords.z), depths);
						visibility += lerp(lerp(lit.w, lit.z, f.x), lerp(lit.x, lit.y, f.x), f.y);
					}
				}

				return visibility * 0.25;
			}
	]]

function directional_shadows.GetSurfaceDirectionalShadowGLSL(block_name, result_fn_name)
	result_fn_name = result_fn_name or "calculateShadow"
	local header = (
			"\t\t\t#define DIRECTIONAL_SHADOW_BLOCK " .. block_name .. "\n" .. "\t\t\t#define DIRECTIONAL_SHADOW_FN " .. result_fn_name .. "\n\n"
		)
	local body = shadowSearchBodyGLSL(
		"DIRECTIONAL_SHADOW_BLOCK",
		"sampleShadowCascade(%s, world_pos, normal, light_dir, sun_radius_tan, max_texels)"
	)
	return header .. clouds.GetShadowGLSL("DIRECTIONAL_SHADOW_BLOCK.shadows") .. terrain_shadow.GetShadowGLSL("DIRECTIONAL_SHADOW_BLOCK.shadows") .. getCascadeIndexGLSL("DIRECTIONAL_SHADOW_BLOCK") .. "\n" .. SHADOW_PROJECTION_GLSL .. [[

			static float shadow_texel_world_size = 0.0;

			]] .. directional_shadows.SUN_DROPLET_DEPTH_GLSL .. [[

			float sampleShadowCascade(int cascade_idx, float3 world_pos, float3 normal, float3 light_dir, float sun_radius_tan, float max_texels) {
				if (cascade_idx < 0 || cascade_idx >= DIRECTIONAL_SHADOW_BLOCK.shadows.cascade_count) return -1.0;

				int shadow_map_idx = DIRECTIONAL_SHADOW_BLOCK.shadows.shadow_map_indices[cascade_idx];
				if (shadow_map_idx < 0) return -1.0;

				return sampleShadowMap(
					shadow_map_idx,
					DIRECTIONAL_SHADOW_BLOCK.shadows.light_space_matrices[cascade_idx],
					DIRECTIONAL_SHADOW_BLOCK.shadows.cascade_texel_world_sizes[cascade_idx],
					DIRECTIONAL_SHADOW_BLOCK.shadows.cascade_depth_quanta[cascade_idx],
					world_pos,
					normal,
					light_dir,
					1.0,
					sun_radius_tan,
					max_texels,
					DIRECTIONAL_SHADOW_BLOCK.shadows.noise_phase,
					DIRECTIONAL_SHADOW_BLOCK.shadows.sun_normal_bias,
					DIRECTIONAL_SHADOW_BLOCK.shadows.sun_light_bias
				);
			}

			float calculateShadowUnfaded(float3 world_pos, float3 normal, float3 light_dir, float sun_radius_tan, float max_texels) {
				]] .. body .. [[
			}

			float DIRECTIONAL_SHADOW_FN(float3 world_pos, float3 normal, float3 light_dir) {
				shadow_ray_reach = 0.0;
				float disc_share;
				float cone_radius;
				get_sun_spread(get_sun_droplet_depth(world_pos, light_dir), disc_share, cone_radius);
				float wide = disc_share < 0.97 ? calculateShadowUnfaded(world_pos, normal, light_dir, tan(cone_radius), SOFT_SHADOW_WIDE_MAX_TEXELS) : 1.0;
				// the contact ray is hard and multiplies the whole result, so only the disc's penumbra may lengthen it
				shadow_ray_reach = 0.0;

				if (disc_share < 0.03) return wide;

				return lerp(wide, calculateShadowUnfaded(world_pos, normal, light_dir, tan(SUN_ANGULAR_RADIUS), SOFT_SHADOW_MAX_TEXELS), disc_share < 0.97 ? disc_share : 1.0);
			}

				#undef DIRECTIONAL_SHADOW_FN
				#undef DIRECTIONAL_SHADOW_BLOCK
		]]
end

function directional_shadows.GetLocalDirectionalShadowGLSL(block_name)
	return (
			[[
		float calculateLocalDirectionalShadow(float3 world_pos, float3 normal, float3 light_dir) {
			int shadow_map_idx = ]] .. block_name .. [[.shadows.local_directional_shadow_map_index;

			if (shadow_map_idx < 0) return 1.0;

			float shadow = sampleShadowMap(
				shadow_map_idx,
				]] .. block_name .. [[.shadows.local_directional_light_space_matrix,
				]] .. block_name .. [[.shadows.local_directional_shadow_texel_world_size,
				]] .. block_name .. [[.shadows.local_directional_depth_quantum,
				world_pos,
				normal,
				light_dir,
				2.0,
				0.0,
				SOFT_SHADOW_MAX_TEXELS,
				0.0,
				1.0,
				1.0
			);

			return shadow < 0.0 ? 1.0 : shadow;
		}
		]]
		)
end

return directional_shadows
