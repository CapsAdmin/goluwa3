local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local event = import("goluwa/event.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local sky_columns = import("goluwa/render3d/weather/sky_columns.lua")
local snow_ridges = {}
-- snow lying along the tops of branches, raised in the vertex stage of what sways (bark; leaf cards would float off
-- their twigs): as high as the snow stacks on a branch that thick (surface_weather.GetSnowRise times its width, the
-- width from the vertex's distance to its branch's bending chain) where the snow volume traced snow to it, at most
-- this
snow_ridges.MAX_HEIGHT = 0.06
local header_type = ffi.typeof([[
	struct {
		uint64_t columns;
		float height;
		float rise;
	}
]])
local state = {version = 0}

function snow_ridges.GetGLSL()
	return sky_columns.GetGLSL() .. [[
		struct SnowRidgeHeader_t {
			uint64_t columns;
			float height;
			float rise;
		}; typealias SnowRidgeHeader = Ptr<SnowRidgeHeader_t>;

		// how far a point on something that sways is raised by the snow on it (xyz) and how snowy it is (w, 0 to 1):
		// upward faces get as much as the snow volume traced to them
		float4 snow_ridge_offset(uint2 address, float3 position, float3 normal, float radius) {
			float up = smoothstep(0.2, 0.9, normal.y);

			if (all(address == uint2(0u)) || up <= 0.0) return float4(0.0);

			SnowRidgeHeader h = SnowRidgeHeader(packUint2x32(address));
			float exposure;

			if (!sky_columns_exposure(h.columns, position, normal, exposure)) return float4(0.0);

			float snowy = up * up * exposure;
			return float4(0.0, min(h.height, h.rise * 2.0 * radius) * snowy, 0.0, snowy);
		}
	]]
end

-- changes whenever ridges turn on or off, for what caches the address
function snow_ridges.GetVersion()
	return state.version
end

-- the address of the header (low, high) for a vertex stage to read, or 0, 0 while no snow lies
function snow_ridges.GetAddress()
	if not state.active then return 0, 0 end

	return state.address_low, state.address_high
end

event.AddListener("PreRenderPass", "snow_ridges", function()
	local depth = surface_weather.snow_depth
	local columns = sky_columns.GetAddress()
	local active = depth > 0 and columns ~= 0ULL

	if active ~= state.active then state.version = state.version + 1 end

	state.active = active

	if not state.active then return end

	if not state.header then
		state.header = render.CreateBuffer{
			byte_size = ffi.sizeof(header_type),
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "snow_ridges_header",
		}
		state.header_data = ffi.cast(ffi.typeof("$*", header_type), state.header:Map())
		local address = ffi.cast("uint64_t", state.header:GetDeviceAddress())
		state.address_low = tonumber(ffi.cast("int32_t", address))
		state.address_high = tonumber(ffi.cast("int32_t", address / 4294967296ULL))
	end

	local header = state.header_data
	header.columns = columns
	header.height = math.min(depth, snow_ridges.MAX_HEIGHT)
	header.rise = surface_weather.GetSnowRise()
end)

return snow_ridges
