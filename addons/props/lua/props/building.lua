local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local cluster_lod = import("goluwa/render3d/model/cluster_lod/cluster_lod.lua")
local building = {}
local sin, pi, floor = math.sin, math.pi, math.floor

function building.Pipe(mesh, a, b, radius, sides)
	mesh:Tube(
		{
			{a[1], a[2], a[3], radius, 0, 0, 1},
			{b[1], b[2], b[3], radius, 0, 0, 1},
		},
		{sides = sides, u_repeat = 1, v_length = 0.5}
	)
end

function building.WallBody(surface)
	return {
		MotionType = "static",
		CollisionMargin = furniture.MARGIN,
		Friction = 0.6,
		SurfaceType = surface,
	}
end

function props.AddCorrugatedSheet(parts, name, material, age, width, surface)
	local corrugation = assert(props.corrugations[material], material .. " has no corrugated variant")
	local depth, wavelength, tile = corrugation.depth, corrugation.wavelength, corrugation.tile

	local function flat_surface(s, t)
		local x, y, z, across, along = surface(s, t)

		if corrugation.axis == 0 then return x, y, z, across / tile, along / tile end

		return x, y, z, along / tile, across / tile
	end

	local sheet, flat = MeshBuilder.New(), MeshBuilder.New()
	local e = 1e-4

	sheet:Patch(floor(width / wavelength * 4 + 0.5), 4, function(s, t)
		local x, y, z, u, v = flat_surface(s, t)
		local ax, ay, az = flat_surface(math.min(s + e, 1), t)
		local bx, by, bz = flat_surface(math.max(s - e, 0), t)
		local cx, cy, cz = flat_surface(s, math.min(t + e, 1))
		local dx, dy, dz = flat_surface(s, math.max(t - e, 0))
		ax, ay, az, cx, cy, cz = ax - bx, ay - by, az - bz, cx - dx, cy - dy, cz - dz
		local nx, ny, nz = ay * cz - az * cy, az * cx - ax * cz, ax * cy - ay * cx
		local h = sin((corrugation.axis == 0 and u or v) * tile / wavelength * pi * 2) * depth / math.sqrt(nx * nx + ny * ny + nz * nz)
		return x + nx * h, y + ny * h, z + nz * h, u, v
	end)

	flat:Patch(1, 1, flat_surface)

	for _, part in ipairs(parts) do
		part.mesh:SetLODKeep(true)
	end

	parts[#parts + 1] = {
		mesh = sheet:Build{name = name, static = true},
		material = props.GetMaterial(material, age),
	}
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

	for _, part in ipairs(parts) do
		local aabb = part.mesh:GetAABB()
		min_x, min_y, min_z = math.min(min_x, aabb.min_x), math.min(min_y, aabb.min_y), math.min(min_z, aabb.min_z)
		max_x, max_y, max_z = math.max(max_x, aabb.max_x), math.max(max_y, aabb.max_y), math.max(max_z, aabb.max_z)
	end

	local radius = math.sqrt((max_x - min_x) ^ 2 + (max_y - min_y) ^ 2 + (max_z - min_z) ^ 2) / 2
	parts[#parts + 1] = {
		mesh = flat:Build{
			name = name .. "_flat",
			static = true,
			lod_level = 1,
			lod_distance = 2 * depth * cluster_lod.REFERENCE_PIXELS_PER_RADIAN / radius,
		},
		material = props.GetMaterial(material .. "_corrugated", age),
	}
	return parts
end

function building.Collect(entries, name, age)
	local parts = {}

	for _, entry in ipairs(entries) do
		if not entry[1]:IsEmpty() then
			parts[#parts + 1] = {
				mesh = entry[1]:Build{name = name, static = true},
				material = props.GetMaterial(entry[2], age),
			}
		end
	end

	return parts
end

return building
