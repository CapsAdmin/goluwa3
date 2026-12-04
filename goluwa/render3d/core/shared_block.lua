local ffi = require("ffi")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shared_block = {}

function shared_block.Writer(write, write_pass)
	local copies = {}
	return function(self, block, config)
		local frame = system.GetFrameNumber()
		local camera = render3d.GetCamera()
		local sampler_config = self.pipeline.sampler_config
		local size = ffi.sizeof(block)
		local copy = copies[size]

		if
			copy and
			copy.frame == frame and
			copy.camera == camera and
			copy.sampler_config == sampler_config
		then
			ffi.copy(block, copy.data, size)
		else
			write(self, block, config)

			if not copy then
				copy = {data = ffi.new("uint8_t[?]", size)}
				copies[size] = copy
			end

			ffi.copy(copy.data, block, size)
			copy.frame = frame
			copy.camera = camera
			copy.sampler_config = sampler_config
		end

		if write_pass then write_pass(self, block, config) end

		return block
	end
end

return shared_block
