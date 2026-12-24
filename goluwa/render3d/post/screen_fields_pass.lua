local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local screen_fields = import("goluwa/render3d/post/screen_fields.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local MAX = screen_fields.MAX
local TAPS = 24
local SKY_DISTANCE = 500
return RenderPass.RegisterPass{
	Name = "screen_fields",
	ShouldDraw = post_source.IsScreenFieldsActive,
	SceneColorFramebuffer = function()
		if
			render3d.IsPassEnabled("screen_fields") and
			post_source.IsScreenFieldsActive() and
			render3d.pipelines.screen_fields.framebuffers
		then
			return render3d.pipelines.screen_fields:GetFramebuffer()
		end
	end,
	Pipelines = {
		{
			Name = "screen_fields",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "sf_data",
					Block = {
						render3d.camera_block,
						{"source_tex", "int"},
						{"depth_tex", "int"},
						{"count", "int"},
						{"time", "float"},
						post_source.pre_exposure_block,
						{"shape", "vec4", MAX},
						{"look", "vec4", MAX},
						{"grade", "vec4", MAX},
						{"dim", "vec4", MAX},
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("screen_fields"))
						block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
						block.time = system.GetElapsedTime() % 1000
						local fields = screen_fields.fields
						block.count = #fields

						for i, field in ipairs(fields) do
							local slot = i - 1
							local intensity = screen_fields.GetIntensity(field)
							block.shape[slot][0] = field.position.x
							block.shape[slot][1] = field.position.y
							block.shape[slot][2] = field.position.z
							block.shape[slot][3] = screen_fields.GetRadius(field)
							block.look[slot][0] = field.Thickness
							block.look[slot][1] = field.Blur
							block.look[slot][2] = field.Ring
							block.look[slot][3] = field.Aberration
							block.grade[slot][0] = field.Darken
							block.grade[slot][1] = field.Haze
							block.grade[slot][2] = field.Zoom
							block.grade[slot][3] = intensity
							block.dim[slot][0] = field.Brightness
						end

						return block
					end,
				},
			},
			Shader = post_source.GetCompressGLSL() .. screen_reconstruct.GetWorldPosFromUVGLSL("sf_data") .. screen_reconstruct.GetWorldRayGLSL("sf_data") .. [[
			static const int TAPS = ]] .. TAPS .. [[;

			float hash21(float2 p) {
				return frac(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
			}

			float2 project(float3 world, out bool visible) {
				float4 clip = mul(float4(world, 1.0), mul(sf_data.view, sf_data.projection));
				visible = clip.w > 0.0001;
				return clip.xy / max(clip.w, 0.0001) * 0.5 + 0.5;
			}

			// what is bent in from outside of the screen is its mirror image, not the other side of the screen
			float3 sample_source(float2 uv, float2 size) {
				uv = clamp(1.0 - abs(1.0 - abs(uv)), 0.5 / size, 1.0 - 0.5 / size);
				return sample_texture(TEXTURE(sf_data.source_tex), uv).rgb;
			}

			void main() {
				if (!pass_init()) return;
				int2 size = texture_size(TEXTURE(sf_data.source_tex), 0);
				float2 uv = in_uv;
				float aspect = float(size.x) / float(size.y);
				float depth = fetch_texel(TEXTURE(sf_data.depth_tex), int2(pass_coord * float2(texture_size(TEXTURE(sf_data.depth_tex), 0)) / float2(size)), 0).r;
				float3 world = depth > 0.0 ? get_world_pos(uv, depth) : sf_data.camera_position + get_world_ray() * (]] .. SKY_DISTANCE .. [[.0 * sf_data.view_scale);
				float2 offset = float2(0.0);
				float2 blur = float2(0.0);
				float2 chroma = float2(0.0);
				float darken = 0.0;
				float brightness = 0.25;
				float jitter = hash21(pass_coord);

				for (int i = 0; i < sf_data.count; i++) {
					float4 shape = sf_data.shape[i];
					float4 look = sf_data.look[i];
					float4 grade = sf_data.grade[i];
					float intensity = grade.w;
					float thickness = max(look.x * shape.w, 0.05 * sf_data.view_scale);
					float dist = length(world - shape.xyz);
					float inside = 1.0 - smoothstep(shape.w - thickness, shape.w + thickness, dist);
					float shell_x = (dist - shape.w) / thickness;
					float shell = exp(-shell_x * shell_x);
					bool visible;
					float2 center = project(shape.xyz, visible);
					float2 delta = (uv - center) * float2(aspect, 1.0);
					float length_delta = length(delta);
					float2 outward = length_delta > 1e-5 ? delta / length_delta / float2(aspect, 1.0) : float2(0.0);

					if (!visible) outward = float2(0.0);

					blur += outward * look.y * intensity * inside / float(size.y);
					offset += outward * look.z * intensity * shell;
					offset -= (uv - center) * grade.z * intensity * inside;
					offset += float2(sin(uv.y * 70.0 + sf_data.time * 7.0) + sin(uv.y * 23.0 - sf_data.time * 4.0), cos(uv.x * 60.0 + sf_data.time * 6.0)) * grade.y * intensity * inside * 0.003;
					chroma += outward * look.w * intensity * (shell + inside * 0.3) / float(size.y);
					float field_darken = grade.x * intensity * (1.0 - inside);

					if (field_darken > darken) {
						darken = field_darken;
						brightness = sf_data.dim[i].x;
					}
				}

				float2 base = uv + offset;
				float exposure = sf_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				float3 sum = float3(0.0);

				for (int i = 0; i < TAPS; i++) {
					float t = (float(i) + jitter) / float(TAPS) - 0.5;
					float2 sample_uv = base + blur * t;
					float3 tap = float3(
						sample_source(sample_uv + chroma * 0.5, float2(size)).r,
						sample_source(sample_uv, float2(size)).g,
						sample_source(sample_uv - chroma * 0.5, float2(size)).b
					);
					sum += compress(tap, exposure);
				}

				float3 color = decompress(sum / float(TAPS), exposure);
				float luminance = dot(color, float3(0.2126, 0.7152, 0.0722));
				color = lerp(color, float3(luminance) * brightness, clamp(darken, 0.0, 1.0));
				set_color(float4(color, 1.0 - clamp(darken, 0.0, 1.0)));
			}
		]],
		},
	},
}
