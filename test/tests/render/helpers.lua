local render = import("goluwa/render/render.lua")
local EasyPipelineGraphics = import("goluwa/render/easy_pipeline_graphics.lua")
local module = {}

function module.CreatePipeline(extra)
	local config = {
		shader_stages = {
			{
				type = "vertex",
				code = [[
					void main() {
						float2 uv = float2((vertex_id << 1) & 2, vertex_id & 2);
						clip_position = float4(uv * 2.0 - 1.0, 0.0, 1.0);
					}
				]],
			},
			{
				type = "fragment",
				code = [[
					[vk::location(0)] out float4 out_color;
					void main() {
						out_color = float4(1.0, 1.0, 1.0, 1.0);
					}
				]],
			},
		},
	}

	for key, value in pairs(extra or {}) do
		config[key] = value
	end

	return render.CreateGraphicsPipeline(config)
end

function module.CreateEasyPipeline(extra)
	local config = {
		Fragment = {
			Shader = [[
				void main() {
					out_color = float4(1.0, 1.0, 1.0, 1.0);
				}
			]],
		},
	}

	for key, value in pairs(extra or {}) do
		config[key] = value
	end

	local pipeline = EasyPipelineGraphics.New(config)
	pipeline:Wait()
	return pipeline
end

return module
