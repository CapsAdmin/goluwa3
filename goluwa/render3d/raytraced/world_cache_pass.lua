local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local world_cache = import("goluwa/render3d/raytraced/world_cache.lua")
local air_cache = import("goluwa/render3d/raytraced/air_cache.lua")
local froxel_lights = import("goluwa/render3d/media/froxel_lights.lua")
local BINDING_EMITTERS = 13
local BINDING_LIST = 14
local SCENE_BINDINGS = {scene = 8, hit = 30, materials = 11, light_grid = 12}
local COMPACT_ROW = 2048
local UPDATE_LOCAL_SIZE = 64
local UPDATE_ROW_GROUPS = 4096
-- a cell read in the last ACTIVE_FRAMES frames takes samples, one nothing has read for EVICT_FRAMES is freed
local ACTIVE_FRAMES = 8
local EVICT_FRAMES = 600
local LIST_GLSL = string.format(
	[[
	struct WorldCacheList {
		uint count;
		uint groups_x;
		uint groups_y;
		uint groups_z;
		uint active[2];
		uint near[2];
		uint mid[2];
		uint ids[];
	};

	// the part of the cells that take a sample each frame. the cells rays from the screen read come first, with up to three quarters of the budget, then the cells those read, with up to three quarters of what is left; the rest goes to the cells only deeper cells and the air cache read, which are many (every air cache ray asks for one) and matter least
	float world_cache_share(uint depth, uint frame, float budget) {
		float near = float(world_cache_list.near[(frame + 1u) & 1u]);
		float mid = float(world_cache_list.mid[(frame + 1u) & 1u]);
		float far = max(float(world_cache_list.active[(frame + 1u) & 1u]) - near - mid, 0.0);
		float near_share = min(0.75 * budget / max(near, 1.0), 1.0);

		if (depth == 0u) return near_share;

		budget -= near_share * near;
		float mid_share = min(0.75 * budget / max(mid, 1.0), 1.0);

		if (depth == 1u) return mid_share;

		return min((budget - mid_share * mid) / max(far, 1.0), 1.0);
	}
	[vk::binding(%d, 0)] GLSLShaderStorageBuffer<WorldCacheList, Std430DataLayout> world_cache_list;
]],
	BINDING_LIST
)

local function pass_block(extra)
	local layout = {
		render3d.camera_block,
		post_source.pre_exposure_block,
		scene_hits.block,
		atmosphere.GetBlockLayout(),
		{"primary_sun_illuminance", "float"},
		{"env_tex", "int"},
		{"budget", "float"},
		{"capacity", "int"},
		{"air_address", "uint64_t"},
		{"air_emitters", "int"},
	}
	return {
		Name = "world_cache_pass_data",
		Block = layout,
		Write = function(self, block)
			local lights = render3d.GetLights()
			atmosphere.WriteBlock(
				self,
				block,
				render3d.GetCamera():GetPosition(),
				directional_shadows.GetPrimarySunDirection(lights)
			)
			block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
			block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
			local state = world_cache.GetBuffers()
			block.budget = state.budget
			block.capacity = state.list_capacity
			block.air_address = air_cache.IsActive() and air_cache.GetState().address or 0
			-- where the fog samples the emitters itself, every medium takes their light from it
			block.air_emitters = froxel_lights.GetEmitterCount() == 0 and 1 or 0
			return block
		end,
	}
end

local function bind_list(self, desc)
	local state = world_cache.GetBuffers()
	self:UpdateDescriptorSet("storage_buffer", desc, BINDING_LIST, 0, state.list, state.list:GetSize())
end

local function bind_scene(self, cmd, frame, desc)
	scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
	local emitters = scene_emitters.BuildActive(cmd)
	self:UpdateDescriptorSet("storage_buffer", desc, BINDING_EMITTERS, 0, emitters, emitters:GetSize())
end

local function hit_glsl(defines)
	return glsl_common.GetHashGLSL() .. glsl_common.GetConstantsGLSL() .. render3d.GetEmissiveGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. ibl.GetEnvironmentGLSLCode() .. "#define SCENE_HIT_SKY_RAYS 1\n" .. defines .. string.format("#define SCENE_HIT_MASK 0x%02X\n", scene_instances.MASK_SURFACES) .. post_source.GetPreExposureGLSL("world_cache_pass_data") .. atmosphere.GetGLSLDefines("world_cache_pass_data", "world_cache_pass_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. scene_hits.GetGLSL("world_cache_pass_data") .. scene_emitters.GetGLSL() .. scene_emitters.GetLightGLSL()
end

local function pass_compact()
	return {
		Name = "world_cache_compact",
		ComputePass = true,
		LocalSize = {x = 8, y = 8, z = 1},
		StorageBuffers = {{binding_index = BINDING_LIST}},
		UniformBuffers = {pass_block(), scene_hits.GetGIUniformBuffer()},
		OnDraw = function(self, cmd, fb, frame, desc)
			local state = world_cache.GetBuffers()
			cmd:PipelineBarrier{
				srcStage = {"compute", "draw_indirect"},
				dstStage = "transfer",
				memoryBarrier = true,
			}

			if state.clear then
				cmd:FillBuffer(state.cells, 0, state.cells:GetSize(), 0)
				cmd:FillBuffer(state.list, 0, world_cache.LIST_HEADER_WORDS * 4, 0)
				cmd:PipelineBarrier{srcStage = "transfer", dstStage = "transfer", memoryBarrier = true}
				state.clear = false
				state.ready = false
				state.cleared_serial = render.frame_serial
			elseif not state.ready and render.frame_serial > state.cleared_serial then
				state.ready = true
			end

			cmd:FillBuffer(state.list, 0, 12, 0)
			cmd:FillBuffer(state.list, 12, 4, 1)
			-- this frame's count of cells in use, the other parity holds last frame's
			cmd:FillBuffer(state.list, 16 + (world_cache.GetFrame() % 2) * 4, 4, 0)
			cmd:FillBuffer(state.list, 24 + (world_cache.GetFrame() % 2) * 4, 4, 0)
			cmd:FillBuffer(state.list, 32 + (world_cache.GetFrame() % 2) * 4, 4, 0)
			cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
			bind_list(self, desc)
			self:UploadConstants()
			self.pipeline:DispatchForSize(cmd, COMPACT_ROW, state.count / COMPACT_ROW, 1, desc, self.dynamic_offsets)
		end,
		CustomDeclarations = LIST_GLSL,
		Shader = glsl_common.GetHashGLSL() .. world_cache.GetGLSL() .. [[
			void main() {
				if (!world_cache_available()) return;

				uint id = thread_id.y * ]] .. COMPACT_ROW .. [[u + thread_id.x;

				if (id > uint(gi_data.world_cache_mask)) return;

				uint base = id * WORLD_CACHE_ENTRY;

				if (WORLD_CACHE_W(base) == 0u) return;

				uint frame = uint(gi_data.world_cache_frame);
				uint age = frame - WORLD_CACHE_W(base + WORLD_CACHE_REQUEST_FRAME);

				if (age > ]] .. EVICT_FRAMES .. [[u) {
					for (uint k = 1u; k < WORLD_CACHE_ENTRY; k++) {
						WORLD_CACHE_W(base + k) = 0u;
					}

					WORLD_CACHE_W(base) = 0u;
					return;
				}

				if (age > ]] .. ACTIVE_FRAMES .. [[u) {
					// a cell left alone holds light that may be out of date by the time it is read again: it keeps little of it
					if (age == ]] .. (
				ACTIVE_FRAMES + 1
			) .. [[u) {
						WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 3u) = asuint(min(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 3u)), 2.0));
						WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 3u) = asuint(min(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 3u)), 4.0));
						WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 3u) = asuint(min(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 3u)), 4.0));
					}

					return;
				}

				if (WORLD_CACHE_W(base + WORLD_CACHE_CLAIM_FRAME) == 0u) return;

				uint depth = WORLD_CACHE_W(base + WORLD_CACHE_DEPTH);
				atomic_add(world_cache_list.active[frame & 1u], 1u);

				if (depth == 0u) atomic_add(world_cache_list.near[frame & 1u], 1u);

				if (depth == 1u) atomic_add(world_cache_list.mid[frame & 1u], 1u);

				float samples = asfloat(WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 3u));
				float share = samples < 4.0 ? 1.0 : world_cache_share(depth, frame, world_cache_pass_data.budget);

				if (pcg_unorm(pcg3d(uint3(id, frame, 0x9E3779B9u)).x) >= share) return;

				uint slot = atomic_add(world_cache_list.count, 1u);

				if (slot >= uint(world_cache_pass_data.capacity)) return;

				world_cache_list.ids[slot] = id;

				if ((slot % ]] .. UPDATE_LOCAL_SIZE .. [[u) == 0u) {
					uint group = slot / ]] .. UPDATE_LOCAL_SIZE .. [[u;
					atomic_max(world_cache_list.groups_x, min(group + 1u, ]] .. UPDATE_ROW_GROUPS .. [[u));
					atomic_max(world_cache_list.groups_y, group / ]] .. UPDATE_ROW_GROUPS .. [[u + 1u);
				}
			}
		]],
	}
end

local function pass_update()
	return {
		Name = "world_cache_update",
		ComputePass = true,
		LocalSize = {x = UPDATE_LOCAL_SIZE, y = 1, z = 1},
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {{binding_index = BINDING_EMITTERS}, {binding_index = BINDING_LIST}},
		UniformBuffers = {pass_block(), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = function(self, cmd, frame, desc)
			bind_scene(self, cmd, frame, desc)
			bind_list(self, desc)
		end,
		OnDraw = function(self, cmd, fb, frame, desc)
			cmd:PipelineBarrier{
				srcStage = "compute",
				dstStage = {"compute", "draw_indirect"},
				memoryBarrier = true,
			}
			self:UploadConstants()
			self.pipeline:DispatchIndirect(cmd, world_cache.GetBuffers().list, 4, desc, self.dynamic_offsets)
		end,
		CustomDeclarations = LIST_GLSL .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = hit_glsl(
				"static uint world_cache_reader_depth = 0u;\n#define SCENE_HIT_WORLD_CACHE true\n#define SCENE_HIT_WORLD_CACHE_DEPTH world_cache_reader_depth\n#define SCENE_HIT_EMISSION (gi_data.emitter_count == 0)\n#define SCENE_HIT_BOUNCE true\n#define EMITTER_CANDIDATES 4\n"
			) .. [[
			float3 world_cache_cosine_direction(float3 N, float2 xi) {
				float3 T = normalize(cross(abs(N.y) < 0.999 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0), N));
				float phi = 6.28318530718 * xi.x;
				float r = sqrt(xi.y);
				return normalize(T * (r * cos(phi)) + cross(N, T) * (r * sin(phi)) + N * sqrt(max(1.0 - xi.y, 0.0)));
			}

			// the light the sun and the lamps would give the point with nothing in the way: no noise in it, so a step in it between two frames is a light that changed
			float world_cache_signal(float3 P, float3 N) {
				float signal = luminance(gi_data.sun_radiance.rgb) * max(dot(N, normalize(gi_data.sun_direction.xyz)), 0.0);

				#if RT_HIT_LIGHTS
				int light_cell = light_grid_cell(P);
				int light_count = world_cache_pass_data.light_count;

				for (int w = 0; w < light_grid_words(light_count); w++) {
					uint light_bits = light_grid_word(light_cell, w, light_count);

					while (light_bits != 0u) {
						int i = w * 32 + firstbitlow(light_bits);
						light_bits &= light_bits - 1u;
						lights_t light = scene_light(world_cache_pass_data.lights, i);

						if (get_light_type(light) == 0) continue;

						float3 L;
						float attenuation;

						if (!get_light_vector_and_attenuation(light, P, L, attenuation)) continue;

						signal += luminance(light.color.rgb) * light.color.a * attenuation * max(dot(N, L), 0.0);
					}
				}
				#endif

				return signal;
			}

			// one sample of the direct light arriving at the point, as E / pi
			float3 world_cache_direct(float3 P, float3 N, uint id, uint frame, out float emitter_change, out float3 emitted) {
				float3 E = caustic_world_irradiance(P, N);
				emitter_change = 0.0;
				emitted = float3(0.0);
				float3 sun_axis = normalize(gi_data.sun_direction.xyz);
				float3 sun = gi_data.sun_radiance.rgb;

				if (RT_HIT_SUN != 0 && dot(N, sun_axis) > -0.02 && any(sun > float3(0.0))) {
					// a direction over the sun's disc, so the cell's samples average to its soft edged shadow
					float4 u = emitter_random(id, frame, 0x51u);
					float3 T = normalize(cross(abs(sun_axis.y) < 0.999 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0), sun_axis));
					float r = sqrt(u.x) * ]] .. string.format("%.9e", math.tan(atmosphere.SUN_ANGULAR_RADIUS)) .. [[;
					float3 sun_L = normalize(sun_axis + (T * cos(6.28318530718 * u.y) + cross(sun_axis, T) * sin(6.28318530718 * u.y)) * r);
					float sun_NoL = dot(N, sun_L);

					if (sun_NoL > 0.0 && !air_grid_ray_crosses_wall(P, N, N, 0.5 * world_cache_pass_data.view_scale, sun_L, SCENE_HIT_MAX_DISTANCE) && (RT_HIT_SHADOWS == 0 || scene_hit_visible(P, sun_L, SCENE_HIT_MAX_DISTANCE))) {
						float3 light = sun * (sun_NoL * get_cloud_shadow(P)) * gi_ground_fog_sun_transmittance(P, sun_L);

						if (world_cache_pass_data.light_transmittance != 0) light *= get_light_transmittance(P, sun_L, OPTICAL_SUN_DISTANCE, 0.0, false, caustic_hit_covered(int(gi_data.caustic_sun.w), float3(0.0), P));

						E += light;
					}
				}

				#if RT_HIT_LIGHTS
				{
					int light_cell = light_grid_cell(P);
					int light_count = world_cache_pass_data.light_count;
					float total = 0.0;
					float3 picked_light = float3(0.0);
					float3 picked_ray = float3(0.0);
					float picked_weight = 0.0;
					int picked_index = 0;
					float u = emitter_random(id, frame, 0x52u).x;

					for (int w = 0; w < light_grid_words(light_count); w++) {
						uint light_bits = light_grid_word(light_cell, w, light_count);

						while (light_bits != 0u) {
							int i = w * 32 + firstbitlow(light_bits);
							light_bits &= light_bits - 1u;
							lights_t light = scene_light(world_cache_pass_data.lights, i);

							if (get_light_type(light) == 0) continue;

							float3 L;
							float attenuation;

							if (!get_light_vector_and_attenuation(light, P, L, attenuation)) continue;

							float NoL = dot(N, L);

							if (NoL <= 0.0) continue;

							float3 contribution = light.color.rgb * (light.color.a * attenuation * NoL);
							float weight = max(max(contribution.r, contribution.g), contribution.b);

							if (weight <= 0.0) continue;

							total += weight;
							float p = weight / total;

							if (u < p) {
								picked_light = contribution;
								picked_ray = L;
								picked_weight = weight;
								picked_index = i;
								u /= p;
							} else {
								u = (u - p) / (1.0 - p);
							}
						}
					}

					if (picked_weight > 0.0) {
						float dist = dot(scene_light(world_cache_pass_data.lights, picked_index).position.xyz - P, picked_ray);
						float reach = max(dist - 0.05 * world_cache_pass_data.view_scale, 0.0);

						if (RT_HIT_SHADOWS == 0 || reach <= 0.0 || scene_hit_visible(P, picked_ray, reach)) {
							if (world_cache_pass_data.light_transmittance != 0) picked_light *= get_light_transmittance(P, picked_ray, reach, 0.0, true, caustic_hit_covered(picked_index, scene_light(world_cache_pass_data.lights, picked_index).position.xyz, P));

							E += picked_light * (total / picked_weight);
						}
					}
				}
				#endif

				if (gi_data.emitter_count > 0) {
					float3 dir;
					float dist;
					int emitter;
					float3 point;
					float weight = emitter_pick_sample(id, frame, P, N, 0.05 * world_cache_pass_data.view_scale, emitter, point);
					float3 light = emitter_light(emitter, point, P, N, weight, dir, dist);

					// the pick carries its candidate's number above the emitter's
					if (weight > 0.0) emitter_change = emitter_power_change(int(uint(emitter) & 0x03FFFFFFu), P);

					float NoL = dot(N, dir);

					if (NoL > 0.0 && any(light > float3(0.0)) && scene_hit_visible(P, dir, max(dist - 0.02 * world_cache_pass_data.view_scale, 0.0))) {
						light *= NoL;

						if (world_cache_pass_data.light_transmittance != 0) light *= get_light_transmittance(P, dir, dist, 0.0, true, false);

						E += light;
						emitted = light / 3.14159265359;
					}
				}

				return E / 3.14159265359;
			}

			// one sample of the light the surroundings reflect to the point, a cosine weighted ray whose hit reads its own cell
			float3 world_cache_bounce(float3 P, float3 N, uint id, uint frame) {
				float4 u = emitter_random(id, frame, 0x53u);
				float3 dir = world_cache_cosine_direction(N, u.xy);
				float t;
				uint instance;
				uint primitive;
				float2 barycentrics;
				scene_hit_coarse_alpha = true;
				bool hit = trace_scene_hit(P, dir, 0.0, SCENE_HIT_MAX_DISTANCE, t, instance, primitive, barycentrics);

				if (air_grid_ray_crosses_wall(P, N, N, 0.5 * world_cache_pass_data.view_scale, dir, hit ? t : SCENE_HIT_MAX_DISTANCE)) return float3(0.0);

				float3 L = hit ? shade_scene_hit(P, dir, 1.0, t, instance, primitive, barycentrics) : gi_sky(dir);

				if (world_cache_pass_data.optical_tint != 0) {
					L *= get_optical_tint(P, dir, hit ? t : SCENE_HIT_MAX_DISTANCE, hit);

					if (hit) L += optical_inscatter_lit(P, dir, t, gi_fog_ambient(), gi_data.sun_radiance.rgb, normalize(gi_data.sun_direction.xyz), true, u.z);

					L += gi_fog_local_inscatter(P, dir, hit, t, u.z);
				}

				return L;
			}

			void main() {
				if (!world_cache_available() || !scene_hits_ready()) return;

				uint index = (workgroup_id.y * workgroup_count.x + workgroup_id.x) * ]] .. UPDATE_LOCAL_SIZE .. [[u + workgroup_thread_id.x;

				if (index >= min(world_cache_list.count, uint(world_cache_pass_data.capacity))) return;

				uint id = world_cache_list.ids[index];
				uint base = id * WORLD_CACHE_ENTRY;
				uint frame = uint(gi_data.world_cache_frame);
				float3 P = float3(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_POINT)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_POINT + 1u)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_POINT + 2u)));
				float3 N = world_cache_unpack_normal(WORLD_CACHE_W(base + WORLD_CACHE_NORMAL));

				// the surface the point was lifted off is gone (it moved, or was unloaded): the next reader gives the cell a new point
				if (scene_hit_visible(P, -N, 0.05 * world_cache_pass_data.view_scale)) {
					WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 3u) = asuint(0.0);
					WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 3u) = asuint(0.0);
					WORLD_CACHE_W(base + WORLD_CACHE_CLAIM_FRAME) = 0u;
					return;
				}

				float signal = world_cache_signal(P, N);

				// the cell is shaded at another point of its surface each time, so it holds the light over its area and not at one point: its share of a patch of sun, the edge of a shadow. the point is reached through the air above the surface and then dropped onto it, and stays the cell's own where a wall is in the way or the surface ends
				{
					float size = world_cache_cell_size(world_cache_level(P, 0.0));
					float4 u = emitter_random(id, frame, 0x54u);
					float3 T = normalize(cross(N, abs(N.y) < 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
					float3 above = P + N * (0.25 * size);
					float3 moved = above + (T * (u.x - 0.5) + cross(N, T) * (u.y - 0.5)) * size;

					if (world_cache_visible(above, moved)) {
						float t;
						uint instance;
						uint primitive;
						float2 barycentrics;
						scene_hit_coarse_alpha = true;

						if (trace_scene_hit(moved, -N, 0.0, 0.5 * size + 0.05 * world_cache_pass_data.view_scale, t, instance, primitive, barycentrics)) {
							float3 n = -scene_hit_tri(instance, primitive).normal;

							if (dot(n, N) > 0.7) {
								P = moved - N * t + n * (0.02 * world_cache_pass_data.view_scale);
								N = n;
							}
						}
					}
				}

				world_cache_reader_depth = min(WORLD_CACHE_W(base + WORLD_CACHE_DEPTH), WORLD_CACHE_MAX_DEPTH) + 1u;
				float emitter_change;
				float3 emitted;
				float3 direct = world_cache_direct(P, N, id, frame, emitter_change, emitted);
				world_cache_seen_change = 0u;
				float3 indirect = world_cache_bounce(P, N, id, frame);

				if (any(isnan(direct)) || any(isinf(direct))) direct = float3(0.0);

				if (any(isnan(emitted)) || any(isinf(emitted))) emitted = float3(0.0);

				if (any(isnan(indirect)) || any(isinf(indirect))) indirect = float3(0.0);

				float3 old_direct;
				float3 old_indirect;
				world_cache_read(id, old_direct, old_indirect);
				float3 old_emitted = world_cache_emitted;
				float direct_kept = asfloat(WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 3u));
				float indirect_kept = asfloat(WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 3u));
				float indirect_held = indirect_kept;
				float old_signal = asfloat(WORLD_CACHE_W(base + WORLD_CACHE_SIGNAL));
				uint change_frame = WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_FRAME);
				uint change_reach = WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_REACH);
				float step = abs(signal - old_signal) / max(max(signal, old_signal), 1e-12);

				if (gi_data.world_cache_light_change == 0) {
					step = 0.0;
					emitter_change = 0.0;
					world_cache_seen_change = 0u;
				}

				bool forget = false;
				float forget_samples = 4.0;

				// the sun changed: what the cell holds from before it is of another lighting, and what it reads until the cells around it have settled is in part
				if (change_frame < uint(max(gi_data.light_jump_frame, 0))) {
					// a cut: even a third of the day's light kept is a thousand times the night's, and the fog hands it round for minutes
					direct_kept = 0.0;
					indirect_kept = 0.0;
					change_frame = frame;
					change_reach = 0u;
				} else if (change_frame < uint(max(gi_data.light_change_frame + GI_LIGHT_CHANGE_SETTLE, 0))) {
					direct_kept = min(direct_kept, 1.0);
					indirect_kept = min(indirect_kept, 1.0);
					change_frame = frame;
					change_reach = 0u;
				}

				// a lamp or the sun changed what it gives this point: the light kept is of the old lighting. a small step keeps a part of it
				if (direct_kept > 0.0 && step > 0.02) {
					float keep = saturate(1.0 - step * 4.0);
					direct_kept *= keep;
					indirect_kept = min(indirect_kept, lerp(4.0, indirect_kept, keep));
					change_frame = frame;
					change_reach = WORLD_CACHE_CHANGE_REACH_MAX;
				} else if (world_cache_seen_change > change_frame && world_cache_seen_change <= frame && frame - world_cache_seen_change < WORLD_CACHE_CHANGE_SETTLE && (frame - change_frame >= WORLD_CACHE_CHANGE_SETTLE || world_cache_seen_reach > change_reach)) {
					// a cell this one's ray landed on changed and this one has not answered that yet: its bounced light is of the old lighting too. the change's own frame is passed on, so a change is answered once by each cell it reaches. one that reaches it from further away than the change it is still settling from asks for less than it already does
					forget = true;
					change_frame = world_cache_seen_change;
					change_reach = world_cache_seen_reach - 1u;
					forget_samples = 4.0 * exp2(float(WORLD_CACHE_CHANGE_REACH_MAX - world_cache_seen_reach));
				}

				// the emitter this sample took its light from changed (it flickers, moves or was switched): known only through the sample, so it is answered after it as well
				bool forget_direct = emitter_change > 0.1;

				if (forget_direct) {
					forget = true;
					change_frame = frame;
					change_reach = WORLD_CACHE_CHANGE_REACH_MAX;
				}

				// what the cell reads keeps changing while the cells around it take the change in, and a sample taken meanwhile is of a lighting in between: until they have, it keeps as few as when it answered
				if (gi_data.world_cache_light_change != 0 && frame - change_frame < WORLD_CACHE_CHANGE_SETTLE) {
					indirect_kept = min(indirect_kept, 4.0 * exp2(float(WORLD_CACHE_CHANGE_REACH_MAX - min(change_reach + 1u, WORLD_CACHE_CHANGE_REACH_MAX))));
				}

				WORLD_CACHE_W(base + WORLD_CACHE_SIGNAL) = asuint(signal);
				WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_FRAME) = change_frame;
				WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_REACH) = change_reach;
				// a cell sampled once in several frames keeps fewer samples, so its light is never older than the history in frames
				float share = world_cache_share(WORLD_CACHE_W(base + WORLD_CACHE_DEPTH), frame, world_cache_pass_data.budget);
				float direct_samples = min(direct_kept + 1.0, max(gi_data.world_cache_direct_history * share, 6.0));
				float indirect_history = max(gi_data.world_cache_history * share, 12.0);
				float indirect_samples = min(indirect_kept + 1.0, 2.0 * indirect_history - 1.0);
				direct = lerp(old_direct, direct, 1.0 / direct_samples);
				// a young cell weighs its samples by their order: the first ones were taken while the cells they read had no bounced light of their own yet, and a plain mean keeps that darkness for as long as it averages
				float steady_history = WORLD_CACHE_STEADY_HISTORY * indirect_history;
				float steady_samples = min(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 3u)) + 1.0, 2.0 * steady_history - 1.0);
				float3 steady = float3(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_STEADY)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 1u)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 2u)));
				float steady_weight = max(2.0 / (steady_samples + 1.0), 1.0 / steady_history);
				steady = lerp(steady, indirect, steady_weight);
				emitted = lerp(old_emitted, emitted, steady_weight);
				indirect = lerp(old_indirect, indirect, max(2.0 / (indirect_samples + 1.0), 1.0 / indirect_history));

				// where the cell forgot, the long average holds the old lighting for as long: it starts over with the cell
				if (forget || indirect_kept < indirect_held) {
					steady = indirect;
					steady_samples = min(steady_samples, forget ? min(indirect_samples, forget_samples) : indirect_samples);
				}

				WORLD_CACHE_W(base + WORLD_CACHE_STEADY) = asuint(steady.x);
				WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 1u) = asuint(steady.y);
				WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 2u) = asuint(steady.z);
				WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 3u) = asuint(steady_samples);
				WORLD_CACHE_W(base + WORLD_CACHE_EMITTED) = asuint(emitted.x);
				WORLD_CACHE_W(base + WORLD_CACHE_EMITTED + 1u) = asuint(emitted.y);
				WORLD_CACHE_W(base + WORLD_CACHE_EMITTED + 2u) = asuint(emitted.z);
				WORLD_CACHE_W(base + WORLD_CACHE_DIRECT) = asuint(direct.x);
				WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 1u) = asuint(direct.y);
				WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 2u) = asuint(direct.z);
				WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 3u) = asuint(forget_direct ? min(direct_samples, 2.0) : direct_samples);
				WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT) = asuint(indirect.x);
				WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 1u) = asuint(indirect.y);
				WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 2u) = asuint(indirect.z);
				// the sample that found the change counts as any other, the ones after it count for more: weighing it up would favour the rays that land on what changes, which is where the light is
				WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 3u) = asuint(forget ? min(indirect_samples, forget_samples) : indirect_samples);
			}
		]],
	}
end

-- every cell of the air cache: the ones the camera's move brought in start over, the ones whose turn it is trace rays from their centre and take the light where they land from the world cache
local function pass_air()
	return {
		Name = "air_cache_update",
		ComputePass = true,
		LocalSize = {x = 64, y = 1, z = 1},
		IsEnabled = air_cache.IsActive,
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {{binding_index = BINDING_EMITTERS}},
		UniformBuffers = {pass_block(), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = bind_scene,
		OnDraw = function(self, cmd, fb, frame, desc)
			local state = air_cache.GetState()

			if state.clear then
				cmd:PipelineBarrier{
					srcStage = "compute",
					dstStage = "transfer",
					memoryBarrier = true,
				}
				cmd:FillBuffer(state.cells, 0, state.cells:GetSize(), 0)
				cmd:PipelineBarrier{
					srcStage = "transfer",
					dstStage = "compute",
					memoryBarrier = true,
				}
				state.clear = false
				state.ready = false
				state.cleared_serial = render.frame_serial
			elseif not state.ready and render.frame_serial > state.cleared_serial then
				state.ready = true
			end

			self:UploadConstants()
			self.pipeline:Dispatch(cmd, air_cache.CELLS / 64, 1, 1, desc, self.dynamic_offsets)
		end,
		CustomDeclarations = scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = hit_glsl(
				"#define SCENE_HIT_WORLD_CACHE true\n#define SCENE_HIT_WORLD_CACHE_DEPTH 2u\n#define SCENE_HIT_EMISSION (gi_data.emitter_count == 0)\n#define SCENE_HIT_BOUNCE true\n"
			) .. [[
			// the cells by the pass's own address: the shared one is 0 until they hold a frame of samples
			#define AIR_CACHE_OWN(i) AirCacheWords(world_cache_pass_data.air_address).w[i]
			static const int AIR_CACHE_PER_LEVEL = AIR_CACHE_SIZE * AIR_CACHE_SIZE * AIR_CACHE_SIZE;

			void main() {
				uint id = thread_id.x;
				int level = int(id) / AIR_CACHE_PER_LEVEL;

				if (level >= AIR_CACHE_LEVELS) return;

				int index = int(id) % AIR_CACHE_PER_LEVEL;
				int3 slot = int3(index % AIR_CACHE_SIZE, (index / AIR_CACHE_SIZE) % AIR_CACHE_SIZE, index / (AIR_CACHE_SIZE * AIR_CACHE_SIZE));
				int3 base = int3(gi_data.air_cache_base[level].xyz);
				int3 cell = base + ((slot - base) & (AIR_CACHE_SIZE - 1));
				uint word = id * AIR_CACHE_CELL;
				int4 prev = int4(gi_data.air_cache_prev_base[level]);
				bool fresh = prev.w == 0 || any((cell < prev.xyz)) || any((cell >= prev.xyz + AIR_CACHE_SIZE));

				if (fresh) {
					AIR_CACHE_OWN(word + AIR_CACHE_SAMPLES) = 0.0;
					AIR_CACHE_OWN(word + AIR_CACHE_REQUEST) = -1.0;
				}

				uint frame = uint(gi_data.frame);
				float kept = fresh ? 0.0 : AIR_CACHE_OWN(word + AIR_CACHE_SAMPLES);
				bool read = !fresh && ((frame - uint(AIR_CACHE_OWN(word + AIR_CACHE_REQUEST))) & 0xFFFFu) < 4u;

				// a cell with no light yet takes its first sample at once, the fog would show the hole
				if (kept > 0.0 && !read && (pcg3d(uint3(id, 0u, 0u)).x + frame) % (level < AIR_CACHE_LEVELS - 2 ? 8u : 16u) != 0u) return;

				float size = gi_data.air_cache_cell * float(1 << level);
				float3 P = (float3(cell) + 0.5) * size;

				if (air_grid_available()) {
					bool solid = false;

					for (int grid_level = 0; grid_level < AIR_GRID_LEVELS; grid_level++) {
						int d = air_grid_sky_distance(grid_level, P);

						if (d < 0) continue;

						solid = d == AIR_GRID_SOLID;
						break;
					}

					if (solid) {
						AIR_CACHE_OWN(word + AIR_CACHE_SAMPLES) = 0.0;
						return;
					}
				}

				float3 surfaces = float3(0.0);
				float3 sky = float3(0.0);
				float sky_visibility = 0.0;
				float counted = 0.0;
				float3 toward = float3(0.0);
				float3 unseen = float3(0.0);
				int rays = gi_data.air_cache_rays;
				world_cache_seen_change = 0u;

				for (int ray = 0; ray < rays; ray++) {
					float4 u = emitter_random(id, frame, 0x71u + uint(ray));
					float z = 1.0 - 2.0 * u.x;
					float phi = 6.28318530718 * u.y;
					float3 dir = float3(sqrt(max(1.0 - z * z, 0.0)) * float2(cos(phi), sin(phi)), z);
					float t;
					uint instance;
					uint primitive;
					float2 barycentrics;
					scene_hit_coarse_alpha = true;
					bool hit = trace_scene_hit(P, dir, 0.0, SCENE_HIT_MAX_DISTANCE, t, instance, primitive, barycentrics);
					counted += 1.0;

					// a ray that got through a crack the air grid has sealed brings nothing
					if (air_grid_ray_crosses_wall(P, float3(0.0), float3(0.0), 0.0, dir, hit ? t : SCENE_HIT_MAX_DISTANCE)) continue;

					float3 L = hit ? shade_scene_hit(P, dir, 1.0, t, instance, primitive, barycentrics) : gi_sky(dir);

					if (world_cache_pass_data.optical_tint != 0) {
						float3 tint = get_optical_tint(P, dir, hit ? t : SCENE_HIT_MAX_DISTANCE, hit);
						L *= tint;

						if (!hit) sky_visibility += (luminance(tint) - 1.0) * 4.0 * max(dir.y, 0.0);
					}

					if (any(isnan(L)) || any(isinf(L))) continue;

					// the fog's own light on its way here: each update hands it on one scattering further
					if (world_cache_pass_data.optical_tint != 0) {
						float3 scattered = gi_fog_local_inscatter(P, dir, hit, t, u.z);

						if (!any(isnan(scattered)) && !any(isinf(scattered))) unseen += scattered;
					}

					toward += dir * luminance(L);

					if (hit) {
						surfaces += L;
					} else {
						sky += L;
						// how open the sky is to a face that looks up, as the fog's sky ambient takes it: 4 cos over the sphere averages to 1
						sky_visibility += 4.0 * max(dir.y, 0.0);
					}
				}

				float n = 1.0 / counted;

				// one emitter sample, its light spread over the sphere of directions. where the fog samples the emitters itself it is kept apart from what the media read
				if (gi_data.emitter_count > 0) {
					float3 dir;
					float dist;
					int emitter;
					float3 point;
					float weight = emitter_pick_sample(id, frame, P, float3(0.0), 0.05 * world_cache_pass_data.view_scale, emitter, point);
					float3 light = emitter_light(emitter, point, P, float3(0.0), weight, dir, dist);

					if (any(light > float3(0.0)) && !any(isnan(light)) && !any(isinf(light)) && scene_hit_visible(P, dir, max(dist - 0.02 * world_cache_pass_data.view_scale, 0.0))) {
						if (world_cache_pass_data.light_transmittance != 0) light *= get_light_transmittance(P, dir, dist, 0.0, true, false);

						light /= 4.0 * 3.14159265359 * n;

						if (world_cache_pass_data.air_emitters != 0) {
							surfaces += light;
							toward += dir * luminance(light);
						} else {
							unseen += light;
						}
					}
				}

				float seen_change = AIR_CACHE_OWN(word + AIR_CACHE_SEEN_CHANGE);
				float change_frame = AIR_CACHE_OWN(word + AIR_CACHE_CHANGE_FRAME);

				if (!(kept > 0.0)) {
					seen_change = float(world_cache_seen_change);
					change_frame = float(frame);
				}

				// a surface its rays landed on changed its light (a lamp switched, a door opened)
				if (float(world_cache_seen_change) > seen_change) {
					kept = min(kept, 4.0);
					seen_change = float(world_cache_seen_change);
				}

				// the sun changed: the cell keeps nothing from before it, light a thousand times brighter than the night's stays visible through any average. the surfaces take a while to settle, so it follows them until they have
				if (change_frame < float(gi_data.light_jump_frame)) {
					kept = 0.0;
					change_frame = float(frame);
				} else if (change_frame < float(gi_data.light_change_frame + GI_LIGHT_CHANGE_SETTLE)) {
					kept = min(kept, 1.0);
					change_frame = float(frame);
				}

				AIR_CACHE_OWN(word + AIR_CACHE_SEEN_CHANGE) = seen_change;
				AIR_CACHE_OWN(word + AIR_CACHE_CHANGE_FRAME) = change_frame;
				float samples = min(kept + 1.0, 2.0 * gi_data.air_cache_history - 1.0);
				// a young cell weighs its samples by their order, so what it took first, of light since changed, fades faster than a plain mean lets it
				float blend = max(2.0 / (samples + 1.0), 1.0 / gi_data.air_cache_history);
				float3 old_surfaces = float3(AIR_CACHE_OWN(word), AIR_CACHE_OWN(word + 1u), AIR_CACHE_OWN(word + 2u));
				float3 old_sky = float3(AIR_CACHE_OWN(word + AIR_CACHE_SKY), AIR_CACHE_OWN(word + AIR_CACHE_SKY + 1u), AIR_CACHE_OWN(word + AIR_CACHE_SKY + 2u));
				float old_visibility = AIR_CACHE_OWN(word + AIR_CACHE_SKY_VISIBILITY);
				float3 old_toward = float3(AIR_CACHE_OWN(word + AIR_CACHE_TOWARD), AIR_CACHE_OWN(word + AIR_CACHE_TOWARD + 1u), AIR_CACHE_OWN(word + AIR_CACHE_TOWARD + 2u));

				float3 old_unseen = float3(AIR_CACHE_OWN(word + AIR_CACHE_UNSEEN), AIR_CACHE_OWN(word + AIR_CACHE_UNSEEN + 1u), AIR_CACHE_OWN(word + AIR_CACHE_UNSEEN + 2u));

				if (!(kept > 0.0)) {
					old_unseen = float3(0.0);
					old_surfaces = float3(0.0);
					old_sky = float3(0.0);
					old_visibility = 0.0;
					old_toward = float3(0.0);
				}

				surfaces = lerp(old_surfaces, surfaces * n, blend);
				sky = lerp(old_sky, sky * n, blend);
				AIR_CACHE_OWN(word) = surfaces.x;
				AIR_CACHE_OWN(word + 1u) = surfaces.y;
				AIR_CACHE_OWN(word + 2u) = surfaces.z;
				AIR_CACHE_OWN(word + AIR_CACHE_SKY_VISIBILITY) = lerp(old_visibility, sky_visibility * n, blend);
				AIR_CACHE_OWN(word + AIR_CACHE_SKY) = sky.x;
				AIR_CACHE_OWN(word + AIR_CACHE_SKY + 1u) = sky.y;
				AIR_CACHE_OWN(word + AIR_CACHE_SKY + 2u) = sky.z;
				toward = lerp(old_toward, toward * n, blend);
				AIR_CACHE_OWN(word + AIR_CACHE_TOWARD) = toward.x;
				AIR_CACHE_OWN(word + AIR_CACHE_TOWARD + 1u) = toward.y;
				AIR_CACHE_OWN(word + AIR_CACHE_TOWARD + 2u) = toward.z;
				unseen = lerp(old_unseen, unseen * n, blend);
				AIR_CACHE_OWN(word + AIR_CACHE_UNSEEN) = unseen.x;
				AIR_CACHE_OWN(word + AIR_CACHE_UNSEEN + 1u) = unseen.y;
				AIR_CACHE_OWN(word + AIR_CACHE_UNSEEN + 2u) = unseen.z;
				AIR_CACHE_OWN(word + AIR_CACHE_SAMPLES) = samples;
			}
		]],
	}
end

if not world_cache.IsSupported() then
	return RenderPass.RegisterPass{
		Name = "world_cache",
		Group = "global illumination",
		Pipelines = {},
	}
end

return RenderPass.RegisterPass{
	Name = "world_cache",
	Group = "global illumination",
	Pipelines = {pass_compact(), pass_update(), pass_air()},
}
