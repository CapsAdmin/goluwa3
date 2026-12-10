local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local pvars = import("goluwa/cli/pvars.lua")
local TAPS = 10
local EXTENT_MM = 24
local MIN_EXTENT_PIXELS = 0.5
pvars.StartGroup("Post", "Subsurface scattering", {store = false, prefix = "subsurface_"})
local width = pvars.Setup2{
	key = "r_subsurface_width",
	friendly = "width",
	default = 1,
	help = "scales how far light travels under the skin, 1 is human skin (the profile is in millimeters)",
}
pvars.EndGroup()
local DIRECTIONS = {horizontal = "int2(1, 0)", vertical = "int2(0, 1)"}

local function get_shader(direction, combine)
	return compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("sss_data") .. [[

		static const int TAPS = ]] .. TAPS .. [[;
		static const float EXTENT_MM = ]] .. EXTENT_MM .. [[.0;
		static const float MIN_ALBEDO = ]] .. string.format("%.3f", render3d.SUBSURFACE_MIN_ALBEDO) .. [[;
		float3 profile(float distance_mm, float3 scatter_mm) {
			float3 x = abs(distance_mm) / max(scatter_mm, float3(0.02));
			return exp(-x) + exp(-x / 3.0);
		}

		float get_view_depth(float depth) {
			mat4 inv_projection = sss_data.inv_projection;
			return -(inv_projection[2][2] * depth + inv_projection[3][2]) / (inv_projection[2][3] * depth + inv_projection[3][3]);
		}

		void main() {
			int2 pos = get_screen_pos();
			int2 size = textureSize(TEXTURE(sss_data.source_tex), 0);

			if (!is_screen_pos_in_bounds(pos, size)) return;

			float4 center = texelFetch(TEXTURE(sss_data.source_tex), pos, 0);
			]] .. (
			combine and
			[[
			float4 original = texelFetch(TEXTURE(sss_data.diffuse_tex), pos, 0);
			if (original.a <= 0.0) return;
			]] or
			[[
			if (center.a <= 0.0) {
				imageStore(out_color, pos, float4(0.0));
				return;
			}
			]]
		) .. [[

			float center_depth = gbuffer_depth(pos);
			float view_depth = get_view_depth(center_depth);
			float pixels_per_meter = sss_data.projection[0][0] * 0.5 * float(size.x) / view_depth;
			float3 tint = gbuffer_subsurface_tint(pos);
			float width = sss_data.width * gbuffer_subsurface_radius(pos);
			float extent_pixels = EXTENT_MM * 0.001 * width * pixels_per_meter;
			float3 result = center.rgb;

			if (extent_pixels >= ]] .. MIN_EXTENT_PIXELS .. [[) {
				float3 sum = float3(0.0);
				float3 total = float3(0.0);

				float jitter = frac(52.9829189 * frac(dot(float2(pos), float2(0.06711056, 0.00583715))) + sss_data.noise_phase * 0.618034 + ]] .. (
			combine and
			"0.37" or
			"0.0"
		) .. [[) - 0.5;

				for (int k = -TAPS; k <= TAPS; k++) {
					float steps = k == 0 ? 0.0 : max(float(abs(k)) + jitter, 0.0);
					float t = sign(float(k)) * steps * steps / float(TAPS * TAPS);
										float spacing = max(2.0 * steps, 0.5) / float(TAPS * TAPS);
					float offset = t * extent_pixels;
					float base = floor(offset);
					float allowed = 0.004 + 1.5 * abs(t) * EXTENT_MM * 0.001 * width;
					float3 weight = profile(t * EXTENT_MM, tint) * spacing;

					// the tap sits between two pixels: each is read with its own depth test, so the blend never reaches across an edge
					for (int side = 0; side < 2; side++) {
						float share = side == 0 ? base + 1.0 - offset : offset - base;

						if (share <= 0.0) continue;

						int2 p = pos + ]] .. DIRECTIONS[direction] .. [[ * (int(base) + side);

						if (any((p < int2(0))) || any((p >= size))) continue;

						float4 tap = texelFetch(TEXTURE(sss_data.source_tex), p, 0);

						if (tap.a <= 0.0 || abs(get_view_depth(gbuffer_depth(p)) - view_depth) >= allowed) continue;

						sum += tap.rgb * weight * share;
						total += weight * share;
					}
				}

				result = total.r > 0.0 ? sum / max(total, float3(1e-6)) : center.rgb;
			}

			]] .. (
			combine and
			[[
			float3 albedo = max(gbuffer_albedo(pos), float3(MIN_ALBEDO));
			float4 color = imageLoad(scene_color, pos);
			color.rgb = max(color.rgb + original.a * (result - original.rgb) * albedo, float3(0.0));
			imageStore(scene_color, pos, color);
			]] or
			[[
			imageStore(out_color, pos, float4(result, center.a));
			]]
		) .. [[
		}
	]]
end

local function get_block(source_texture_getter, combine)
	return {
		Name = "sss_data",
		Block = {
			render3d.camera_block,
			gbuffer_layout.block,
			{"source_tex", "int"},
			{"diffuse_tex", "int"},
			{"width", "float"},
		},
		Write = function(self, block)
			block.source_tex = self:GetTextureIndex(source_texture_getter())
			block.diffuse_tex = self:GetTextureIndex(render3d.pipelines.lighting:GetFramebuffer(1):GetAttachment("subsurface_diffuse"))
			block.width = width:Get()
			return block
		end,
	}
end

return RenderPass.RegisterPass{
	Name = "subsurface",
	Group = "subsurface",
	Requires = {"lighting"},
	After = {"lighting"},
	Pipelines = {
		{
			Name = "subsurface_blur",
			ComputePass = true,
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			FramebufferCount = 1,
			StorageImages = {
				{
					Name = "out_color",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "color",
					DstStage = "compute",
				},
			},
			UniformBuffers = {
				get_block(function()
					return render3d.pipelines.lighting:GetFramebuffer(1):GetAttachment("subsurface_diffuse")
				end),
			},
			Shader = get_shader("horizontal", false),
		},
		{
			Name = "subsurface",
			ComputePass = true,
			ColorFormat = {{"r8_unorm", {"unused", "r"}}},
			FramebufferCount = 1,
			StorageImages = {
				{
					Name = "scene_color",
					Format = "rgba16f",
					DstStage = "fragment",
					GetTexture = function()
						return render3d.pipelines.lighting:GetFramebuffer(1):GetAttachment("color")
					end,
				},
			},
			UniformBuffers = {
				get_block(function()
					return render3d.pipelines.subsurface_blur:GetFramebuffer(1):GetAttachment("color")
				end),
			},
			Shader = get_shader("vertical", true),
		},
	},
}
