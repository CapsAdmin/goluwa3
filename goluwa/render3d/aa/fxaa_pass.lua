local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
return RenderPass.RegisterPass{
	Name = "fxaa",
	ShouldDraw = function()
		return render3d.IsAntiAliasingEnabled("fxaa")
	end,
	SceneColorFramebuffer = function()
		return render3d.IsAntiAliasingEnabled("fxaa") and
			render3d.pipelines.fxaa:GetFramebuffer() or
			nil
	end,
	Pipelines = {
		{
			Name = "fxaa",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			Resolution = "internal",
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "fxaa_data",
					Block = {
						{"source_tex", "int"},
						post_source.pre_exposure_block,
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(post_source.GetRawSceneSourceTexture())
						return block
					end,
				},
			},
			Shader = [[
]] .. post_source.GetCompressGLSL() .. post_source.GetPreExposureGLSL("fxaa_data") .. [[

			static float exposure;

			float3 tap(float2 uv) {
				return compress(TEXTURE(fxaa_data.source_tex).SampleLevel(uv, 0.0).rgb, exposure);
			}

			float brightness(float3 c) {
				return sqrt(max(c.x, 0.0));
			}

			void main() {
				if (!pass_init()) return;
				int2 size = texture_size(TEXTURE(fxaa_data.source_tex), 0);
				float2 texel = 1.0 / float2(size);
				float2 uv = (pass_coord) * texel;
				exposure = fxaa_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				float4 center = TEXTURE(fxaa_data.source_tex).SampleLevel(uv, 0.0);
				float luma_m = brightness(compress(center.rgb, exposure));
				float luma_nw = brightness(tap(uv + float2(-1.0, -1.0) * texel));
				float luma_ne = brightness(tap(uv + float2(1.0, -1.0) * texel));
				float luma_sw = brightness(tap(uv + float2(-1.0, 1.0) * texel));
				float luma_se = brightness(tap(uv + float2(1.0, 1.0) * texel));
				float luma_min = min(luma_m, min(min(luma_nw, luma_ne), min(luma_sw, luma_se)));
				float luma_max = max(luma_m, max(max(luma_nw, luma_ne), max(luma_sw, luma_se)));

				if (luma_max - luma_min < max(0.03, luma_max * 0.125)) {
					set_color(center);
					return;
				}

				float2 dir = float2(-((luma_nw + luma_ne) - (luma_sw + luma_se)), (luma_nw + luma_sw) - (luma_ne + luma_se));
				float reduce = max((luma_nw + luma_ne + luma_sw + luma_se) * 0.03125, 1.0 / 128.0);
				dir = clamp(dir / (min(abs(dir.x), abs(dir.y)) + reduce), -8.0, 8.0) * texel;
				float3 a = 0.5 * (tap(uv + dir * (1.0 / 3.0 - 0.5)) + tap(uv + dir * (2.0 / 3.0 - 0.5)));
				float3 b = a * 0.5 + 0.25 * (tap(uv + dir * -0.5) + tap(uv + dir * 0.5));
				float luma_b = brightness(b);
				float3 result = (luma_b < luma_min || luma_b > luma_max) ? a : b;
				set_color(float4(decompress(result, exposure), center.a));
			}
		]],
		},
	},
}
