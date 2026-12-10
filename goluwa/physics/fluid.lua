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

local DEPTH_SAMPLE = {}

function fluid.GetDepth(x, y, z)
	local deepest
	local regions = fluid.regions

	for i = 1, #regions do
		local region = regions[i]
		local depth

		if region.ocean then
			depth = region.level + ocean.Sample(fluid.waves, x, z, fluid.time, 1, DEPTH_SAMPLE).height - y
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
