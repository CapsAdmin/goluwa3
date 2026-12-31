local ffi = require("ffi")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local cluster_build = import("goluwa/render3d/model/cluster_lod/build.lua")
local format = import("goluwa/render3d/model/cluster_lod/format.lua")
local RecordPointer = ffi.typeof("$ *", format.ClusterRecord)
-- coarser meshes of a skinned one for further away. The clusters of static models cannot bend, but what they are
-- simplified to are triangles between the same vertices, which keep their bones. The edges of a mesh mostly stay as they
-- are, so that those next to each other have at most a hairline between them
local levels = {}
-- from how many times the radius of the model, and how far off the surface may be there, which is one or two pixels
local LEVELS = {{distance = 5, error = 0.006}, {distance = 13, error = 0.02}}

-- the triangles of the coarsest clusters that are not further off than this
local function get_indices(records, indices, count, error)
	local out = {}

	for c = 0, count - 1 do
		local record = records[c]

		if record.error <= error and error < record.parent_error then
			for i = record.first_index, record.first_index + record.index_count - 1 do
				out[#out + 1] = indices[i]
			end
		end
	end

	return out
end

-- the shapes of a face for the vertices that are left, ids has their new numbers
local function extract_flexes(flexes, ids)
	local out = {}

	for _, flex in ipairs(flexes) do
		local kept = {}

		for k = 0, flex.Count - 1 do
			if ids[flex.Indices[k]] then kept[#kept + 1] = k end
		end

		if kept[1] then
			local new = {
				Desc = flex.Desc,
				OfLids = flex.OfLids,
				Pair = flex.Pair,
				Targets = flex.Targets,
				Count = #kept,
				Indices = ffi.new("uint32_t[?]", #kept),
				Deltas = ffi.new("float[?]", #kept * 6),
				Sides = ffi.new("uint8_t[?]", #kept),
				Wrinkles = flex.Wrinkles and ffi.new("float[?]", #kept),
			}

			for i, k in ipairs(kept) do
				new.Indices[i - 1] = ids[flex.Indices[k]]
				new.Sides[i - 1] = flex.Sides[k]

				if flex.Wrinkles then new.Wrinkles[i - 1] = flex.Wrinkles[k] end

				ffi.copy(new.Deltas + (i - 1) * 6, flex.Deltas + k * 6, 24)
			end

			out[#out + 1] = new
		end
	end

	return out
end

-- a mesh of its own out of some of the triangles
local function extract(polygon, indices, level, distance)
	local from, skin = polygon.packed.vertices, polygon.Skin
	local ids, order = {}, {}
	local index_data = ffi.new("uint16_t[?]", #indices)

	for i, vertex in ipairs(indices) do
		if not ids[vertex] then
			ids[vertex] = #order
			order[#order + 1] = vertex
		end

		index_data[i - 1] = ids[vertex]
	end

	assert(#order < 65536)
	local vertices = vertex_layout.ArrayType(#order)
	local bone_indices = ffi.new("uint8_t[?]", #order * 4)
	local bone_weights = ffi.new("float[?]", #order * 4)

	for i, vertex in ipairs(order) do
		vertices[i - 1] = from[vertex]
		ffi.copy(bone_indices + (i - 1) * 4, skin.BoneIndices + vertex * 4, 4)
		ffi.copy(bone_weights + (i - 1) * 4, skin.BoneWeights + vertex * 4, 16)
	end

	local out = Polygon3D.New()
	out:UploadVertexArray(vertices, #order, index_data, #indices, true)
	out:SetName(polygon:GetName())
	out:SetLODLevel(level)
	out:SetLODDistance(distance)
	out.Skin = {
		BoneIndices = bone_indices,
		BoneWeights = bone_weights,
		Flexes = extract_flexes(skin.Flexes, ids),
	}
	return out, order
end

-- the triangles of the coarser meshes of one, which takes a while. They also do for another one with the same vertices that
-- are elsewhere
function levels.Plan(polygon)
	local packed = polygon.packed
	local meta, blob = cluster_build.Build{
		vertices = packed.vertices,
		vertex_count = packed.vertex_count,
		indices = packed.indices,
		index_count = packed.index_count,
		index_size = ffi.sizeof(packed.indices) / packed.index_count,
	}
	local records = ffi.cast(RecordPointer, blob)
	local indices = ffi.cast("const uint32_t *", blob + meta.cluster_count * format.RECORD_SIZE)
	local plan = {}

	for i, level in ipairs(LEVELS) do
		plan[i] = {
			indices = get_indices(records, indices, meta.cluster_count, level.error),
			distance = level.distance,
		}
	end

	return plan
end

-- the mesh itself and its coarser ones, and a list for each of those with the vertices of the first that it has
function levels.Build(polygon, plan)
	local out, orders = {polygon}, {}

	for i, level in ipairs(plan) do
		out[i + 1], orders[i + 1] = extract(polygon, level.indices, i, level.distance)
	end

	return out, orders
end

return levels
