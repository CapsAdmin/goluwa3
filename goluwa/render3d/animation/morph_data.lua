local ffi = require("ffi")
-- the flexes of a skin (Polygon3D.Skin.Flexes) as the shader of skinning.lua reads them: by vertex instead of by flex. Knows nothing of the
-- gpu, so that a thread that makes models can do it
local morph_data = {}
morph_data.RangeSize = 8
morph_data.EntrySize = 32

-- returns the first entry and how many there are for each vertex, the entries and how many there are of those, nil if nothing moves
function morph_data.Build(flexes, vertex_count)
	if not (flexes and flexes[1]) then return end

	local counts = ffi.new("uint32_t[?]", vertex_count)
	local total = 0

	for _, flex in ipairs(flexes) do
		for k = 0, flex.Count - 1 do
			local vertex = flex.Indices[k]

			if vertex < vertex_count then
				counts[vertex] = counts[vertex] + 1
				total = total + 1
			end
		end
	end

	local ranges = ffi.new("uint32_t[?]", vertex_count * 2)
	local cursors = ffi.new("uint32_t[?]", vertex_count)
	local first = 0

	for i = 0, vertex_count - 1 do
		ranges[i * 2] = first
		ranges[i * 2 + 1] = counts[i]
		cursors[i] = first
		first = first + counts[i]
	end

	local entries = ffi.new("float[?]", total * 8)
	local entry_words = ffi.cast("uint32_t *", entries)

	for entry_index, flex in ipairs(flexes) do
		for k = 0, flex.Count - 1 do
			local vertex = flex.Indices[k]

			if vertex < vertex_count then
				local o = cursors[vertex] * 8
				cursors[vertex] = cursors[vertex] + 1

				for c = 0, 5 do
					entries[o + c] = flex.Deltas[k * 6 + c]
				end

				entry_words[o + 6] = bit.bor(bit.lshift(entry_index - 1, 8), flex.Sides[k])
				entries[o + 7] = flex.Wrinkles and flex.Wrinkles[k] or 0
			end
		end
	end

	return ranges, entries, total
end

return morph_data
