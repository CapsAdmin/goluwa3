local render3d = import("goluwa/render3d/render3d.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local surface_conditions = import("goluwa/render3d/surfaces/surface_conditions.lua")
local surface_overlays = import("goluwa/render3d/surfaces/surface_overlays.lua")
local geometry_block = {}

function geometry_block.New(name, fields, write_extra)
	return {
		Name = name,
		Block = {
			render3d.camera_block,
			render3d.prev_camera_block,
			fields,
			surface_weather.block,
			surface_conditions.block,
			surface_overlays.block,
		},
		Write = function(self, block)
			surface_conditions.WriteBlock(self, block)
			write_extra(self, block)
			return block
		end,
		UploadScope = "frame",
	}
end

return geometry_block
