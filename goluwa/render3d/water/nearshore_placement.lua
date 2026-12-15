-- Where the surf patch belongs: the shore nearest the camera, which way it faces, and the square of seabed the patch needs.
-- Works on a height source, a function of x, z, and knows nothing of the simulation but its current frame
local planet = import("goluwa/planet.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local water_field = import("goluwa/render3d/water/field.lua")
local placement = {}
-- the coast: how far the camera looks for it, and the radius that settles which way it faces
local SHORE_RANGE = 200
local FACING_RADIUS = 40
local DIRECTIONS = 32
local ANGLE_STEP = math.pi / 8
-- a new square is wanted when the shore by the camera leaves the middle of the old one
local ALONG_SLACK = 24

-- height of the ground above sea level as the water field knows it
local function ground(source, x, z)
	return source(x, z) + planet.GetDrop(x, z) - render3d.GetOceanLevel()
end

-- the shore nearest a point and the direction that leads inland there
local function find_shore(source, x, z)
	local wet = ground(source, x, z) < 0
	local best, best_x, best_z

	for i = 0, DIRECTIONS - 1 do
		local angle = i / DIRECTIONS * math.pi * 2
		local dx, dz = math.cos(angle), math.sin(angle)

		for distance = 4, math.min(best or SHORE_RANGE, SHORE_RANGE), 4 do
			if (ground(source, x + dx * distance, z + dz * distance) < 0) ~= wet then
				best, best_x, best_z = distance, x + dx * (distance - 2), z + dz * (distance - 2)

				break
			end
		end
	end

	if not best then return end

	local inland_x, inland_z = 0, 0

	for dz = -FACING_RADIUS, FACING_RADIUS, 8 do
		for dx = -FACING_RADIUS, FACING_RADIUS, 8 do
			local height = math.clamp(ground(source, best_x + dx, best_z + dz), -2, 2)
			inland_x, inland_z = inland_x + dx * height, inland_z + dz * height
		end
	end

	local length = math.sqrt(inland_x * inland_x + inland_z * inland_z)

	if length < 1 then return end

	return best_x, best_z, inland_x / length, inland_z / length
end

-- where the patch belongs for this camera position, nil while the one there (sim, if any) still does
-- again says the same square is wanted too, for a new look at its seabed
function placement.ChooseFrame(config, sim, source, position, again)
	local shore_x, shore_z, inland_x, inland_z = find_shore(source, position.x, position.z)

	if not shore_x then return end

	local extent = config.size * config.cell
	local angle = math.floor(math.atan2(inland_z, inland_x) / ANGLE_STEP + 0.5) * ANGLE_STEP
	local bx, bz = math.cos(angle), math.sin(angle)
	local ax, az = bz, -bx

	if sim and not again then
		local dx, dz = shore_x - sim.min_x, shore_z - sim.min_z
		local u = dx * sim.axis_x + dz * sim.axis_z
		local v = dz * sim.axis_x - dx * sim.axis_z
		local turned = sim.axis_x * ax + sim.axis_z * az

		if
			turned > math.cos(ANGLE_STEP * 1.4) and
			math.abs(u - extent / 2) < ALONG_SLACK and
			v > extent * 0.4 and
			v < extent * 0.85
		then
			return
		end
	end

	-- the shore sits five eighths of the way in, further if the sea's edge would be too shallow to carry waves
	local x, z = shore_x - bx * extent / 8, shore_z - bz * extent / 8

	for _ = 1, 5 do
		if ground(source, x - bx * extent / 2, z - bz * extent / 2) < -2.5 then break end

		x, z = x - bx * 8, z - bz * 8
	end

	x, z = x - (ax + bx) * extent / 2, z - (az + bz) * extent / 2
	-- whole steps in the patch's own directions, so that it covers the same ground each time it comes by
	local along = math.floor((x * ax + z * az) / 16 + 0.5) * 16
	local inward = math.floor((x * bx + z * bz) / 8 + 0.5) * 8
	x, z = ax * along + bx * inward, az * along + bz * inward

	-- the axes of a straight shore are exact
	if math.abs(ax) < 1e-9 then ax = 0 end

	if math.abs(az) < 1e-9 then az = 0 end

	if
		not again and
		sim and
		math.abs(x - sim.min_x) < 0.01 and
		math.abs(z - sim.min_z) < 0.01 and
		ax == sim.axis_x and
		az == sim.axis_z
	then
		return
	end

	return {min_x = x, min_z = z, axis_x = ax, axis_z = az}
end

-- the square the patch and its seabed take up
function placement.GetSquare(config, request)
	local extent = config.size * config.cell
	local ax, az = request.axis_x, request.axis_z
	local min_x = request.min_x + math.min(ax * extent, 0) + math.min(-az * extent, 0)
	local min_z = request.min_z + math.min(az * extent, 0) + math.min(ax * extent, 0)
	return math.floor(min_x),
	math.floor(min_z),
	math.ceil(extent * (math.abs(ax) + math.abs(az))) + 2
end

-- what the scene was not found to have: the water field's ground if it knows any, or else deep water
function placement.OrKnown(get)
	local known = water_field.GetHeightSource()
	local deep = render3d.GetOceanLevel() - 10
	return function(x, z)
		return get(x, z) or known and known(x, z) or deep
	end
end

return placement
