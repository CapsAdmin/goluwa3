local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local pvars = import("goluwa/cli/pvars.lua")
local MAX_SEARCH = 32
pvars.StartGroup("Post", "Anti-aliasing", {store = false, prefix = "edge_aa_"})
local threshold = pvars.Setup2{
	key = "r_edge_aa_threshold",
	default = 0.08,
	min = 0.01,
	max = 0.5,
	help = "how much brighter, as perceived, a neighbouring pixel has to be to count as an edge. lower smooths fainter edges and costs detail",
}
pvars.EndGroup()

local function is_enabled()
	return render3d.IsAntiAliasingEnabled("edge_aa") or
		render3d.IsAntiAliasingEnabled("edge_aa_t")
end

local function get_edges_texture(self)
	return self:GetTextureIndex(render3d.pipelines.edge_aa_edges:GetFramebuffer():GetAttachment("color"))
end

return RenderPass.RegisterPass{
	Name = "edge_aa",
	ShouldDraw = is_enabled,
	SceneColorFramebuffer = function()
		if
			not render3d.IsAntiAliasingEnabled("edge_aa") and
			not render3d.IsAntiAliasingEnabled("edge_aa_t")
		then
			return nil
		end

		return render3d.pipelines.edge_aa:GetFramebuffer(system.GetFrameNumber() % 2 + 1)
	end,
	Pipelines = {
		{
			Name = "edge_aa_edges",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "edge_data",
					Block = {
						{"source_tex", "int"},
						{"threshold", "float"},
						post_source.pre_exposure_block,
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(post_source.GetRawSceneSourceTexture())
						block.threshold = threshold:Get()
						return block
					end,
				},
			},
			Shader = [[
]] .. post_source.GetCompressGLSL() .. post_source.GetPreExposureGLSL("edge_data") .. [[

			static int2 size;
			static float exposure;

			float get_brightness(int2 p) {
				p = clamp(p, int2(0), size - 1);
				return sqrt(max(compress(fetch_texel(TEXTURE(edge_data.source_tex), p, 0).rgb, exposure).x, 0.0));
			}

			void main() {
				if (!pass_init()) return;
				size = texture_size(TEXTURE(edge_data.source_tex), 0);
				int2 pixel = pass_pixel;
				exposure = edge_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;

				float c = get_brightness(pixel);
				float l = get_brightness(pixel + int2(-1, 0));
				float t = get_brightness(pixel + int2(0, -1));
				float r = get_brightness(pixel + int2(1, 0));
				float b = get_brightness(pixel + int2(0, 1));
				float2 delta = abs(float2(c - l, c - t));
				float2 edges = step(float2(edge_data.threshold), delta);

				if (dot(edges, float2(1.0)) == 0.0) {
					set_color(float4(0.0));
					return;
				}

				float ll = get_brightness(pixel + int2(-2, 0));
				float tt = get_brightness(pixel + int2(0, -2));
				float max_delta = max(max(delta.x, delta.y), max(max(abs(c - r), abs(c - b)), max(abs(l - ll), abs(t - tt))));
				edges *= step(max_delta, 2.0 * delta);
				set_color(float4(edges, 0.0, 0.0));
			}
		]],
		},
		{
			Name = "edge_aa_weights",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "weights_data",
					Block = {
						{"edges_tex", "int"},
					},
					Write = function(self, block)
						block.edges_tex = get_edges_texture(self)
						return block
					end,
				},
			},
			Shader = [[
			static const int MAX_SEARCH = ]] .. MAX_SEARCH .. [[;
			static int2 size;

			float2 get_edges(int2 q) {
				if (any((q < int2(0))) || any((q >= size))) return float2(0.0);

				return fetch_texel(TEXTURE(weights_data.edges_tex), q, 0).rg;
			}

			float2 split_area(float h0, float h1) {
				if (h0 >= 0.0 && h1 >= 0.0) return float2(0.5 * (h0 + h1), 0.0);

				if (h0 <= 0.0 && h1 <= 0.0) return float2(0.0, -0.5 * (h0 + h1));

				float hp = max(h0, h1);
				float hn = -min(h0, h1);
				return float2(hp * hp, hn * hn) * 0.5 / (hp + hn);
			}

			float line_height(float x, float len, int left, int right) {
				float start = -0.5 * float(left);
				float finish = -0.5 * float(right);

				if (left == 0) return finish * x / len;

				if (right == 0) return start * (1.0 - x / len);

				if (left == right) return start * abs(1.0 - 2.0 * x / len);

				return start * (1.0 - 2.0 * x / len);
			}

			float2 line_weights(int2 p, bool horizontal) {
				int2 along = horizontal ? int2(1, 0) : int2(0, 1);
				int2 negative = horizontal ? int2(0, -1) : int2(-1, 0);
				int line_channel = horizontal ? 1 : 0;
				int cross_channel = horizontal ? 0 : 1;
				int behind = MAX_SEARCH;
				int ahead = MAX_SEARCH;
				int left = 0;
				int right = 0;

				for (int k = 0; k < MAX_SEARCH; k++) {
					int2 q = p - along * k;
					float turns_negative = get_edges(q + negative)[cross_channel];
					float turns_positive = get_edges(q)[cross_channel];

					if (turns_negative > 0.0 || turns_positive > 0.0) {
						behind = k;
						left = turns_negative > 0.0 ? (turns_positive > 0.0 ? 0 : -1) : 1;
						break;
					}

					if (get_edges(q - along)[line_channel] == 0.0) {
						behind = k;
						break;
					}
				}

				for (int k = 0; k < MAX_SEARCH; k++) {
					int2 q = p + along * (k + 1);
					float turns_negative = get_edges(q + negative)[cross_channel];
					float turns_positive = get_edges(q)[cross_channel];

					if (turns_negative > 0.0 || turns_positive > 0.0) {
						ahead = k;
						right = turns_negative > 0.0 ? (turns_positive > 0.0 ? 0 : -1) : 1;
						break;
					}

					if (get_edges(q)[line_channel] == 0.0) {
						ahead = k;
						break;
					}
				}

				if (left == 0 && right == 0) return float2(0.0);

				float len = float(behind + ahead + 1);
				float x0 = float(behind);
				float x1 = x0 + 1.0;
				float2 area;

				if (left == right && x0 < 0.5 * len && x1 > 0.5 * len) {
					float middle = 0.5 * len;
					area = (middle - x0) * split_area(line_height(x0, len, left, right), 0.0) + (x1 - middle) * split_area(0.0, line_height(x1, len, left, right));
				} else {
					area = split_area(line_height(x0, len, left, right), line_height(x1, len, left, right));
				}

				return float2(area.y, area.x);
			}

			void main() {
				if (!pass_init()) return;
				size = texture_size(TEXTURE(weights_data.edges_tex), 0);
				int2 pixel = pass_pixel;
				float2 edges = get_edges(pixel);
				float4 weights = float4(0.0);

				if (edges.y > 0.0) weights.xy = line_weights(pixel, true);

				if (edges.x > 0.0) weights.zw = line_weights(pixel, false);

				set_color(weights);
			}
		]],
		},
		{
			Name = "edge_aa",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			FramebufferCount = 2,
			UniformBuffers = {
				{
					Name = "blend_data",
					Block = {
						{"source_tex", "int"},
						{"weights_tex", "int"},
						post_source.pre_exposure_block,
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(post_source.GetRawSceneSourceTexture())
						block.weights_tex = self:GetTextureIndex(render3d.pipelines.edge_aa_weights:GetFramebuffer():GetAttachment("color"))
						return block
					end,
				},
			},
			Shader = [[
]] .. post_source.GetCompressGLSL() .. post_source.GetPreExposureGLSL("blend_data") .. [[

			static int2 size;

			float4 get_weights(int2 q) {
				if (any((q < int2(0))) || any((q >= size))) return float4(0.0);

				return fetch_texel(TEXTURE(blend_data.weights_tex), q, 0);
			}

			void main() {
				if (!pass_init()) return;
				size = texture_size(TEXTURE(blend_data.source_tex), 0);
				int2 pixel = pass_pixel;
				float4 center = fetch_texel(TEXTURE(blend_data.source_tex), pixel, 0);
				float4 own = get_weights(pixel);
				float up = own.x;
				float left = own.z;
				float down = get_weights(pixel + int2(0, 1)).y;
				float right = get_weights(pixel + int2(1, 0)).w;

				if (up + down >= left + right) {
					left = 0.0;
					right = 0.0;
				} else {
					up = 0.0;
					down = 0.0;
				}

				float total = up + down + left + right;

				if (total < 1e-4) {
					set_color(center);
					return;
				}

				float exposure = blend_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				float3 mixed = compress(center.rgb, exposure) * (1.0 - min(total, 1.0));
				float scale = 1.0 / max(total, 1.0);
				mixed += compress(fetch_texel(TEXTURE(blend_data.source_tex), clamp(pixel + int2(0, -1), int2(0), size - 1), 0).rgb, exposure) * up * scale;
				mixed += compress(fetch_texel(TEXTURE(blend_data.source_tex), clamp(pixel + int2(0, 1), int2(0), size - 1), 0).rgb, exposure) * down * scale;
				mixed += compress(fetch_texel(TEXTURE(blend_data.source_tex), clamp(pixel + int2(-1, 0), int2(0), size - 1), 0).rgb, exposure) * left * scale;
				mixed += compress(fetch_texel(TEXTURE(blend_data.source_tex), clamp(pixel + int2(1, 0), int2(0), size - 1), 0).rgb, exposure) * right * scale;
				set_color(float4(decompress(mixed, exposure), center.a));
			}
		]],
		},
	},
}
