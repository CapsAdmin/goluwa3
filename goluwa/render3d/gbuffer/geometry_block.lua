local render3d = import("goluwa/render3d/render3d.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local surface_conditions = import("goluwa/render3d/surfaces/conditions.lua")
local surface_overlays = import("goluwa/render3d/surfaces/overlays.lua")
local surface_cache = import("goluwa/render3d/surfaces/surface_cache.lua")
local grime_cache = import("goluwa/render3d/weather/grime_cache.lua")
local surface_grime = import("goluwa/render3d/weather/surface_grime.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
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
			surface_cache.block,
			grime_cache.block,
			nearshore_world.GetFields(),
		},
		Write = function(self, block)
			surface_conditions.WriteBlock(self, block)
			surface_cache.WriteBlock(block)
			grime_cache.WriteBlock(block)
			surface_grime.WriteBlock(self, block)
			nearshore_world.WriteBlock(self, block)
			write_extra(self, block)
			return block
		end,
		UploadScope = "frame",
	}
end

return geometry_block
