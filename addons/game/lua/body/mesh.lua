local ffi = require("ffi")
local iso = import("goluwa/render3d/model/iso_surface.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local shape = import("lua/body/shape.lua")
local skin = import("lua/body/skin.lua")
local lua_compute = import("goluwa/render/lua_compute.lua")
-- meshes the pieces of a body or of what it wears, and binds them to the bones
local body_mesh = {}
-- a deep piece goes this far under what it meets and lies this much deeper there
local OVERLAP, SINK = 0.014, 0.0016

-- moves the corners outside of an edge onto it, so that it is a line and not steps
local function trim(mesh, edge)
	local e = 1e-3

	for i = 0, mesh:GetVertexCount() - 1 do
		local x, y, z = mesh:GetPosition(i)
		local over = edge(x, y, z)

		if over < 0 then
			local gx = (edge(x + e, y, z) - edge(x - e, y, z)) / (2 * e)
			local gy = (edge(x, y + e, z) - edge(x, y - e, z)) / (2 * e)
			local gz = (edge(x, y, z + e) - edge(x, y, z - e)) / (2 * e)
			-- along the surface
			local nx, ny, nz = mesh:GetNormal(i)
			local off = gx * nx + gy * ny + gz * nz
			gx, gy, gz = gx - nx * off, gy - ny * off, gz - nz * off
			local step = over / math.max(gx * gx + gy * gy + gz * gz, 0.2)
			mesh:SetPosition(i, x - gx * step, y - gy * step, z - gz * step)
		end
	end
end

-- how far from a seam the texture blend ends, for the seam texture to know how wide it is
local SEAM_REACH = 0.03

-- the same box on both sides
function body_mesh.Sides(min, max)
	return {{min, max}, {{min[1], min[2], -max[3]}, {max[1], max[2], -min[3]}}}
end

-- options: material, cell (how fine it is), field (the distance), edge (how far a place is inside of the
-- piece, for one with an open end), deep, bounds (boxes), smoothing (of the weights), tile (meters of a texture),
-- chart and uv (how the texture lies, see iso_surface), follow (see skin.Bind), seam (how far a place is from a line
-- the corners should lie on), keep and skip (what can be seen, a piece can end up empty), rim
-- and uncut (see iso_surface)
function body_mesh.Piece(options)
	local mesh = MeshBuilder.New()
	local source = options.field
	local field, edge, cell = source, options.edge, options.cell
	local inside, visible = edge, options.keep

	if options.deep then
		inside = function(x, y, z)
			return edge(x, y, z) + OVERLAP
		end
		field = function(x, y, z)
			local under = 1 - edge(x, y, z) / 0.006
			return source(x, y, z) + (under > 0 and SINK * math.min(under, 1) or 0)
		end
	end

	local keep = visible

	if inside then
		keep = function(x, y, z)
			if inside(x, y, z) <= -cell * 1.8 then return false end

			return not visible or visible(x, y, z)
		end
	end

	-- without a gpu it is worked out here, which takes longer
	local batch = lua_compute.IsAvailable() and lua_compute.Batch or nil

	for _, box in ipairs(options.bounds) do
		iso.Build(
			mesh,
			field,
			box[1],
			box[2],
			cell,
			{
				lipschitz = 1.7,
				batch = batch,
				tile = options.tile,
				chart = options.chart,
				uv = options.uv,
				line = options.seam,
				line_reach = SEAM_REACH,
				rim = options.rim,
				uncut = options.uncut,
				skip = options.skip,
				may_be_empty = visible ~= nil,
				keep = keep,
			}
		)
	end

	if inside then trim(mesh, inside) end

	return {
		mesh = mesh,
		material = options.material,
		smoothing = options.smoothing or 4,
		follow = options.follow,
	}
end

-- how fine the model is further away, and from how many times its radius
local LEVELS = {
	{detail = 1, distance = 0},
	{detail = 0.5, distance = 5},
	{detail = 0.3, distance = 13},
}

-- puts the pieces of one material into one mesh, {mesh, skin, material}
local function merge(entries)
	local out, by_material = {}, {}

	for _, entry in ipairs(entries) do
		local key = entry.material .. (entry.stiff and " stiff" or "")
		local found = by_material[key]

		if not found then
			found = {
				material = entry.material,
				stiff = entry.stiff,
				mesh = MeshBuilder.New(),
				skins = {},
			}
			by_material[key] = found
			out[#out + 1] = found
		end

		table.insert(found.skins, {found.mesh:Append(entry.mesh), entry.mesh:GetVertexCount(), entry.skin})
	end

	for _, found in ipairs(out) do
		local count = found.mesh:GetVertexCount() * 4
		local indices, weights = ffi.new("uint8_t[?]", count), ffi.new("float[?]", count)

		for _, piece in ipairs(found.skins) do
			local first, size, skinned = piece[1] * 4, piece[2] * 4, piece[3]
			ffi.copy(indices + first, skinned.BoneIndices, size)
			ffi.copy(weights + first, skinned.BoneWeights, size * 4)
		end

		found.skin = {BoneIndices = indices, BoneWeights = weights, Flexes = {}}
	end

	return out
end

-- get_pieces(detail) makes the pieces of a level, shape_of is the body (bodies.lua), extra has bones on top of those of the body. merged is one mesh for
-- each material instead of for each piece
function body_mesh.Finish(get_pieces, detail, get_material, name, shape_of, extra, merged)
	local parts = {skeleton = body_skeleton.New(extra)}

	for level, info in ipairs(LEVELS) do
		local entries = {}

		for _, entry in ipairs(get_pieces(detail * info.detail)) do
			if not entry.mesh:IsEmpty() then
				-- the corners are further apart, so the same evening out needs fewer steps
				entry.skin = skin.Bind(entry.mesh, math.ceil(entry.smoothing * info.detail), entry.follow, extra, shape_of)
				entries[#entries + 1] = entry
			end
		end

		for _, entry in ipairs(merged and merge(entries) or entries) do
			local polygon = entry.mesh:Build{
				static = true,
				name = name,
				lod_level = level - 1,
				lod_distance = info.distance,
			}
			polygon.Skin = entry.skin
			parts[#parts + 1] = {mesh = polygon, material = get_material(entry.material), stiff = entry.stiff}
		end
	end

	return parts
end

-- the hands, from where on the forearm: how far a place is past that
function body_mesh.Hands(material, cell, from, shape_of)
	return body_mesh.Piece{
		field = shape_of.Distance,
		material = material,
		cell = cell,
		edge = function(x, y, z)
			z = math.abs(z)
			return z > 0.3 and shape.LowerArm.Local(x, y, z) - from or -1
		end,
		deep = true,
		bounds = body_mesh.Sides({-0.17, 0.83, 0.44}, {0.08, 1.2, 0.72}),
	}
end

return body_mesh
