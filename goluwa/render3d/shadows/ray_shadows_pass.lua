local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local surface_lighting = import("goluwa/render3d/lighting/surface_lighting.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local light_occlusion = import("goluwa/render3d/lighting/light_occlusion.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local BINDING_LIGHT_GRID = 5
local SCENE_BINDINGS = {scene = 6, hit = 30, materials = 8}
local FILTER_ITERATIONS = 3
pvars.StartGroup("Lighting", "Ray traced shadows", {store = false, prefix = "r_ray_shadow_"})
local denoise = pvars.Setup2{
	key = "r_ray_shadow_denoise",
	default = true,
	help = "trace the ray shadows in a pass of their own, one ray per light and pixel, and average them over frames and neighbouring pixels of the same surface before the lighting reads them. off, the lighting traces its own rays and the noise is left to the anti-aliasing",
	callback = function(value, initial)
		if initial then return end

		render3d.ReloadPasses(surface_lighting.PASS_PATHS)
	end,
}
local max_history = pvars.Setup2{
	key = "r_ray_shadow_history",
	default = 12,
	integer = true,
	help = "most frames the ray traced shadows average. more is smoother penumbrae and longer trails behind moving shadows",
}
local filter_deviations = pvars.Setup2{
	key = "r_ray_shadow_filter_deviations",
	default = 3,
	help = "how many standard deviations of a pixel's accumulated visibility a neighbour may differ by and still be averaged in. small keeps more of the noise, large blurs sharp shadow edges",
}
pvars.EndGroup()

if
	not (
		optical_rays.RAY_QUERY and
		surface_lighting.UsesRayShadows() and
		denoise:Get()
	)
then
	return RenderPass.RegisterPass{Name = "ray_shadows", Pipelines = {}}
end

local function filter_name(i)
	return i == FILTER_ITERATIONS - 1 and "ray_shadow_filter" or "ray_shadow_filter_" .. i
end

local function attachment(name, framebuffer, attachment_name)
	return render3d.pipelines[name]:GetFramebuffer(framebuffer):GetAttachment(attachment_name)
end

local function filter_uniform(iteration)
	return {
		Name = "shadow_data",
		Block = {
			gbuffer_layout.block,
			render3d.camera_block,
			{"source_tex", "int"},
			{"moments_tex", "int"},
			{"step", "int"},
			{"deviations", "float"},
		},
		Write = function(self, block)
			local current = system.GetFrameNumber() % 2 + 1
			block.source_tex = self:GetTextureIndex(
				iteration == 0 and
					attachment("ray_shadow_accumulate", current, "ray_shadow_accumulated") or
					attachment(filter_name(iteration - 1), 1, 1)
			)
			block.moments_tex = self:GetTextureIndex(attachment("ray_shadow_accumulate", current, "ray_shadow_moments"))
			block.step = 2 ^ iteration
			block.deviations = filter_deviations:Get()
			return block
		end,
	}
end

local function pass_filter(iteration)
	return {
		Name = filter_name(iteration),
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {filter_name(iteration), "rgba"}}},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "out_visibility",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = filter_name(iteration),
				DstStage = "compute",
			},
		},
		UniformBuffers = {filter_uniform(iteration)},
		Shader = compute_helpers.GetScreenHelpersGLSL() .. glsl_common.GetEdgeWeightsGLSL() .. gbuffer_layout.GetDecodeGLSL("shadow_data") .. screen_reconstruct.GetWorldPosFromUVGLSL("shadow_data") .. [[

			void main() {
				int2 pos = get_screen_pos();
				int2 size = imageSize(out_visibility);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float4 center = texelFetch(TEXTURE(shadow_data.source_tex), pos, 0);
				float depth = gbuffer_depth(pos);

				if (depth <= 0.0) {
					imageStore(out_visibility, pos, center);
					return;
				}

				float4 moments = texelFetch(TEXTURE(shadow_data.moments_tex), pos, 0);
				float2 deviation = sqrt(max(moments.zw - center.rg * center.rg, float2(0.0)) / max(moments.x, 1.0));
				// a few frames of history give no deviation to trust yet
				float2 tolerance = moments.x < 4.0 ? float2(1e3) : shadow_data.deviations * deviation + 0.02;
				float3 P = get_world_pos((float2(pos) + 0.5) / float2(size), depth);
				float3 N = gbuffer_normal(pos);
				float view_depth = distance(P, shadow_data.camera_position.xyz);
				float plane_tolerance = edge_plane_tolerance(view_depth);
				float4 sum = float4(0.0);
				float2 total = float2(0.0);

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						int2 q = pos + int2(x, y) * shadow_data.step;

						if (any((q < int2(0))) || any((q >= size))) continue;

						float4 value = texelFetch(TEXTURE(shadow_data.source_tex), q, 0);
						float w = (x == 0 ? 0.5 : 0.25) * (y == 0 ? 0.5 : 0.25);

						if (q != pos) {
							float q_depth = gbuffer_depth(q);

							if (q_depth <= 0.0) continue;

							float3 q_P = get_world_pos((float2(q) + 0.5) / float2(size), q_depth);
							w *= edge_plane_weight(N, P, q_P, plane_tolerance) * edge_normal_weight(N, gbuffer_normal(q), 16.0);
						}

						float2 wv = w * value.ba * exp(-abs(value.rg - center.rg) / tolerance);
						sum.rg += value.rg * wv;
						sum.ba += value.ba * w;
						total += wv;
					}
				}

				float2 visibility = float2(total.x > 0.0 ? sum.r / total.x : center.r, total.y > 0.0 ? sum.g / total.y : center.g);
				imageStore(out_visibility, pos, float4(visibility, center.ba));
			}
		]],
	}
end

local passes = {
	{
		Name = "ray_shadow_trace",
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {"ray_shadow_raw", "rgba"}}},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "out_raw",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "ray_shadow_raw",
				DstStage = "compute",
			},
		},
		StorageBuffers = {{binding_index = BINDING_LIGHT_GRID}},
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		OnPreDraw = function(self, cmd, frame, desc)
			light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
			scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
		end,
		SampledImages = {
			{
				Name = "light_oct_map",
				Type = "sampler2DArray",
				GetTexture = function()
					return light_occlusion.GetOcclusionTexture()
				end,
			},
		},
		UniformBuffers = {
			{
				Name = "lighting_data",
				Block = {surface_lighting.block, gbuffer_layout.block},
			},
			scene_hits.GetRadianceCacheUniformBuffer(),
		},
		CustomDeclarations = [[
		]] .. light_grid.GetGLSL(BINDING_LIGHT_GRID) .. optical_rays.GetDeclarationGLSL(SCENE_BINDINGS),
		Shader = compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("lighting_data") .. "\n" .. optical_rays.GetGLSL() .. ray_materials.GetAlphaTestGLSL() .. surface_lighting.GetGLSL("lighting_data", true) .. screen_reconstruct.GetWorldPosFromUVGLSL("lighting_data") .. screen_reconstruct.GetGeometricNormalGLSL("lighting_data", {world_pos_function = "get_world_pos"}) .. [[

			void main() {
				int2 pos = get_screen_pos();
				int2 size = imageSize(out_raw);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float depth = gbuffer_depth(pos);

				if (depth <= 0.0) {
					imageStore(out_raw, pos, float4(1.0, 1.0, 0.0, 0.0));
					return;
				}

				float3 P = get_world_pos((float2(pos) + 0.5) / float2(size), depth);
				float3 V = normalize(lighting_data.camera_position.xyz - P);
				float3 N = bend_normal_to_view(gbuffer_normal(pos), V);
				imageStore(out_raw, pos, trace_ray_shadows(P, N, get_geometric_normal(pos, P, depth, V), normalize(gbuffer_geometric_normal(pos)), gbuffer_is_lit_from_behind(pos)));
			}
		]],
	},
	{
		Name = "ray_shadow_accumulate",
		ComputePass = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"ray_shadow_accumulated", "rgba"}},
			{"r16g16b16a16_sfloat", {"ray_shadow_moments", "rgba"}},
			{"r16g16_sfloat", {"ray_shadow_normal", "rg"}},
		},
		FramebufferCount = 2,
		StorageImages = {
			{
				Name = "out_visibility",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "ray_shadow_accumulated",
				DstStage = "compute",
			},
			{
				Name = "out_moments",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "ray_shadow_moments",
				DstStage = "compute",
			},
			{
				Name = "out_normal",
				Format = "rg16f",
				Access = "writeonly",
				Attachment = "ray_shadow_normal",
				DstStage = "compute",
			},
		},
		UniformBuffers = {
			{
				Name = "shadow_data",
				Block = {
					gbuffer_layout.block,
					render3d.camera_block,
					{"raw_tex", "int"},
					{"history_tex", "int"},
					{"history_moments_tex", "int"},
					{"history_normal_tex", "int"},
					{"max_history", "float"},
				},
				Write = function(self, block)
					block.raw_tex = self:GetTextureIndex(attachment("ray_shadow_trace", 1, "ray_shadow_raw"))
					block.max_history = max_history:Get()
					local frame = system.GetFrameNumber()

					if self.history_framebuffers ~= self.framebuffers then
						self.history_framebuffers = self.framebuffers
						self.history_reset_frame = frame
					end

					if frame > self.history_reset_frame and render3d.ShouldUseLastFrameHistory() then
						local history = self:GetFramebuffer((frame + 1) % 2 + 1)
						block.history_tex = self:GetTextureIndex(history:GetAttachment("ray_shadow_accumulated"))
						block.history_moments_tex = self:GetTextureIndex(history:GetAttachment("ray_shadow_moments"))
						block.history_normal_tex = self:GetTextureIndex(history:GetAttachment("ray_shadow_normal"))
					else
						block.history_tex = -1
						block.history_moments_tex = -1
						block.history_normal_tex = -1
					end

					return block
				end,
			},
		},
		Shader = compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("shadow_data") .. [[

			void main() {
				int2 pos = get_screen_pos();
				int2 size = imageSize(out_visibility);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float4 current = texelFetch(TEXTURE(shadow_data.raw_tex), pos, 0);
				float2 uv = get_screen_uv(pos, size);
				float history_length = 0.0;
				float4 history = current;
				float2 history_squared = current.rg * current.rg;
				float3 N = gbuffer_normal(pos);

				if (shadow_data.history_tex != -1 && shadow_data.velocity_tex != -1 && gbuffer_depth(pos) > 0.0) {
					float4 motion = texture(TEXTURE(shadow_data.velocity_tex), uv);
					float2 history_pixel = (uv - motion.xy) * float2(size) - 0.5;
					int2 base = int2(floor(history_pixel));
					float2 f = history_pixel - float2(base);
					float depth_tolerance = 0.05 * motion.z + 0.02 * shadow_data.view_scale;
					float total = 0.0;
					float length_sum = 0.0;
					float2 has_sum = float2(0.0);
					float2 visibility_sum = float2(0.0);
					float2 squared_sum = float2(0.0);
					float2 visibility_total = float2(0.0);

					for (int tap = 0; tap < 4; tap++) {
						int2 offset = int2(tap & 1, tap >> 1);
						int2 texel = base + offset;

						if (any((texel < int2(0))) || any((texel >= size))) continue;

						float4 moments = texelFetch(TEXTURE(shadow_data.history_moments_tex), texel, 0);

						if (moments.y <= 0.0 || abs(moments.y - motion.z) > depth_tolerance) continue;

						float4 value = texelFetch(TEXTURE(shadow_data.history_tex), texel, 0);
						// a pixel on an edge shows one surface or the other as the jitter moves, and averaging both lights a crevice with the light its lip receives
						float3 history_N = oct_decode(texelFetch(TEXTURE(shadow_data.history_normal_tex), texel, 0).rg);
						float w = (offset.x == 0 ? 1.0 - f.x : f.x) * (offset.y == 0 ? 1.0 - f.y : f.y) * smoothstep(0.8, 0.95, dot(history_N, N));
						// a pixel without a group's light holds a placeholder visibility of one, averaged in it lights a shadowed surface the jitter or motion puts there
						float2 wv = w * value.ba;
						total += w;
						length_sum += w * moments.x;
						has_sum += w * value.ba;
						visibility_sum += wv * value.rg;
						squared_sum += wv * moments.zw;
						visibility_total += wv;
					}

					if (total > 1e-3) {
						history_length = length_sum / total;
						history.ba = has_sum / total;
						history.rg = select((visibility_total > float2(1e-6)), visibility_sum / max(visibility_total, float2(1e-6)), current.rg);
						history_squared = select((visibility_total > float2(1e-6)), squared_sum / max(visibility_total, float2(1e-6)), history.rg * history.rg);
					}
				}

				float2 mean = float2(0.0);
				float2 mean_squared = float2(0.0);
				float2 count = float2(0.0);

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float4 value = texelFetch(TEXTURE(shadow_data.raw_tex), clamp(pos + int2(x, y), int2(0), size - 1), 0);
						mean += value.rg * value.ba;
						mean_squared += value.rg * value.rg * value.ba;
						count += value.ba;
					}
				}

				mean /= max(count, float2(1.0));
				float2 spread = select((count > float2(0.0)), 1.5 * sqrt(max(mean_squared / max(count, float2(1.0)) - mean * mean, float2(0.0))) + 0.3, float2(1.0));
				float2 clamped = clamp(history.rg, mean - spread, mean + spread);

				if (clamped != history.rg) history_length = min(history_length, 3.0);

				history.rg = clamped;
				history_length = min(history_length + 1.0, shadow_data.max_history);
				float alpha = 1.0 / history_length;
				float2 history_weight = history.ba * (1.0 - alpha);
				float2 current_weight = current.ba * alpha;
				float2 weight = max(history_weight + current_weight, float2(1e-6));
				float2 present = float2((history_weight + current_weight > float2(0.0)));
				float4 visibility = float4(
					lerp(float2(1.0), (history.rg * history_weight + current.rg * current_weight) / weight, present),
					lerp(history.ba, current.ba, alpha)
				);
				float2 squared = lerp(float2(1.0), (history_squared * history_weight + current.rg * current.rg * current_weight) / weight, present);
				float view_depth = 0.0;
				float depth = gbuffer_depth(pos);

				if (depth > 0.0) {
					float4 clip = float4(uv * 2.0 - 1.0, depth, 1.0);
					float4 view = shadow_data.inv_projection * clip;
					view_depth = -view.z / view.w;
				}

				imageStore(out_visibility, pos, visibility);
				imageStore(out_moments, pos, float4(history_length, view_depth, squared));
				imageStore(out_normal, pos, float4(oct_encode(N), 0.0, 0.0));
			}
		]],
	},
	pass_filter(0),
	pass_filter(1),
	pass_filter(2),
}

local function is_enabled()
	return not render3d.IsDenoisingBypassed()
end

return RenderPass.RegisterPass{
	Name = "ray_shadows",
	ShouldDraw = is_enabled,
	Pipelines = passes,
}
