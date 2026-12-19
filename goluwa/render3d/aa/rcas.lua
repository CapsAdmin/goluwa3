local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local pvars = import("goluwa/cli/pvars.lua")
local rcas = {}
pvars.StartGroup("Post", "Anti-aliasing", {store = false})
local sharpness = pvars.Setup2{
	key = "r_sharpen",
	default = 0.75,
	help = "the strength of the robust contrast adaptive sharpening (fsr's rcas) run after taa or the spatial upscaler, which wins back what upscaling and the history resampling blur. 1 is the most rcas allows, 0 is off",
}
pvars.EndGroup()

function rcas.IsEnabled()
	return sharpness:Get() > 0
end

function rcas.BuildPass(options)
	local get_source_texture = options.get_source_texture
	return {
		Name = options.name,
		ComputePass = true,
		StorageImages = {{Attachment = "color"}},
		IsEnabled = rcas.IsEnabled,
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		UniformBuffers = {
			{
				Name = "rcas_data",
				Block = {
					{"source_tex", "int"},
					{"sharpness", "float"},
					post_source.pre_exposure_block,
				},
				Write = function(self, block)
					block.source_tex = self:GetTextureIndex(get_source_texture())
					block.sharpness = sharpness:Get()
					return block
				end,
			},
		},
		Shader = post_source.GetPreExposureGLSL("rcas_data") .. [[
			float get_compress_exposure(int pre_exposure_tex) {
				return pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
			}

			static const float RCAS_LIMIT = 0.25 - 1.0 / 16.0;

			static int2 size;
			static float exposure;

			float3 load(int2 p) {
				float3 c = max(fetch_texel(TEXTURE(rcas_data.source_tex), clamp(p, int2(0), size - 1), 0).rgb * exposure, float3(0.0));
				return c / (max(c.r, max(c.g, c.b)) + 1.0);
			}

			void main() {
				if (!pass_init()) return;
				size = texture_size(TEXTURE(rcas_data.source_tex), 0);
				exposure = get_compress_exposure(rcas_data.pre_exposure_tex);
				int2 pixel = pass_pixel;
				float4 center = fetch_texel(TEXTURE(rcas_data.source_tex), pixel, 0);
				float3 b = load(pixel + int2(0, -1));
				float3 d = load(pixel + int2(-1, 0));
				float3 e = load(pixel);
				float3 f = load(pixel + int2(1, 0));
				float3 h = load(pixel + int2(0, 1));
				float b_l = b.b * 0.5 + (b.r * 0.5 + b.g);
				float d_l = d.b * 0.5 + (d.r * 0.5 + d.g);
				float e_l = e.b * 0.5 + (e.r * 0.5 + e.g);
				float f_l = f.b * 0.5 + (f.r * 0.5 + f.g);
				float h_l = h.b * 0.5 + (h.r * 0.5 + h.g);
				float noise = 0.25 * (b_l + d_l + f_l + h_l) - e_l;
				float luma_range = max(max(max(b_l, d_l), max(e_l, f_l)), h_l) - min(min(min(b_l, d_l), min(e_l, f_l)), h_l);
				noise = -0.5 * clamp(abs(noise) / max(luma_range, 1e-6), 0.0, 1.0) + 1.0;
				float3 min4 = min(min(b, d), min(f, h));
				float3 max4 = max(max(b, d), max(f, h));
				float lower_limiter = clamp(e_l / max(min(min(b_l, d_l), min(f_l, h_l)), 1e-6), 0.0, 1.0);
				float3 hit_min = min4 / max(4.0 * max4, float3(1e-6)) * lower_limiter;
				float3 hit_max = (1.0 - max4) / min(4.0 * min4 - 4.0, float3(-1e-6));
				float3 lobe_rgb = max(-hit_min, hit_max);
				float lobe = max(-RCAS_LIMIT, min(max(lobe_rgb.r, max(lobe_rgb.g, lobe_rgb.b)), 0.0)) * rcas_data.sharpness * noise;
				// a pixel brighter than all four around it overshoots, and in this compressed range a value near 1 is thousands of times the light it stood for: a small lamp turned into a flare
				float3 sharpened = clamp((lobe * (b + d + f + h) + e) / (4.0 * lobe + 1.0), min(min4, e), max(max4, e));
				set_color(float4(sharpened / max(1.0 - max(sharpened.r, max(sharpened.g, sharpened.b)), 1e-6) / exposure, center.a));
			}
		]],
	}
end

return rcas
