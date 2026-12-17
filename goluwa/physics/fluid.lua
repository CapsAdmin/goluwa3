local ffi = require("ffi")
local ocean = import("goluwa/physics/ocean.lua")
local fluid = {}
fluid.OCEAN_DENSITY = 1025
fluid.DRAG_COEFFICIENT = 1
fluid.LINEAR_VISCOSITY = 5
fluid.ANGULAR_VISCOSITY = 5
fluid.MAX_ACCELERATION = 6
fluid.volumes = {}
fluid.regions = {}
fluid.time = 0
fluid.ocean_level = nil
fluid.ocean_provider = nil
fluid.waves = nil
-- a simulated patch of the sea near the shore, read back from the gpu (render3d/water/nearshore_world.lua): size squared
-- pairs of (height above sea level, velocity x, velocity z, depth) and (breaking) at address, over a square of side extent
-- with its corner at min_x, min_z and axis_x, axis_z along the shore
fluid.grid = nil
local ocean_region = {ocean = true, density = fluid.OCEAN_DENSITY, level = 0, max_height = 0}

function fluid.SetOceanLevel(level)
	fluid.ocean_level = level
end

function fluid.GetOceanLevel()
	return fluid.ocean_provider and fluid.ocean_provider() or fluid.ocean_level
end

function fluid.AddVolume(volume)
	volume.FluidRegion = {ocean = false, density = 0}
	list.insert(fluid.volumes, volume)
end

function fluid.RemoveVolume(volume)
	for i, other in ipairs(fluid.volumes) do
		if other == volume then
			list.remove(fluid.volumes, i)
			return
		end
	end
end

function fluid.HasRegions()
	return fluid.regions[1] ~= nil
end

-- the main state builds the regions from water volumes and the ocean and sends them to the physics state
function fluid.Refresh(time, waves)
	fluid.time = time
	fluid.waves = waves
	local regions = fluid.regions
	local count = 0
	local volumes = fluid.volumes

	for i = 1, #volumes do
		local volume = volumes[i]
		local region = volume.FluidRegion
		local inverse = volume.Owner.transform:GetWorldMatrixInverse()
		local size = volume:GetSize()
		region.density = volume:GetDensity()
		region.half_x = size.x / 2
		region.depth = size.y
		region.half_z = size.z / 2
		region.m00, region.m01, region.m02 = inverse.m00, inverse.m01, inverse.m02
		region.m10, region.m11, region.m12 = inverse.m10, inverse.m11, inverse.m12
		region.m20, region.m21, region.m22 = inverse.m20, inverse.m21, inverse.m22
		region.m30, region.m31, region.m32 = inverse.m30, inverse.m31, inverse.m32
		-- the top's corners in the world, as a box, for what only needs to know whether it is over the water
		local world = volume.Owner.transform:GetWorldMatrix()
		local min_x, min_z, max_x, max_z = math.huge, math.huge, -math.huge, -math.huge

		for corner = 0, 3 do
			local lx = (corner % 2 == 0 and -1 or 1) * region.half_x
			local lz = (corner < 2 and -1 or 1) * region.half_z
			local wx = lx * world.m00 + lz * world.m20 + world.m30
			local wz = lx * world.m02 + lz * world.m22 + world.m32
			min_x, max_x = math.min(min_x, wx), math.max(max_x, wx)
			min_z, max_z = math.min(min_z, wz), math.max(max_z, wz)
		end

		region.min_x, region.min_z, region.max_x, region.max_z = min_x, min_z, max_x, max_z
		count = count + 1
		regions[count] = region
	end

	local level = fluid.GetOceanLevel()

	if level then
		ocean_region.level = level
		ocean_region.max_height = waves.max_height
		count = count + 1
		regions[count] = ocean_region
	end

	for i = #regions, count + 1, -1 do
		regions[i] = nil
	end
end

local grid_pointer = ffi.typeof("float *")

local function fade(from, to, x)
	local t = math.clamp((x - from) / (to - from), 0, 1)
	return t * t * (3 - 2 * t)
end

-- the ocean's surface at a point: its waves, or the simulation where that covers the point
function fluid.SampleOcean(x, z, min_wavelength, out)
	ocean.Sample(fluid.waves, x, z, fluid.time, min_wavelength, out)
	local grid = fluid.grid

	if not grid then return out end

	local ax, az, extent, size = grid.axis_x, grid.axis_z, grid.extent, grid.size
	local dx, dz = x - grid.min_x, z - grid.min_z
	local u = dx * ax + dz * az
	local v = dz * ax - dx * az

	if u <= 0 or v <= 0 or u >= extent or v >= extent then return out end

	-- fades as the drawn surface does
	local weight = fade(0, 16, math.min(u, extent - u)) * fade(1, 16, v) * fade(0, 4, extent - v)

	if weight <= 0 then return out end

	local spacing = extent / size
	local gu = math.clamp(u / spacing - 0.5, 0, size - 1.001)
	local gv = math.clamp(v / spacing - 0.5, 0, size - 1.001)
	local i, j = math.floor(gu), math.floor(gv)
	local fu, fv = gu - i, gv - j
	local data = ffi.cast(grid_pointer, grid.address)
	local at = (j * size + i) * 8
	local up = at + size * 8

	local function blend(channel)
		local low = data[at + channel] + (data[at + 8 + channel] - data[at + channel]) * fu
		local high = data[up + channel] + (data[up + 8 + channel] - data[up + channel]) * fu
		return low + (high - low) * fv
	end

	local along = (
			(
				data[at + 8] - data[at]
			) * (
				1 - fv
			) + (
				data[up + 8] - data[up]
			) * fv
		) / spacing
	local inward = (
			(
				data[up] - data[at]
			) * (
				1 - fu
			) + (
				data[up + 8] - data[at + 8]
			) * fu
		) / spacing

	local function mix(key, value)
		out[key] = out[key] + (value - out[key]) * weight
	end

	mix("height", blend(0))
	mix("velocity_x", blend(1))
	mix("velocity_z", blend(2))
	mix("velocity_y", 0)
	mix("slope_x", along * ax - inward * az)
	mix("slope_z", along * az + inward * ax)
	return out
end

local DEPTH_SAMPLE = {}

function fluid.GetDepth(x, y, z)
	local deepest
	local regions = fluid.regions

	for i = 1, #regions do
		local region = regions[i]
		local depth

		if region.ocean then
			depth = region.level + fluid.SampleOcean(x, z, 1, DEPTH_SAMPLE).height - y
		else
			local lx = x * region.m00 + y * region.m10 + z * region.m20 + region.m30
			local ly = x * region.m01 + y * region.m11 + z * region.m21 + region.m31
			local lz = x * region.m02 + y * region.m12 + z * region.m22 + region.m32

			if
				lx > -region.half_x and
				lx < region.half_x and
				lz > -region.half_z and
				lz < region.half_z and
				ly > -region.depth
			then
				depth = -ly
			end
		end

		if depth and (not deepest or depth > deepest) then deepest = depth end
	end

	return deepest
end

function fluid.Overlaps(region, x, y, z, radius)
	if region.ocean then return y - radius < region.level + region.max_height end

	local lx = x * region.m00 + y * region.m10 + z * region.m20 + region.m30
	local ly = x * region.m01 + y * region.m11 + z * region.m21 + region.m31
	local lz = x * region.m02 + y * region.m12 + z * region.m22 + region.m32
	return lx > -region.half_x - radius and
		lx < region.half_x + radius and
		lz > -region.half_z - radius and
		lz < region.half_z + radius and
		ly < radius and
		ly > -region.depth - radius
end

return fluid
