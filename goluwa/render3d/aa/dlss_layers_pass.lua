local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
return RenderPass.RegisterPass{
	Name = "dlss_layers",
	Group = "anti aliasing",
	Pipelines = {
		{
			Name = "dlss_layers",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			Resolution = "internal",
			IsEnabled = function()
				return render3d.IsAntiAliasingEnabled("dlss_rr")
			end,
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba", post_source.PRE_EXPOSURE_HEADROOM}}},
			FramebufferCount = 1,
			UniformBuffers = {
				{
					Name = "layers_data",
					Block = {{"source_tex", "int"}},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("dlss_layers"))
						return block
					end,
				},
			},
			Shader = [[
			void main() {
				if (!pass_init()) return;
				set_color(fetch_texel(TEXTURE(layers_data.source_tex), pass_pixel, 0));
			}
		]],
		},
	},
}
