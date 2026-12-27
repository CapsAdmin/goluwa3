local ffi = require("ffi")
local iso = import("goluwa/render3d/model/iso_surface.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local skin = import("lua/body/skin.lua")
local wrinkles = import("lua/body/wrinkles.lua")
local lua_compute = import("goluwa/render/lua_compute.lua")
-- meshes the pieces of what a body wears, and binds them to the bones
local body_mesh = {}
-- how far from a seam the texture blend ends, for the seam texture to know how wide it is
local SEAM_REACH = 0.03

-- the same box on both sides
function body_mesh.Sides(min, max)
	return {{min, max}, {{min[1], min[2], -max[3]}, {max[1], max[2], -min[3]}}}
end

-- options: material, cell (how fine it is), field (the distance), bounds (boxes), smoothing (of the weights), tile (meters of
-- a texture), chart and uv (how the texture lies, see iso_surface), follow (see skin.Bind), seam (how far a place is from a
-- line the corners should lie on), wrinkles (what presses the cloth together, see wrinkles.lua), keep and skip (what can
-- be seen, a piece can end up empty), rim and uncut (see iso_surface)
function body_mesh.Piece(options)
	local mesh = MeshBuilder.New()
	-- without a gpu it is worked out here, which takes longer
	local batch = lua_compute.IsAvailable() and lua_compute.Batch or nil

	for _, box in ipairs(options.bounds) do
		iso.Build(
			mesh,
			options.field,
			box[1],
			box[2],
			options.cell,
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
				may_be_empty = options.keep ~= nil,
				keep = options.keep,
			}
		)
	end

	return {
		mesh = mesh,
		give = wrinkles.Apply(mesh, options.wrinkles),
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
		local give = ffi.new("float[?]", count / 4)

		for _, piece in ipairs(found.skins) do
			local first, size, skinned = piece[1] * 4, piece[2] * 4, piece[3]
			ffi.copy(indices + first, skinned.BoneIndices, size)
			ffi.copy(weights + first, skinned.BoneWeights, size * 4)
			ffi.copy(give + piece[1], skinned.Give, piece[2] * 4)
		end

		found.skin = {BoneIndices = indices, BoneWeights = weights, Flexes = {}, Give = give}
	end

	return out
end

-- get_pieces(detail) makes the pieces of a level, body is the one (bodies.lua) that wears it, extra has bones on top of
-- those of the body. Returns one mesh for each material
function body_mesh.Finish(get_pieces, get_material, name, body, extra)
	local parts = {skeleton = body_skeleton.New(body.Name, extra)}

	for level, info in ipairs(LEVELS) do
		local entries = {}

		for _, entry in ipairs(get_pieces(info.detail)) do
			if not entry.mesh:IsEmpty() then
				-- the corners are further apart, so the same evening out needs fewer steps
				entry.skin = skin.Bind(entry, math.ceil(entry.smoothing * info.detail), extra, body)
				entries[#entries + 1] = entry
			end
		end

		for _, entry in ipairs(merge(entries)) do
			local polygon = entry.mesh:Build{
				static = true,
				name = name,
				lod_level = level - 1,
				lod_distance = info.distance,
				tangents_by_area = true,
			}
			polygon.Skin = entry.skin
			parts[#parts + 1] = {mesh = polygon, material = get_material(entry.material), stiff = entry.stiff}
		end
	end

	return parts
end

return body_mesh
