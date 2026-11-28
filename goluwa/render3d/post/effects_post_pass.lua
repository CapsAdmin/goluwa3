local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/gbuffer_layout.lua")
local translucent_extras = import("goluwa/render3d/translucent/translucent_extras.lua")
local passes = {
	{
		Name = "effects_post_layer",
		Resolution = "internal",
		LazyFramebuffers = true,
		IsEnabled = translucent_extras.IsPostActive,
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		DepthFormat = gbuffer_layout.DEPTH_FORMAT,
		ReadOnlyDepth = gbuffer_layout.GetDepthTexture,
		ClearColors = {{0, 0, 0, 0}},
		OnDraw = function(self, cmd)
			translucent_extras.DrawPost(cmd)
		end,
		Fragment = {Shader = "void main() { set_color(vec4(0.0)); }"},
		CullMode = "none",
		DepthTest = false,
		DepthWrite = false,
	},
}

for _, extra in ipairs(translucent_extras.post_list) do
	for _, pass in ipairs(extra.BuildPostPasses()) do
		table.insert(passes, pass)
	end
end

table.insert(
	passes,
	{
		Name = "effects_post",
		LazyFramebuffers = true,
		IsEnabled = translucent_extras.IsPostActive,
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		Fragment = {
			UniformBuffers = {
				{
					Name = "effects_post_data",
					Block = {
						{"source_tex", "int"},
						{"layer_tex", "int"},
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(render3d.GetSceneColor("effects_post"))
						block.layer_tex = self:GetTextureIndex(post_source.GetEffectLayerTexture())
						return block
					end,
				},
			},
			Shader = [[
				void main() {
					ivec2 pixel = ivec2(gl_FragCoord.xy);
					vec4 scene = texelFetch(TEXTURE(effects_post_data.source_tex), pixel, 0);
					vec4 layer = textureLod(TEXTURE(effects_post_data.layer_tex), gl_FragCoord.xy / vec2(textureSize(TEXTURE(effects_post_data.source_tex), 0)), 0.0);
					set_color(vec4(scene.rgb * (1.0 - min(layer.a, 1.0)) + layer.rgb, scene.a));
				}
			]],
		},
		CullMode = "none",
		DepthTest = false,
		DepthWrite = false,
	}
)
return RenderPass.RegisterPass{
	Name = "effects_post",
	SceneColorFramebuffer = function()
		return post_source.IsEffectLayerActive() and
			render3d.pipelines.effects_post:GetFramebuffer() or
			nil
	end,
	Pipelines = passes,
}
