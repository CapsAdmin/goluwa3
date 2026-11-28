local EasyPipeline = import("goluwa/render/easy_pipeline.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local render3d = import("goluwa/render3d/render3d.lua")
import("goluwa/render3d/post/blit_pass.lua")
local view_resolve = {}
local pipeline
local source_texture
local source_ratio
local source_exposure

local function get_pipeline()
	if pipeline then return pipeline end

	pipeline = EasyPipeline.New{
		Name = "view_resolve",
		DontCreateFramebuffers = true,
		ColorFormat = {{"r8g8b8a8_srgb", {"color", "rgba"}}},
		RasterizationSamples = "1",
		Blend = false,
		CullMode = "none",
		DepthTest = false,
		DepthWrite = false,
		OnPreDraw = function(self)
			self:GetTextureIndex(source_texture)
		end,
		Fragment = {
			PushConstants = {
				{
					Name = "view_resolve_data",
					Block = {
						{"source_tex", "int"},
						{"ratio", "int"},
						{"exposure", "float"},
						{"tonemapper", "int"},
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(source_texture)
						block.ratio = source_ratio
						block.exposure = source_exposure
						block.tonemapper = render3d.GetTonemapperIndex()
						return block
					end,
				},
			},
			CustomDeclarations = compute_helpers.GetColorHelpersGLSL(),
			Shader = [[
				void main() {
					ivec2 base = ivec2(gl_FragCoord.xy) * view_resolve_data.ratio;
					vec4 sum = vec4(0.0);

					for (int y = 0; y < view_resolve_data.ratio; y++) {
						for (int x = 0; x < view_resolve_data.ratio; x++) {
							vec4 scene = texelFetch(TEXTURE(view_resolve_data.source_tex), base + ivec2(x, y), 0);
							vec3 color = clamp(tonemap(scene.rgb * view_resolve_data.exposure, view_resolve_data.tonemapper), 0.0, 1.0);
							sum += vec4(color * scene.a, scene.a);
						}
					}

					sum /= float(view_resolve_data.ratio * view_resolve_data.ratio);
					set_color(sum.a > 0.0 ? vec4(sum.rgb / sum.a, sum.a) : vec4(0.0));
				}
			]],
		},
	}
	return pipeline
end

function view_resolve.Draw(cmd, framebuffer, texture, ratio, exposure)
	source_texture = texture
	source_ratio = ratio
	source_exposure = exposure
	get_pipeline():Draw(cmd, framebuffer)
	source_texture = nil
end

return view_resolve
