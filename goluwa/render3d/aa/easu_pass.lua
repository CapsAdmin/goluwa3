local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local rcas = import("goluwa/render3d/aa/rcas.lua")

local function is_enabled()
	return not render3d.IsJitteredAntiAliasingEnabled() and render3d.IsUpscaling()
end

return RenderPass.RegisterPass{
	Name = "easu",
	ShouldDraw = is_enabled,
	SceneColorFramebuffer = function()
		if not render3d.pipelines.easu.is_enabled() then return nil end

		if render3d.pipelines.easu_sharpen.is_enabled() then
			return render3d.pipelines.easu_sharpen:GetFramebuffer()
		end

		return render3d.pipelines.easu:GetFramebuffer()
	end,
	Pipelines = {
		{
			Name = "easu",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "easu_data",
					Block = {
						{"source_tex", "int"},
						{"output_size", "vec2"},
						post_source.pre_exposure_block,
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("easu"))
						local size = render.GetRenderImageSize()
						block.output_size[0] = size.x
						block.output_size[1] = size.y
						return block
					end,
				},
			},
			Shader = post_source.GetPreExposureGLSL("easu_data") .. [[
			static int2 input_size;
			static float exposure;

			float3 load(int2 p) {
				float3 c = max(fetch_texel(TEXTURE(easu_data.source_tex), clamp(p, int2(0), input_size - 1), 0).rgb * exposure, float3(0.0));
				return c / (max(c.r, max(c.g, c.b)) + 1.0);
			}

			float luma(float3 c) {
				return c.b * 0.5 + (c.r * 0.5 + c.g);
			}

			void accumulate_direction(inout float2 dir, inout float len, float w, float a, float b, float c, float d, float e) {
				float dc = d - c;
				float cb = c - b;
				float length_x = clamp(abs(d - b) / max(max(abs(dc), abs(cb)), 1e-8), 0.0, 1.0);
				dir.x += (d - b) * w;
				len += length_x * length_x * w;
				float ec = e - c;
				float ca = c - a;
				float length_y = clamp(abs(e - a) / max(max(abs(ec), abs(ca)), 1e-8), 0.0, 1.0);
				dir.y += (e - a) * w;
				len += length_y * length_y * w;
			}

			void tap(inout float3 color, inout float weight, float2 offset, float2 dir, float2 len, float lobe, float clip, float3 c) {
				float2 v = float2(offset.x * dir.x + offset.y * dir.y, offset.x * -dir.y + offset.y * dir.x) * len;
				float d2 = min(dot(v, v), clip);
				float wb = 2.0 / 5.0 * d2 - 1.0;
				float wa = lobe * d2 - 1.0;
				wb *= wb;
				wa *= wa;
				wb = 25.0 / 16.0 * wb - (25.0 / 16.0 - 1.0);
				float w = wb * wa;
				color += c * w;
				weight += w;
			}

			void main() {
				if (!pass_init()) return;
				input_size = texture_size(TEXTURE(easu_data.source_tex), 0);
				exposure = easu_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				int2 pixel = pass_pixel;
				float2 pp = (float2(pixel) + 0.5) * float2(input_size) / easu_data.output_size - 0.5;
				float2 fp = floor(pp);
				pp -= fp;
				int2 o = int2(fp);
				float3 b = load(o + int2(0, -1));
				float3 c = load(o + int2(1, -1));
				float3 e = load(o + int2(-1, 0));
				float3 f = load(o);
				float3 g = load(o + int2(1, 0));
				float3 h = load(o + int2(2, 0));
				float3 i = load(o + int2(-1, 1));
				float3 j = load(o + int2(0, 1));
				float3 k = load(o + int2(1, 1));
				float3 l = load(o + int2(2, 1));
				float3 n = load(o + int2(0, 2));
				float3 oo = load(o + int2(1, 2));
				float bl = luma(b), cl = luma(c), el = luma(e), fl = luma(f), gl = luma(g), hl = luma(h);
				float il = luma(i), jl = luma(j), kl = luma(k), ll = luma(l), nl = luma(n), ol = luma(oo);
				float2 dir = float2(0.0);
				float len = 0.0;
				accumulate_direction(dir, len, (1.0 - pp.x) * (1.0 - pp.y), bl, el, fl, gl, jl);
				accumulate_direction(dir, len, pp.x * (1.0 - pp.y), cl, fl, gl, hl, kl);
				accumulate_direction(dir, len, (1.0 - pp.x) * pp.y, fl, il, jl, kl, nl);
				accumulate_direction(dir, len, pp.x * pp.y, gl, jl, kl, ll, ol);
				float dir_r = dot(dir, dir);
				bool zero = dir_r < 1.0 / 32768.0;
				dir_r = zero ? 1.0 : rsqrt(dir_r);
				dir.x = zero ? 1.0 : dir.x;
				dir *= dir_r;
				len = len * 0.5;
				len *= len;
				float stretch = dot(dir, dir) / max(abs(dir.x), abs(dir.y));
				float2 len2 = float2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);
				float lobe = 0.5 + ((1.0 / 4.0 - 0.04) - 0.5) * len;
				float clip = 1.0 / lobe;
				float3 min4 = min(min(f, g), min(j, k));
				float3 max4 = max(max(f, g), max(j, k));
				float3 color = float3(0.0);
				float weight = 0.0;
				tap(color, weight, float2(0.0, -1.0) - pp, dir, len2, lobe, clip, b);
				tap(color, weight, float2(1.0, -1.0) - pp, dir, len2, lobe, clip, c);
				tap(color, weight, float2(-1.0, 1.0) - pp, dir, len2, lobe, clip, i);
				tap(color, weight, float2(0.0, 1.0) - pp, dir, len2, lobe, clip, j);
				tap(color, weight, float2(0.0, 0.0) - pp, dir, len2, lobe, clip, f);
				tap(color, weight, float2(-1.0, 0.0) - pp, dir, len2, lobe, clip, e);
				tap(color, weight, float2(1.0, 1.0) - pp, dir, len2, lobe, clip, k);
				tap(color, weight, float2(2.0, 1.0) - pp, dir, len2, lobe, clip, l);
				tap(color, weight, float2(2.0, 0.0) - pp, dir, len2, lobe, clip, h);
				tap(color, weight, float2(1.0, 0.0) - pp, dir, len2, lobe, clip, g);
				tap(color, weight, float2(1.0, 2.0) - pp, dir, len2, lobe, clip, oo);
				tap(color, weight, float2(0.0, 2.0) - pp, dir, len2, lobe, clip, n);
				float3 result = min(max4, max(min4, color / weight));
				float alpha = fetch_texel(TEXTURE(easu_data.source_tex), clamp(o + int2(round(pp)), int2(0), input_size - 1), 0).a;
				set_color(float4(result / max(1.0 - max(result.r, max(result.g, result.b)), 1e-6) / exposure, alpha));
			}
		]],
		},
		rcas.BuildPass{
			name = "easu_sharpen",
			get_source_texture = function()
				return render3d.pipelines.easu:GetFramebuffer():GetAttachment("color")
			end,
		},
	},
}
