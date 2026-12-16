local ffi = require("ffi")
local T = import("test/environment.lua")
local test_render = import("test/test_render.lua")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
test_render.Init()

local function create_pipeline(name)
	local pipeline = EasyPipelineCompute.New{
		Name = name,
		DescriptorSetCount = 1,
		LocalSize = {x = 1, y = 1, z = 1},
		StorageBuffers = {{binding_index = 0}},
		CustomDeclarations = [[
			[vk::binding(0, 0)] RWStructuredBuffer<float, Std430DataLayout> results;
		]],
		Block = {{"value", "float"}},
		Write = function(self, block)
			block.value = self.value
			return block
		end,
		Shader = [[
			void main() {
				results[0] = compute.value;
			}
		]],
	}
	local out = render.CreateBuffer{
		byte_size = 4,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = name,
	}
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 0, 0, out, out:GetSize())
	return pipeline, out
end

T.Test("Graphics a pipeline pushes its constants again after another pushed its own", function()
	local first, first_out = create_pipeline("push_constants_first")
	local second, second_out = create_pipeline("push_constants_second")
	first.value, second.value = 1, 0.5
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	first:Dispatch(cmd, 1, 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	second:Dispatch(cmd, 1, 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	-- the same constants as its last dispatch, which the second wrote over
	first:Dispatch(cmd, 1, 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
	cmd:End()
	render.SubmitAndWait(cmd)
	T(ffi.cast("float*", first_out:Map())[0])["=="](1)
	first_out:Remove()
	second_out:Remove()
	first:Remove()
	second:Remove()
end)
