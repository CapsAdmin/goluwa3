local T = import("test/environment.lua")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")

T.Test3D("Graphics render multiple outputs", function()
	local width, height = 512, 512
	local tex1 = Texture.New{
		width = width,
		height = height,
		format = "r8g8b8a8_unorm",
		image = {usage = {"color_attachment", "sampled", "transfer_src"}},
	}
	local tex2 = Texture.New{
		width = width,
		height = height,
		format = "r8g8b8a8_unorm",
		image = {usage = {"color_attachment", "sampled", "transfer_src"}},
	}
	local tex3 = Texture.New{
		width = width,
		height = height,
		format = "r8g8b8a8_unorm",
		image = {usage = {"color_attachment", "sampled", "transfer_src"}},
	}
	local pipeline = render.CreateGraphicsPipeline{
		ColorFormat = {"r8g8b8a8_unorm", "r8g8b8a8_unorm", "r8g8b8a8_unorm"},
		shader_stages = {
			{
				type = "vertex",
				code = [[
					import glsl;
					void main() {
						float2 uv = float2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
						gl_Position = float4(uv * 2.0 - 1.0, 0.0, 1.0);
					}
				]],
			},
			{
				type = "fragment",
				code = [[
					import glsl;
					layout(location = 0) out float4 out1;
					layout(location = 1) out float4 out2;
					layout(location = 2) out float4 out3;
					void main() {
						out1 = float4(1.0, 0.0, 0.0, 1.0);
						out2 = float4(0.0, 1.0, 0.0, 1.0);
						out3 = float4(0.0, 0.0, 1.0, 1.0);
					}
				]],
			},
		},
		CullMode = "none",
		Blend = false,
		ColorWriteMask = "rgba",
		ColorBlend = {
			attachments = {
				{},
				{blend = false, color_write_mask = "rgba"},
				{blend = false, color_write_mask = "rgba"},
			},
		},
	}
	render.BeginFrame()
	local cmd = render.GetCommandBuffer()
	cmd:EndRendering()
	cmd:PipelineBarrier{
		srcStage = "top_of_pipe",
		dstStage = "color_attachment_output",
		imageBarriers = {
			{image = tex1:GetImage(), newLayout = "color_attachment_optimal"},
			{image = tex2:GetImage(), newLayout = "color_attachment_optimal"},
			{image = tex3:GetImage(), newLayout = "color_attachment_optimal"},
		},
	}
	cmd:BeginRendering{
		w = width,
		h = height,
		color_attachments = {
			{color_image_view = tex1:GetView(), clear_color = {0, 0, 0, 0}},
			{color_image_view = tex2:GetView(), clear_color = {0, 0, 0, 0}},
			{color_image_view = tex3:GetView(), clear_color = {0, 0, 0, 0}},
		},
	}
	cmd:SetViewport(0, 0, width, height, 0, 1)
	cmd:SetScissor(0, 0, width, height)
	pipeline:Bind(cmd, render.GetCurrentFrame())
	cmd:Draw(3, 1, 0, 0)
	cmd:EndRendering()
	cmd:PipelineBarrier{
		srcStage = "color_attachment_output",
		dstStage = "transfer",
		imageBarriers = {
			{
				image = tex1:GetImage(),
				srcAccessMask = "color_attachment_write",
				dstAccessMask = "transfer_read",
				oldLayout = "color_attachment_optimal",
				newLayout = "transfer_src_optimal",
			},
			{
				image = tex2:GetImage(),
				srcAccessMask = "color_attachment_write",
				dstAccessMask = "transfer_read",
				oldLayout = "color_attachment_optimal",
				newLayout = "transfer_src_optimal",
			},
			{
				image = tex3:GetImage(),
				srcAccessMask = "color_attachment_write",
				dstAccessMask = "transfer_read",
				oldLayout = "color_attachment_optimal",
				newLayout = "transfer_src_optimal",
			},
		},
	}
	render.EndFrame()
	T.AssertTexturePixel{tex = tex1, pos = {width / 2, height / 2}, color = {1, 0, 0, 1}}
	T.AssertTexturePixel{tex = tex2, pos = {width / 2, height / 2}, color = {0, 1, 0, 1}}
	T.AssertTexturePixel{tex = tex3, pos = {width / 2, height / 2}, color = {0, 0, 1, 1}}
end)

T.Test3D("Graphics render a release requested while a frame records waits for that frame", function()
	local device = render.GetDevice()
	local released = false
	render.BeginFrame()

	device:DeferRelease(function()
		released = true
	end)

	device:WaitIdle()
	T(released)["=="](false)
	render.EndFrame()
	device:WaitIdle()
	T(released)["=="](true)
end)
