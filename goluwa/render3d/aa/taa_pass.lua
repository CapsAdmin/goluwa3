local Vec2 = import("goluwa/structs/vec2.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local rcas = import("goluwa/render3d/aa/rcas.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local halton

do
	function halton(i, base)
		local f, r = 1, 0

		while i > 0 do
			f = f / base
			r = r + f * (i % base)
			i = math.floor(i / base)
		end

		return r
	end
end

local ZERO = Vec2(0, 0)

local function get_jitter_phase_count(input, viewport)
	return math.ceil(8 * (viewport.w / input.x) ^ 2)
end

local frame_state = {
	history_valid = 0,
	last_frame = -1,
	last_width = 0,
	last_height = 0,
	last_input_width = 0,
	last_input_height = 0,
}
local EXPOSURE_GLSL = "float get_compress_exposure(int pre_exposure_tex) { return pre_exposure_tex != -1 ? " .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. " : 1.0; }"

local function is_enabled()
	return render3d.IsAntiAliasingEnabled("taa")
end

local function attachment(name, previous, attachment_name)
	local frame = system.GetFrameNumber()
	return render3d.pipelines[name]:GetFramebuffer((previous and frame + 1 or frame) % 2 + 1):GetAttachment(attachment_name)
end

local function write_jitter_delta(block)
	local camera = render3d.GetCamera()
	local jitter = camera:GetJitter()
	local viewport = camera:GetViewport()
	block.jitter_delta[0] = (render3d.previous_jitter.x - jitter.x) / viewport.w
	block.jitter_delta[1] = (render3d.previous_jitter.y - jitter.y) / viewport.h
end

local REPROJECT_GLSL = [[
	static const float FP16_MIN = 6.10e-05;
	static const float FP16_MAX = 65504.0;

	bool is_uv_inside(float2 uv) {
		return all((uv >= float2(0.0))) && all((uv <= float2(1.0)));
	}

	float min_divided_by_max(float a, float b) {
		float m = max(a, b);
		return m > 0.0 ? min(a, b) / m : 0.0;
	}
]]
return RenderPass.RegisterPass{
	Name = "taa",
	Group = "anti aliasing",
	ShouldDraw = is_enabled,
	SceneColorFramebuffer = function()
		if not render3d.IsAntiAliasingEnabled("taa") then return nil end

		if render3d.pipelines.taa_sharpen.is_enabled() then
			return render3d.pipelines.taa_sharpen:GetFramebuffer()
		end

		return render3d.pipelines.taa:GetFramebuffer(system.GetFrameNumber() % 2 + 1)
	end,
	Pipelines = {
		{
			Name = "taa_inputs",
			ComputePass = true,
			StorageImages = {
				{Attachment = "inputs"},
				{Attachment = "view_depth"},
				{Attachment = "translucency"},
			},
			Resolution = "internal",
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"inputs", "rgba"}},
				{"r16_sfloat", {"view_depth", "r"}},
				{"r16g16_sfloat", {"translucency", "rg"}},
			},
			FramebufferCount = 2,
			PreRender = function()
				local camera = render3d.GetMainCamera()
				render3d.previous_jitter = camera:GetJitter():Copy()

				if not render3d.IsJitteredAntiAliasingEnabled() then
					camera:SetJitter(ZERO)
					return
				end

				local input = render3d.GetRenderSize()
				local viewport = camera:GetViewport()
				local i = system.GetFrameNumber() % get_jitter_phase_count(input, viewport) + 1
				camera:SetJitter(
					Vec2(
						(halton(i, 2) - 0.5) * viewport.w / input.x,
						(halton(i, 3) - 0.5) * viewport.h / input.y
					)
				)
			end,
			UniformBuffers = {
				{
					Name = "inputs_data",
					Block = {
						render3d.camera_block,
						render3d.prev_camera_block,
						gbuffer_layout.block,
						{"source_tex", "int"},
						{"water_distance_tex", "int"},
						{"translucent_motion_tex", "int"},
						{"translucent_additive_tex", "int"},
						{"medium_tex", "int"},
						post_source.pre_exposure_block,
					},
					Write = function(self, block)
						local frame = system.GetFrameNumber()
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("taa"))
						block.water_distance_tex = (
								render3d.IsOceanEnabled() or
								render3d.IsWaterEnabled()
							) and
							render3d.IsPassEnabled("water") and
							render3d.pipelines.water.framebuffers and
							self:GetTextureIndex(render3d.pipelines.water:GetFramebuffer(frame % 2 + 1):GetAttachment("water_distance")) or
							-1
						block.translucent_motion_tex = render3d.IsPassEnabled("translucent") and
							self:GetTextureIndex(render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("motion")) or
							-1
						block.translucent_additive_tex = render3d.IsPassEnabled("translucent") and
							self:GetTextureIndex(render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("additive")) or
							-1
						block.medium_tex = render3d.IsPassEnabled("volumetric_fog") and
							self:GetTextureIndex(render3d.pipelines.volumetric_fog:GetFramebuffer():GetAttachment("medium")) or
							-1
						local size = render.GetRenderImageSize()
						local input = render3d.GetRenderSize()
						local state = frame_state
						state.history_valid = (
								not render3d.IsAAHistoryDropped() and
								state.last_frame == frame - 1 and
								state.last_width == size.x and
								state.last_height == size.y and
								state.last_input_width == input.x and
								state.last_input_height == input.y
							)
							and
							1 or
							0
						state.last_frame = frame
						state.last_width, state.last_height = size.x, size.y
						state.last_input_width, state.last_input_height = input.x, input.y
						return block
					end,
				},
			},
			Shader = REPROJECT_GLSL .. gbuffer_layout.GetDecodeGLSL("inputs_data") .. "\n" .. post_source.GetCompressGLSL() .. post_source.GetPreExposureGLSL("inputs_data") .. EXPOSURE_GLSL .. screen_reconstruct.GetViewRayFromUVGLSL("inputs_data") .. screen_reconstruct.GetViewDepthGLSL("inputs_data") .. screen_reconstruct.GetViewPosGLSL("inputs_data") .. [[
			void main() {
				if (!pass_init()) return;
				int2 size = texture_size(TEXTURE(inputs_data.depth_tex), 0);
				int2 pixel = pass_pixel;
				float2 uv = (float2(pixel) + 0.5) / float2(size);
				float depth = fetch_texel(TEXTURE(inputs_data.depth_tex), pixel, 0).r;
				float closest_depth = 0.0;
				int2 closest_pixel = pixel;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						int2 p = clamp(pixel + int2(x, y), int2(0), size - 1);
						float d = fetch_texel(TEXTURE(inputs_data.depth_tex), p, 0).r;

						if (d > closest_depth) {
							closest_depth = d;
							closest_pixel = p;
						}
					}
				}

				float2 closest_uv = (float2(closest_pixel) + 0.5) / float2(size);
				float2 motion;
				float expected_depth = -1.0;

				if (closest_depth > 0.0 && inputs_data.velocity_tex != -1) {
					motion = fetch_texel(TEXTURE(inputs_data.velocity_tex), closest_pixel, 0).xy;
					expected_depth = depth > 0.0 ? fetch_texel(TEXTURE(inputs_data.velocity_tex), pixel, 0).z : -1.0;
				} else {
					float4 world_pos = mul(float4(get_view_pos(closest_uv, closest_depth), 1.0), inputs_data.inv_view);
					float4 prev_clip = mul(float4(world_pos.xyz, 1.0), mul(inputs_data.prev_view, inputs_data.prev_projection));
					motion = closest_uv - (prev_clip.xy / prev_clip.w * 0.5 + 0.5);
				}

				float4 water = inputs_data.water_distance_tex != -1 ? fetch_texel(TEXTURE(inputs_data.water_distance_tex), pixel, 0) : float4(-1.0);
				float water_distance = water.r;

				if (water_distance > 0.0) {
					float4 water_clip = mul(float4(inputs_data.camera_position + get_view_ray(uv) * water_distance, 1.0), mul(inputs_data.prev_view, inputs_data.prev_projection));
					motion = uv - (water_clip.xy / water_clip.w * 0.5 + 0.5);
					expected_depth = -1.0;
				}

				float view_depth = depth > 0.0 ? get_view_depth(uv, depth) : FP16_MAX;
				// the sky counts as all medium, but has no surface to hide: its pixels keep the dilated motion of thin geometry in front of it
				float2 medium = inputs_data.medium_tex != -1 && depth > 0.0 ? TEXTURE(inputs_data.medium_tex).SampleLevel(uv, 0.0).rg : float2(0.0);

				// a pixel that is mostly the fog in front of its surface moves like the fog's light, from about its mean distance, not like the surface behind it: a surface hidden in fog would otherwise show its outline as the history follows it, and its depth edges reject the history of fog that is the same on both sides
				if (medium.x > 0.0) {
					float4 medium_clip = mul(float4(inputs_data.camera_position + get_view_ray(uv) * medium.y, 1.0), mul(inputs_data.prev_view, inputs_data.prev_projection));
					motion = lerp(motion, uv - (medium_clip.xy / medium_clip.w * 0.5 + 0.5), medium.x);
					// parallax goes with the inverse depth, so this is the depth that moves like the mixed motion
					view_depth = 1.0 / lerp(1.0 / view_depth, 1.0 / (medium.y * -normalize(get_view_pos(uv, 0.5)).z), medium.x);

					if (medium.x > 0.5) expected_depth = -1.0;
				}

				float reactive = water_distance > 0.0 ? smoothstep(0.1, 1.0, water.a) : depth > 0.0 ? gbuffer_reactive(pixel) : 0.0;
				float transparency = 0.0;

				if (inputs_data.translucent_motion_tex != -1) {
					float4 translucent = fetch_texel(TEXTURE(inputs_data.translucent_motion_tex), pixel, 0);
					float coverage = min(translucent.b, 1.0);
					// the part of it that is hairs (strands/passes.lua), which are lit and move like a surface. What is behind them may still be noisy, and where they move over it the history of them has to go
					float emission = dot(fetch_texel(TEXTURE(inputs_data.translucent_additive_tex), pixel, 0).rgb, float3(1.0));
					float apart = coverage > 0.0 ? smoothstep(0.25, 1.5, length((translucent.rg / translucent.b - motion) * float2(size))) : 0.0;
					reactive = max(reactive, max(smoothstep(0.0, 0.02, emission), 0.6 * smoothstep(0.0, 0.2, coverage - translucent.a * (1.0 - apart))));

					if (coverage > 0.0) {
						float2 translucent_motion = translucent.rg / translucent.b;
						transparency = 2.0 * min(coverage, 1.0 - coverage) * smoothstep(0.5, 2.0, length((translucent_motion - motion) * float2(size)));

						if (coverage > 0.5) {
							motion = translucent_motion;
							expected_depth = -1.0;
						}
					}
				}

				float exposure = get_compress_exposure(inputs_data.pre_exposure_tex);
				float luma = compress(max(fetch_texel(TEXTURE(inputs_data.source_tex), pixel, 0).rgb, float3(0.0)), exposure).x;
				set_inputs(float4(motion, expected_depth, luma));
				set_view_depth(min(view_depth, FP16_MAX));
				set_translucency(float2(reactive, transparency));
			}
		]],
		},
		{
			Name = "taa_reactivity",
			ComputePass = true,
			StorageImages = {{Attachment = "masks"}, {Attachment = "luma_envelope"}},
			Resolution = "internal",
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"masks", "rgba"}},
				{"r16g16_sfloat", {"luma_envelope", "rg"}},
			},
			FramebufferCount = 2,
			UniformBuffers = {
				{
					Name = "reactivity_data",
					Block = {
						{"jitter_delta", "vec2"},
						{"inputs_tex", "int"},
						{"view_depth_tex", "int"},
						{"translucency_tex", "int"},
						{"prev_translucency_tex", "int"},
						{"prev_inputs_tex", "int"},
						{"prev_view_depth_tex", "int"},
						{"prev_luma_envelope_tex", "int"},
						{"history_valid", "int"},
					},
					Write = function(self, block)
						write_jitter_delta(block)
						block.inputs_tex = self:GetTextureIndex(attachment("taa_inputs", false, "inputs"))
						block.view_depth_tex = self:GetTextureIndex(attachment("taa_inputs", false, "view_depth"))
						block.translucency_tex = self:GetTextureIndex(attachment("taa_inputs", false, "translucency"))
						block.prev_translucency_tex = self:GetTextureIndex(attachment("taa_inputs", true, "translucency"))
						block.prev_inputs_tex = self:GetTextureIndex(attachment("taa_inputs", true, "inputs"))
						block.prev_view_depth_tex = self:GetTextureIndex(attachment("taa_inputs", true, "view_depth"))
						block.prev_luma_envelope_tex = self:GetTextureIndex(attachment("taa_reactivity", true, "luma_envelope"))
						block.history_valid = frame_state.history_valid
						return block
					end,
				},
			},
			Shader = REPROJECT_GLSL .. [[
			static const float LUMA_ENVELOPE_BLEND = 0.125;
			static const int2 CROSS[5] = int2[5](int2(0, 0), int2(-1, 0), int2(1, 0), int2(0, -1), int2(0, 1));

			static int2 size;

			float minimum_difference(float current_set[5], float2 previous_ranges[9]) {
				float min_diff = FP16_MAX;

				for (int i = 0; i < 5; i++) {
					for (int j = 0; j < 9; j++) {
						float nearest = clamp(current_set[i], previous_ranges[j].x, previous_ranges[j].y);
						float diff = current_set[i] - nearest;

						if (abs(diff) <= FP16_MIN) return 0.0;

						diff = sign(diff) * (1.0 - min_divided_by_max(current_set[i], max(nearest, FP16_MIN)));
						min_diff = abs(diff) < abs(min_diff) ? diff : min_diff;
					}
				}

				return min_diff;
			}

			void main() {
				if (!pass_init()) return;
				size = texture_size(TEXTURE(reactivity_data.inputs_tex), 0);
				int2 pixel = pass_pixel;
				float2 uv = (float2(pixel) + 0.5) / float2(size);
				float4 inputs = fetch_texel(TEXTURE(reactivity_data.inputs_tex), pixel, 0);
				float2 motion = inputs.xy;
				float expected_depth = inputs.z;
				float2 prev_uv = uv - motion + reactivity_data.jitter_delta;
				bool inside = reactivity_data.history_valid != 0 && is_uv_inside(prev_uv);
				float disocclusion = 0.0;
				float shading_difference = 0.0;
				int2 reprojected_pixel = clamp(int2((uv - motion) * float2(size)), int2(0), size - 1);
				float luma = max(inputs.w, FP16_MIN);
				float2 luma_envelope = float2(luma);

				if (inside) {
					int2 prev_base = int2(floor(prev_uv * float2(size)));
					float relative_motion = 0.0;
					float current_set[5];
					float2 previous_ranges[9];

					for (int y = -1; y <= 1; y++) {
						for (int x = -1; x <= 1; x++) {
							int2 p = clamp(prev_base + int2(x, y), int2(0), size - 1);
							float4 previous = fetch_texel(TEXTURE(reactivity_data.prev_inputs_tex), p, 0);
							relative_motion = max(relative_motion, length((previous.xy - motion) * float2(size)));
							previous_ranges[(y + 1) * 3 + x + 1] = fetch_texel(TEXTURE(reactivity_data.prev_luma_envelope_tex), clamp(reprojected_pixel + int2(x, y), int2(0), size - 1), 0).rg;
						}
					}

					if (expected_depth > 0.0) {
						float4 previous_depth = TEXTURE(reactivity_data.prev_view_depth_tex).GatherRed(prev_uv);
						disocclusion = smoothstep(0.02, 0.1, (expected_depth - max(max(previous_depth.x, previous_depth.y), max(previous_depth.z, previous_depth.w))) / expected_depth) * smoothstep(0.25, 1.0, relative_motion);
					}

					for (int i = 0; i < 5; i++) {
						current_set[i] = max(fetch_texel(TEXTURE(reactivity_data.inputs_tex), clamp(pixel + CROSS[i], int2(0), size - 1), 0).w, FP16_MIN);
					}

					shading_difference = minimum_difference(current_set, previous_ranges);
					float2 previous_envelope = previous_ranges[4];
					luma_envelope = disocclusion > 0.5 ? luma_envelope : float2(min(luma, lerp(previous_envelope.x, luma, LUMA_ENVELOPE_BLEND)), max(luma, lerp(previous_envelope.y, luma, LUMA_ENVELOPE_BLEND)));
				}

				float velocity_4k = length(motion * float2(3840.0, 2160.0));
				float reprojected_velocity_4k = length(fetch_texel(TEXTURE(reactivity_data.inputs_tex), reprojected_pixel, 0).xy * float2(3840.0, 2160.0));
				float divergence = velocity_4k > 0.0 ?
					(1.0 - clamp(reprojected_velocity_4k / velocity_4k, 0.0, 1.0)) *
					min_divided_by_max(fetch_texel(TEXTURE(reactivity_data.view_depth_tex), reprojected_pixel, 0).r, fetch_texel(TEXTURE(reactivity_data.view_depth_tex), pixel, 0).r) *
					clamp(velocity_4k / 10.0, 0.0, 1.0) :
					0.0;
				float reactive_input = 0.0;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						reactive_input = max(reactive_input, fetch_texel(TEXTURE(reactivity_data.translucency_tex), clamp(pixel + int2(x, y), int2(0), size - 1), 0).r);
					}
				}

				// where a translucent layer was last frame its blend is in the history, and if the layer has moved on (a wing, a trail) the opaque motion reprojects that blend: clipping keeps it as a thin outline wherever the neighbourhood holds the layer's colours, and a capped history still shows it. The pixels it left have no history that fits
				if (inside) {
					int2 prev_pixel = int2(floor(prev_uv * float2(size)));
					float left = 0.0;

					for (int y = -1; y <= 1; y++) {
						for (int x = -1; x <= 1; x++) {
							left = max(left, fetch_texel(TEXTURE(reactivity_data.prev_translucency_tex), clamp(prev_pixel + int2(x, y), int2(0), size - 1), 0).r);
						}
					}

					float present = fetch_texel(TEXTURE(reactivity_data.translucency_tex), pixel, 0).r;
					disocclusion = max(disocclusion, smoothstep(0.1, 0.5, left) * (1.0 - smoothstep(0.1, 0.4, present)));
					reactive_input = max(reactive_input, left);
				}

				float transparency = fetch_texel(TEXTURE(reactivity_data.translucency_tex), pixel, 0).g;
				set_masks(float4(max(divergence, transparency), disocclusion, shading_difference, reactive_input));
				set_luma_envelope(luma_envelope);
			}
		]],
		},
		{
			Name = "taa_shading",
			ComputePass = true,
			StorageImages = {{Attachment = "reactivity"}, {Attachment = "luma_history"}},
			Resolution = "internal",
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"reactivity", "rgba"}},
				{"r16g16b16a16_sfloat", {"luma_history", "rgba"}},
			},
			FramebufferCount = 2,
			UniformBuffers = {
				{
					Name = "shading_data",
					Block = {
						{"jitter_delta", "vec2"},
						{"masks_tex", "int"},
						{"inputs_tex", "int"},
						{"prev_inputs_tex", "int"},
						{"prev_luma_history_tex", "int"},
						{"history_valid", "int"},
					},
					Write = function(self, block)
						write_jitter_delta(block)
						block.masks_tex = self:GetTextureIndex(attachment("taa_reactivity", false, "masks"))
						block.inputs_tex = self:GetTextureIndex(attachment("taa_inputs", false, "inputs"))
						block.prev_inputs_tex = self:GetTextureIndex(attachment("taa_inputs", true, "inputs"))
						block.prev_luma_history_tex = self:GetTextureIndex(attachment("taa_shading", true, "luma_history"))
						block.history_valid = frame_state.history_valid
						return block
					end,
				},
			},
			Shader = REPROJECT_GLSL .. [[
			void main() {
				if (!pass_init()) return;
				int2 size = texture_size(TEXTURE(shading_data.masks_tex), 0);
				int2 pixel = pass_pixel;
				float2 uv = (float2(pixel) + 0.5) / float2(size);
				float4 masks = fetch_texel(TEXTURE(shading_data.masks_tex), pixel, 0);
				float reactive = clamp(max(masks.x, masks.w), 0.0, 1.0);
				float disocclusion = clamp(masks.y, 0.0, 1.0);
				float shading_change = 0.0;

				for (int level = 0; level < 3; level++) {
					int block = 1 << level;
					int2 base = (pixel / block) * block;
					float difference = 0.0;
					float sign_sum = 0.0;

					for (int y = 0; y < block; y++) {
						for (int x = 0; x < block; x++) {
							float d = fetch_texel(TEXTURE(shading_data.masks_tex), min(base + int2(x, y), size - 1), 0).z;
							difference += d;
							sign_sum += d != 0.0 ? sign(d) : 0.0;
						}
					}

					float value = abs(difference * sign_sum) / float(block * block * block * block);

					if (value > 0.0) shading_change = max(shading_change, value);
				}

				shading_change = clamp(shading_change, 0.0, 1.0);
				float4 inputs = fetch_texel(TEXTURE(shading_data.inputs_tex), pixel, 0);
				float2 prev_uv = uv - inputs.xy + shading_data.jitter_delta;
				float4 luma_history = float4(0.0);
				float instability = 0.0;

				float2 prev_motion = fetch_texel(TEXTURE(shading_data.prev_inputs_tex), clamp(int2(prev_uv * float2(size)), int2(0), size - 1), 0).xy;
				bool same_motion = length((prev_motion - inputs.xy) * float2(3840.0, 2160.0)) < 2.0;

				if (shading_data.history_valid != 0 && is_uv_inside(prev_uv) && disocclusion < 0.1 && shading_change < 0.1 && same_motion) {
					luma_history = TEXTURE(shading_data.prev_luma_history_tex).SampleLevel(prev_uv, 0.0);
					float luma = inputs.w;
					float diff0 = luma - luma_history.x;
					float similarity0 = min_divided_by_max(luma, luma_history.x);
					float max_similarity = similarity0;

					if (similarity0 < 1.0) {
						for (int i = 1; i < 4; i++) {
							if (sign(diff0) == sign(luma - luma_history[i])) max_similarity = max(max_similarity, min_divided_by_max(luma, luma_history[i]));
						}

						instability = float(max_similarity > similarity0);
					}

					luma_history = float4(luma, luma_history.xyz);
					instability *= float(luma_history.w != 0.0);
					instability *= (1.0 - clamp(length(inputs.xy * float2(3840.0, 2160.0)) / 20.0, 0.0, 1.0)) * (1.0 - disocclusion) * (1.0 - reactive) * (1.0 - shading_change);
				}

				set_reactivity(float4(reactive, disocclusion, shading_change, instability));
				set_luma_history(luma_history);
			}
		]],
		},
		{
			Name = "taa",
			ComputePass = true,
			StorageImages = {
				{Attachment = "color"},
				{Attachment = "history_state"},
				{Attachment = "linear_color"},
				{Attachment = "envelope_min"},
				{Attachment = "envelope_max"},
			},
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"color", "rgba"}},
				{"r16g16_sfloat", {"history_state", "rg"}},
				{"r16g16b16a16_sfloat", {"linear_color", "rgba"}},
				{"r16g16b16a16_sfloat", {"envelope_min", "rgba"}},
				{"r16g16b16a16_sfloat", {"envelope_max", "rgba"}},
			},
			FramebufferCount = 2,
			UniformBuffers = {
				{
					Name = "taa_data",
					Block = {
						render3d.camera_block,
						render3d.prev_camera_block,
						{"jitter_phase_count", "float"},
						{"jitter_delta", "vec2"},
						{"source_tex", "int"},
						{"history_tex", "int"},
						{"history_state_tex", "int"},
						{"linear_history_tex", "int"},
						{"envelope_min_history_tex", "int"},
						{"envelope_max_history_tex", "int"},
						{"inputs_tex", "int"},
						{"prev_inputs_tex", "int"},
						{"view_depth_tex", "int"},
						{"prev_view_depth_tex", "int"},
						{"reactivity_tex", "int"},
						{"light_change_tex", "int"},
						post_source.pre_exposure_block,
						{"history_valid", "int"},
					},
					Write = function(self, block)
						block.jitter_phase_count = get_jitter_phase_count(render3d.GetRenderSize(), render3d.GetCamera():GetViewport())
						write_jitter_delta(block)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("taa"))
						block.history_tex = self:GetTextureIndex(attachment("taa", true, "color"))
						block.history_state_tex = self:GetTextureIndex(attachment("taa", true, "history_state"))
						block.linear_history_tex = self:GetTextureIndex(attachment("taa", true, "linear_color"))
						block.envelope_min_history_tex = self:GetTextureIndex(attachment("taa", true, "envelope_min"))
						block.envelope_max_history_tex = self:GetTextureIndex(attachment("taa", true, "envelope_max"))
						block.inputs_tex = self:GetTextureIndex(attachment("taa_inputs", false, "inputs"))
						block.prev_inputs_tex = self:GetTextureIndex(attachment("taa_inputs", true, "inputs"))
						block.view_depth_tex = self:GetTextureIndex(attachment("taa_inputs", false, "view_depth"))
						block.prev_view_depth_tex = self:GetTextureIndex(attachment("taa_inputs", true, "view_depth"))
						block.reactivity_tex = self:GetTextureIndex(attachment("taa_shading", false, "reactivity"))
						local light_change = gi.GetScreenLightChangeTexture()
						block.light_change_tex = light_change and self:GetTextureIndex(light_change) or -1
						block.history_valid = frame_state.history_valid
						return block
					end,
				},
			},
			Shader = [[
]] .. post_source.GetCompressGLSL() .. post_source.GetPreExposureGLSL("taa_data") .. EXPOSURE_GLSL .. screen_reconstruct.GetViewDepthGLSL("taa_data") .. screen_reconstruct.GetViewPosGLSL("taa_data") .. REPROJECT_GLSL .. [[
			static const float AVERAGE_LANCZOS_WEIGHT_PER_FRAME = 0.74 / 16.0;
			static const float ACCUMULATION_ADDED_PER_FRAME = 1.0 / 3.0;
			static const float MIN_DISOCCLUSION_ACCUMULATION = -1.0 / 3.0;
			static const float LOCK_THRESHOLD = 1.0;
			static const float LOCK_MAX = 2.0;
			static const float ENVELOPE_BLEND = 0.125;

			static int2 input_size;
			static float exposure;

			float load_luma(int2 p) {
				return compress(max(fetch_texel(TEXTURE(taa_data.source_tex), clamp(p, int2(0), input_size - 1), 0).rgb, float3(0.0)), exposure).x;
			}

			float thin_feature_confidence(int2 p) {
				float samples[9];
				const int2 offsets[9] = int2[9](int2(0, 0), int2(-1, -1), int2(0, -1), int2(1, -1), int2(-1, 0), int2(1, 0), int2(-1, 1), int2(0, 1), int2(1, 1));
				float luma_min = 3.402823466e+38;
				float luma_max = 1.175494351e-38;

				for (int i = 0; i < 9; i++) {
					samples[i] = load_luma(p + offsets[i]);
					luma_min = min(luma_min, samples[i]);
					luma_max = max(luma_max, samples[i]);
				}

				float dissimilar_min = 3.402823466e+38;
				float dissimilar_max = 0.0;
				uint pattern = 1u;

				for (int i = 1; i < 9; i++) {
					if (abs(samples[i] - samples[0]) / (luma_max - luma_min) < 0.9) {
						pattern |= 1u << uint(i);
					} else {
						dissimilar_min = min(dissimilar_min, samples[i]);
						dissimilar_max = max(dissimilar_max, samples[i]);
					}
				}

				if (!(samples[0] > dissimilar_max || samples[0] < dissimilar_min)) return 0.0;

				const uint rejection[4] = uint[4](0x17u, 0x2Du, 0xD1u, 0x1A1u);

				for (int i = 0; i < 4; i++) {
					if ((pattern & rejection[i]) == rejection[i]) return 0.0;
				}

				return 1.0 - luma_min / luma_max;
			}

			float lanczos2_approx_sq(float x2) {
				x2 = min(x2, 4.0);
				float a = (2.0 / 5.0) * x2 - 1.0;
				float b = (1.0 / 4.0) * x2 - 1.0;
				return ((25.0 / 16.0) * a * a - (25.0 / 16.0 - 1.0)) * (b * b);
			}

			float compressed_luminance(float3 c) {
				return luminance(max(ycocg_to_rgb(c), float3(0.0)));
			}

			// a compressed colour clamped a channel at a time can take its brightness from a white sample and its colour from a green one, and be brighter than both: near 1 that is thousands of times the light either stood for
			float3 bound_luminance(float3 c, float limit) {
				float l = compressed_luminance(c);
				return l > limit ? c * (limit / l) : c;
			}

			float2 clamp_uv(float2 uv, float2 size) {
				return clamp(uv, float2(0.5) / size, float2(1.0) - float2(0.5) / size);
			}

			float3 fetch_history(int history_tex, float2 uv, float history_scale, bool compressed) {
				float3 c = TEXTURE(history_tex).SampleLevel(uv, 0.0).rgb * history_scale;
				return compressed ? compress(c, exposure) : c;
			}

			float3 sample_history(int history_tex, float2 uv, float2 size, float history_scale, bool compressed) {
				float2 position = uv * size;
				float2 center = floor(position - 0.5) + 0.5;
				float2 f = position - center;
				float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
				float2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
				float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
				float2 w3 = f * f * (-0.5 + 0.5 * f);
				float2 w12 = w1 + w2;
				float2 tc0 = clamp_uv((center - 1.0) / size, size);
				float2 tc3 = clamp_uv((center + 2.0) / size, size);
				float2 tc12 = clamp_uv((center + w2 / w12) / size, size);
				float3 tap_top = fetch_history(history_tex, float2(tc12.x, tc0.y), history_scale, compressed);
				float3 tap_left = fetch_history(history_tex, float2(tc0.x, tc12.y), history_scale, compressed);
				float3 tap_middle = fetch_history(history_tex, float2(tc12.x, tc12.y), history_scale, compressed);
				float3 tap_right = fetch_history(history_tex, float2(tc3.x, tc12.y), history_scale, compressed);
				float3 tap_bottom = fetch_history(history_tex, float2(tc12.x, tc3.y), history_scale, compressed);
				float4 result =
					float4(tap_top, 1.0) * (w12.x * w0.y) +
					float4(tap_left, 1.0) * (w0.x * w12.y) +
					float4(tap_middle, 1.0) * (w12.x * w12.y) +
					float4(tap_right, 1.0) * (w3.x * w12.y) +
					float4(tap_bottom, 1.0) * (w12.x * w3.y);
				float3 history = result.rgb / result.a;
				history = clamp(history, min(min(min(tap_top, tap_left), min(tap_middle, tap_right)), tap_bottom), max(max(max(tap_top, tap_left), max(tap_middle, tap_right)), tap_bottom));

				if (!compressed) return history;

				return bound_luminance(history, max(max(max(compressed_luminance(tap_top), compressed_luminance(tap_left)), max(compressed_luminance(tap_middle), compressed_luminance(tap_right))), compressed_luminance(tap_bottom)));
			}

			void main() {
				if (!pass_init()) return;
				input_size = texture_size(TEXTURE(taa_data.source_tex), 0);
				float2 output_size = float2(texture_size(TEXTURE(taa_data.history_tex), 0));
				int2 pixel = pass_pixel;
				float2 hr_uv = (float2(pixel) + 0.5) / output_size;
				exposure = get_compress_exposure(taa_data.pre_exposure_tex);

				int2 nucleus = clamp(int2(hr_uv * float2(input_size)), int2(0), input_size - 1);
				float2 motion = fetch_texel(TEXTURE(taa_data.inputs_tex), nucleus, 0).xy;
				float view_depth = fetch_texel(TEXTURE(taa_data.view_depth_tex), nucleus, 0).r;
				float2 lr_uv_jittered = hr_uv + taa_data.jitter / float2(input_size);
				float4 reactivity = clamp(TEXTURE(taa_data.reactivity_tex).SampleLevel(clamp_uv(lr_uv_jittered, float2(input_size)), 0.0), 0.0, 1.0);
				float reactive = reactivity.x;
				float disocclusion = reactivity.y;
				float shading_change = reactivity.z;
				float luma_instability = reactivity.w;

				float2 reprojected_uv = hr_uv - motion;
				bool existing_sample = taa_data.history_valid != 0 && is_uv_inside(reprojected_uv);
				float velocity_4k = length(motion * float2(3840.0, 2160.0));

				float2 history_state = existing_sample ? TEXTURE(taa_data.history_state_tex).SampleLevel(clamp_uv(reprojected_uv, output_size), 0.0).rg : float2(0.0);
				float accumulation = clamp(history_state.x, 0.0, 1.0);
				accumulation = lerp(accumulation, 0.0, shading_change);
				accumulation = lerp(accumulation, min(MIN_DISOCCLUSION_ACCUMULATION, accumulation), disocclusion);
				accumulation *= float(round(accumulation * 100.0) > 1.0);
				float stored_accumulation = clamp(accumulation + ACCUMULATION_ADDED_PER_FRAME, 0.0, 1.0);
				bool initial_sample = accumulation == 0.0;

				float relative_motion = 0.0;
				int2 previous_nucleus = clamp(int2((reprojected_uv + taa_data.jitter_delta) * float2(input_size)), int2(0), input_size - 1);

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float2 neighbour_motion = fetch_texel(TEXTURE(taa_data.inputs_tex), clamp(nucleus + int2(x, y), int2(0), input_size - 1), 0).xy;
						float2 previous_motion = fetch_texel(TEXTURE(taa_data.prev_inputs_tex), clamp(previous_nucleus + int2(x, y), int2(0), input_size - 1), 0).xy;
						relative_motion = max(relative_motion, max(length((neighbour_motion - motion) * float2(input_size)), length((previous_motion - motion) * float2(input_size))));
					}
				}

				// what was around here last frame moves with the camera like points at its depths: when the camera starts moving, a surface leaving still pixels shows no motion difference in either frame's vectors
				float2 previous_depth_range = float2(FP16_MAX, 0.0);

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float d = fetch_texel(TEXTURE(taa_data.prev_view_depth_tex), clamp(previous_nucleus + int2(x, y), int2(0), input_size - 1), 0).r;

						if (d < FP16_MAX) previous_depth_range = float2(min(previous_depth_range.x, d), max(previous_depth_range.y, d));
					}
				}

				if (previous_depth_range.x < FP16_MAX) {
					float3 view_pos = get_view_pos(hr_uv, 0.5);

					for (int i = 0; i < 2; i++) {
						float4 previous_clip = mul((mul(float4(view_pos * (previous_depth_range[i] / -view_pos.z), 1.0), taa_data.inv_view)), mul(taa_data.prev_view, taa_data.prev_projection));
						relative_motion = max(relative_motion, length((hr_uv - (previous_clip.xy / previous_clip.w * 0.5 + 0.5) - motion) * float2(input_size)));
					}
				}

				float lock = history_state.y;
				float lock_decrease = max(shading_change, max(reactive, disocclusion));
				// the lock follows this pixel's motion: a thin feature moving across it has left once it drifted about half a pixel
				lock = max(0.0, lock - (lock_decrease + 2.0 * relative_motion) * LOCK_MAX);
				float lock_contribution = clamp(clamp(lock - LOCK_THRESHOLD, 0.0, 1.0) * (LOCK_MAX - LOCK_THRESHOLD), 0.0, 1.0);
				float2 lr_scale = float2(input_size) / output_size;
				int2 landing = int2(ceil(float2(pixel) * lr_scale + taa_data.jitter - 0.5));

				if (all((float2(landing) + 0.5 - taa_data.jitter < (float2(pixel) + 1.0) * lr_scale)) && all((landing >= int2(0))) && all((landing < input_size))) {
					float new_lock = thin_feature_confidence(landing) * (1.0 - reactive);

					if (new_lock > 0.01) lock = min(lock + new_lock, LOCK_MAX);
				}

				lock = max(0.0, lock - 0.1 / taa_data.jitter_phase_count * (1.0 - lock_decrease));
				lock *= float(is_uv_inside(hr_uv + motion));

				float3 history = float3(0.0);
				float3 linear_history = float3(0.0);
				float3 previous_envelope_min = float3(FP16_MAX);
				float3 previous_envelope_max = float3(-FP16_MAX);

				if (existing_sample && !initial_sample) {
					previous_envelope_min = TEXTURE(taa_data.envelope_min_history_tex).SampleLevel(clamp_uv(reprojected_uv, output_size), 0.0).rgb;
					previous_envelope_max = TEXTURE(taa_data.envelope_max_history_tex).SampleLevel(clamp_uv(reprojected_uv, output_size), 0.0).rgb;
					float history_scale = get_pre_exposure() / get_previous_pre_exposure();
					history = sample_history(taa_data.history_tex, reprojected_uv, output_size, history_scale, true);
					linear_history = sample_history(taa_data.linear_history_tex, reprojected_uv, output_size, history_scale, false);
				}

				float history_weight = min(accumulation, lerp(accumulation, 0.15, max(clamp(velocity_4k / 0.5, 0.0, 1.0), reactive)));

				float2 src_output_pos = (float2(pixel) + 0.5) * float2(input_size) / output_size;
				int2 src_input_pos = int2(floor(src_output_pos));
				float2 src_unjittered_pos = float2(src_input_pos) + 0.5 - taa_data.jitter;
				float2 base_offset = src_unjittered_pos - src_output_pos;
				bool2 flip = (src_unjittered_pos > src_output_pos);
				int2 offset_tl = int2(flip.x ? -2 : -1, flip.y ? -2 : -1);

				float kernel_bias_max = min(1.99, output_size.x / float(input_size.x));
				float kernel_bias_min = max(1.0, (1.0 + kernel_bias_max) * 0.3);
				float kernel_bias_weight = min(1.0 - disocclusion * 0.5, min(1.0 - shading_change, clamp(history_weight * 5.0, 0.0, 1.0)));
				float kernel_bias = lerp(kernel_bias_min, kernel_bias_max, kernel_bias_weight);

				float3 upsampled = float3(0.0);
				float upsampled_weight = 0.0;
				float3 box_center = float3(0.0);
				float3 linear_center = float3(0.0);
				float3 box_vec = float3(0.0);
				float3 aabb_min = float3(1e9);
				float3 aabb_max = float3(-1e9);
				float box_weight = 0.0;
				float farthest_view_depth = 0.0;
				float brightest = 0.0;

				for (int row = 0; row < 3; row++) {
					for (int col = 0; col < 3; col++) {
						int2 col_row = int2(flip.x ? 3 - col : col, flip.y ? 3 - row : row);
						float2 sample_offset = base_offset + float2(offset_tl + col_row);
						int2 sample_pos = src_input_pos + offset_tl + col_row;
						int2 clamped_pos = clamp(sample_pos, int2(0), input_size - 1);
						float on_screen = float(all((sample_pos >= int2(0))) && all((sample_pos < input_size)));
						float3 linear = max(fetch_texel(TEXTURE(taa_data.source_tex), clamped_pos, 0).rgb, float3(0.0));
						float3 c = compress(linear, exposure);
						brightest = max(brightest, compressed_luminance(c));
						farthest_view_depth = max(farthest_view_depth, fetch_texel(TEXTURE(taa_data.view_depth_tex), clamped_pos, 0).r);

						if (!initial_sample) {
							float2 biased = sample_offset * kernel_bias;
							float w = on_screen * lanczos2_approx_sq(dot(biased, biased));
							upsampled += c * w;
							upsampled_weight += w;
						}

						float w = exp(-2.3 * dot(sample_offset, sample_offset)) * on_screen;
						box_center += c * w;
						linear_center += linear * w;
						box_vec += c * c * w;
						box_weight += w;
						aabb_min = min(aabb_min, c);
						aabb_max = max(aabb_max, c);
					}
				}

				box_weight = abs(box_weight) > 1.175494351e-38 ? box_weight : 1.0;
				box_center /= box_weight;
				linear_center /= box_weight;
				box_vec = sqrt(abs(box_vec / box_weight - box_center * box_center));

				upsampled_weight *= float(upsampled_weight > FP16_MIN);

				if (upsampled_weight > FP16_MIN) {
					upsampled = bound_luminance(clamp(upsampled / upsampled_weight, aabb_min, aabb_max), brightest);
					upsampled_weight *= AVERAGE_LANCZOS_WEIGHT_PER_FRAME;
				}

				if (initial_sample) {
					upsampled = box_center;
					upsampled_weight = 1.0;
					history_weight = 0.0;
				}

				float linear_blend = AVERAGE_LANCZOS_WEIGHT_PER_FRAME / (history_weight + AVERAGE_LANCZOS_WEIGHT_PER_FRAME);

				float box_t = max(
					clamp(velocity_4k / 20.0, 0.0, 1.0),
					max(
						clamp(0.75 - farthest_view_depth / taa_data.view_scale / 20.0, 0.0, 1.0),
						max(1.0 - accumulation, max(sqrt(reactive), shading_change))
					)
				);
				float3 scaled_box_vec = box_vec * float3(1.7, 1.0, 1.0) * lerp(3.0, 1.0, box_t);
				float envelope_reset = max(max(ENVELOPE_BLEND, smoothstep(0.25, 1.0, relative_motion)), max(disocclusion, max(shading_change, reactive)));

				// light from a moving light (a highlight sliding over a still surface) has no motion vectors: the envelope would keep each frame's highlight
				if (taa_data.light_change_tex != -1) {
					int2 change_size = texture_size(TEXTURE(taa_data.light_change_tex), 0);

					if ((int(fetch_texel(TEXTURE(taa_data.light_change_tex), clamp(int2(hr_uv * float2(change_size)), int2(0), change_size - 1), 0).w + 0.5) & 64) != 0) envelope_reset = 1.0;
				}
				bool has_sample = upsampled_weight > 0.0;
				float3 envelope_min = has_sample ? min(upsampled, lerp(previous_envelope_min, upsampled, envelope_reset)) : envelope_reset > 0.5 ? float3(FP16_MAX) : previous_envelope_min;
				float3 envelope_max = has_sample ? max(upsampled, lerp(previous_envelope_max, upsampled, envelope_reset)) : envelope_reset > 0.5 ? float3(-FP16_MAX) : previous_envelope_max;
				float3 box_low = min(max(box_center - scaled_box_vec, aabb_min), envelope_min);
				float3 box_high = max(min(box_center + scaled_box_vec, aabb_max), envelope_max);
				float3 history_offset = history - box_center;
				// clip toward the neighbourhood mean with each side's own reach: centring on the middle of the bounds pulls history of either side of an edge toward a mix of both
				float3 reach = max(lerp(box_center - box_low, box_high - box_center, step(0.0, history_offset)), float3(1.193e-7));
				float outside = length(history_offset / reach);

				if (outside > 1.0) {
					float3 clamped = box_center + history_offset / outside;
					float kept = clamp(max(luma_instability, lock_contribution) * accumulation * (1.0 - disocclusion), 0.0, 1.0);
					history = lerp(clamped, history, kept);
					linear_blend = lerp(linear_blend, 1.0, (1.0 - kept) * (1.0 - 1.0 / outside));
				}

				history_weight *= float(history_weight > FP16_MIN);
				history_weight = max(FP16_MIN, history_weight + upsampled_weight);
				float3 result = lerp(history, upsampled, clamp(upsampled_weight / history_weight, 0.0, 1.0));
				result = bound_luminance(result, FP16_MAX * exposure / (1.0 + FP16_MAX * exposure));
				set_color(float4(decompress(result, exposure), view_depth));
				set_history_state(float2(stored_accumulation, lock));
				set_linear_color(float4(min(lerp(linear_history, linear_center, linear_blend), float3(FP16_MAX)), 1.0));
				// a reset frame's sample still blends in the surface that just left, so the envelope restarts from the next frame
				set_envelope_min(float4(envelope_reset > 0.5 ? float3(FP16_MAX) : envelope_min, 0.0));
				set_envelope_max(float4(envelope_reset > 0.5 ? float3(-FP16_MAX) : envelope_max, 0.0));
			}
		]],
		},
		rcas.BuildPass{
			name = "taa_sharpen",
			get_source_texture = function()
				return attachment("taa", false, "color")
			end,
		},
	},
}
