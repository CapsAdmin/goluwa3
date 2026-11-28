local Vec2 = import("goluwa/structs/vec2.lua")
local RenderPass = import("goluwa/render3d/render_pass.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/post_source.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
pvars.StartGroup("Post", "Anti-aliasing", {store = false, prefix = "ssaa_"})
local sample_count = pvars.Setup2{
	key = "r_ssaa_samples",
	default = 64,
	min = 1,
	max = 4096,
	help = "how many jittered frames are averaged per pixel before the image is held. the average restarts when the camera moves",
}
pvars.EndGroup()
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

local state = RenderPass.GetState(
	"ssaa",
	{
		count = 0,
		last_x = 0,
		last_y = 0,
		last_z = 0,
		last_qx = 0,
		last_qy = 0,
		last_qz = 0,
		last_qw = 0,
		last_fov = 0,
		last_width = 0,
		last_height = 0,
		weight = 1,
	}
)
return RenderPass.RegisterPass{
	Name = "ssaa",
	ShouldDraw = function()
		return render3d.IsAntiAliasingEnabled("ssaa")
	end,
	SceneColorFramebuffer = function()
		return render3d.IsAntiAliasingEnabled("ssaa") and
			render3d.pipelines.ssaa:GetFramebuffer(system.GetFrameNumber() % 2 + 1) or
			nil
	end,
	Pipelines = {
		{
			Name = "ssaa",
			Resolution = "internal",
			LazyFramebuffers = true,
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			FramebufferCount = 2,
			PreRender = function()
				if not render3d.IsAntiAliasingEnabled("ssaa") then
					state.count = 0
					return
				end

				local camera = render3d.GetMainCamera()
				local pos = camera:GetPosition()
				local rot = camera:GetRotation()
				local size = render.GetRenderImageSize()

				if
					pos.x ~= state.last_x or
					pos.y ~= state.last_y or
					pos.z ~= state.last_z or
					rot.x ~= state.last_qx or
					rot.y ~= state.last_qy or
					rot.z ~= state.last_qz or
					rot.w ~= state.last_qw or
					camera:GetFOV() ~= state.last_fov or
					size.x ~= state.last_width or
					size.y ~= state.last_height
				then
					state.count = 0
				end

				state.last_x, state.last_y, state.last_z = pos.x, pos.y, pos.z
				state.last_qx, state.last_qy, state.last_qz, state.last_qw = rot.x, rot.y, rot.z, rot.w
				state.last_fov = camera:GetFOV()
				state.last_width, state.last_height = size.x, size.y
				state.count = state.count + 1

				if state.count > sample_count:Get() then
					state.weight = 0
					state.count = state.count - 1
					return
				end

				state.weight = 1 / state.count
				local input = render3d.GetRenderSize()
				local viewport = camera:GetViewport()
				camera:SetJitter(
					Vec2(
						(halton(state.count, 2) - 0.5) * viewport.w / input.x,
						(halton(state.count, 3) - 0.5) * viewport.h / input.y
					)
				)
			end,
			Fragment = {
				UniformBuffers = {
					{
						Name = "ssaa_data",
						Block = {
							{"source_tex", "int"},
							{"history_tex", "int"},
							{"weight", "float"},
							post_source.pre_exposure_block,
						},
						Write = function(self, block)
							local frame = system.GetFrameNumber()
							block.source_tex = self:GetTextureIndex(post_source.GetRawSceneSourceTexture())
							block.history_tex = self:GetTextureIndex(render3d.pipelines.ssaa:GetFramebuffer((frame + 1) % 2 + 1):GetAttachment("color"))
							block.weight = state.weight
							post_source.WritePreExposureBlock(self, block)
							return block
						end,
					},
				},
				Shader = [[
]] .. post_source.GetCompressGLSL() .. post_source.GetPreExposureGLSL("ssaa_data") .. [[

			void main() {
				ivec2 pixel = ivec2(gl_FragCoord.xy);
				vec4 current = texelFetch(TEXTURE(ssaa_data.source_tex), pixel, 0);
				vec3 history = texelFetch(TEXTURE(ssaa_data.history_tex), pixel, 0).rgb;

				if (ssaa_data.weight >= 1.0) {
					set_color(current);
					return;
				}

				float exposure = ssaa_data.pre_exposure_tex != -1 ? ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
				history *= get_pre_exposure() / get_previous_pre_exposure();
				vec3 result = mix(compress(history, exposure), compress(current.rgb, exposure), ssaa_data.weight);
				set_color(vec4(decompress(result, exposure), current.a));
			}
		]],
			},
			CullMode = "none",
			DepthTest = false,
			DepthWrite = false,
		},
	},
}
