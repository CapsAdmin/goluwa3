-- the face morphs of a model (its MRPH block): the sliders (flex controllers), the rules that make amounts of shapes from them and how far
-- each shape moves each vertex, which is in the colors of a texture
local ffi = require("ffi")
local Buffer = import("goluwa/structs/buffer.lua")
local units = import("goluwa/static_world/units.lua")
local vtex_c = import("lua/codecs/vtex_c.lua")
local morph = {}
local SCALE = units.meters
-- a slider that is further than all the way does not do more
local TARGETS = {0, 1, 1e6, 2e6}
-- those of flex_rules.lua
local OPERATIONS = {
	FLEX_OP_CONST = 1,
	FLEX_OP_FETCH1 = 2,
	FLEX_OP_FETCH2 = 3,
	FLEX_OP_ADD = 4,
	FLEX_OP_SUB = 5,
	FLEX_OP_MUL = 6,
	FLEX_OP_DIV = 7,
	FLEX_OP_NEG = 8,
	FLEX_OP_MAX = 13,
	FLEX_OP_MIN = 14,
	FLEX_OP_2WAY_0 = 15,
	FLEX_OP_2WAY_1 = 16,
	FLEX_OP_NWAY = 17,
	FLEX_OP_COMBO = 18,
	FLEX_OP_DOMINATE = 19,
}
local float_bits = ffi.new("union { int32_t i; float f; }")

local function read_ops(source, controllers, descs)
	local ops = {}

	for _, op in ipairs(source) do
		local code = assert(OPERATIONS[op.m_OpCode], op.m_OpCode)
		local value = op.m_Data

		if code == 1 then
			float_bits.i = value
			value = float_bits.f
		elseif code == 2 or code == 15 or code == 16 or code == 17 then
			value = controllers[value + 1]
		elseif code == 3 then
			value = descs[value + 1]
		end

		ops[#ops + 1] = code
		ops[#ops + 1] = value
	end

	return ops
end

-- what a skeleton has as Flex, as plain data. The meshes of a model have morphs of their own, and those of the same name are one here
function morph.New()
	return {
		ControllerNames = {},
		ControllerMin = {},
		ControllerMax = {},
		DescNames = {},
		DescCount = 0,
		rules = {},
	}
end

local function find_or_add(names, name)
	for i, other in ipairs(names) do
		if other == name then return i - 1, false end
	end

	names[#names + 1] = name
	return #names - 1, true
end

-- adds the sliders and the rules of a mesh to flex, and returns the number of the descriptor of each of its shapes by their names
function morph.AddRules(flex, data)
	local controllers, descs, by_name, is_new = {}, {}, {}, {}

	for i, controller in ipairs(data.m_FlexControllers) do
		local index, added = find_or_add(flex.ControllerNames, controller.m_szName)
		controllers[i] = index

		if added then
			flex.ControllerMin[index + 1] = controller.min
			flex.ControllerMax[index + 1] = controller.max
		end
	end

	for i, desc in ipairs(data.m_FlexDesc) do
		descs[i], is_new[i] = find_or_add(flex.DescNames, desc.m_szFacs)
		by_name[desc.m_szFacs] = descs[i]
	end

	flex.DescCount = #flex.DescNames
	-- the same rule is there many times
	local rules, order = {}, {}

	for _, rule in ipairs(data.m_FlexRules) do
		if not rules[rule.m_nFlex] then order[#order + 1] = rule.m_nFlex end

		rules[rule.m_nFlex] = rule.m_FlexOps
	end

	-- a rule can use shapes from before it
	table.sort(order)

	for _, index in ipairs(order) do
		if is_new[index + 1] then
			flex.rules[#flex.rules + 1] = {flex = descs[index + 1], ops = read_ops(rules[index], controllers, descs)}
		end
	end

	return by_name
end

local function round(x)
	return math.floor(x + 0.5)
end

-- How far the shapes move the vertices of some draw calls. starts has the number of the first vertex of each of those in the whole mesh and
-- the one after the last at the end, atlas is the file of the texture. Returns a list of
-- {desc, count, indices, deltas (position and normal), wrinkles (nil without any)} for each draw call, in engine axes and meters
function morph.ReadShapes(data, atlas, starts, descs)
	local meta, pixels = vtex_c.DecodeBuffer(Buffer.New(atlas, #atlas))
	assert(meta and meta.vulkan_format == "r8g8b8a8_unorm", "morph atlas: unexpected format")
	assert(data.m_nLookupType == "LOOKUP_TYPE_VERTEX_ID", data.m_nLookupType)
	local atlas_width, atlas_height = meta.width, meta.height
	local width, height = data.m_nWidth, data.m_nHeight
	local bundles = {}

	for i, name in ipairs(data.m_bundleTypes) do
		bundles[i] = name:find("POSITION_SPEED", 1, true) and
			0 or
			name:find("NORMAL_WRINKLE", 1, true) and
			4 or
			error(name)
	end

	local draw_count = #starts - 1
	local vertex_count = starts[#starts]
	assert(vertex_count <= width * height, "morph: more vertices than in the atlas")
	local draw_of = ffi.new("uint16_t[?]", vertex_count)
	local out = {}

	for d = 1, draw_count do
		out[d] = {}

		for i = starts[d], starts[d + 1] - 1 do
			draw_of[i] = d
		end
	end

	local values = ffi.new("float[?]", vertex_count * 8)
	local is_touched = ffi.new("uint8_t[?]", vertex_count)
	local touched = ffi.new("uint32_t[?]", vertex_count)

	for _, source in ipairs(data.m_morphDatas) do
		local desc = descs[source.m_name]
		local touched_count = 0

		for _, rect in ipairs(source.m_morphRectDatas) do
			local rect_width = round(rect.m_flUWidthSrc * atlas_width)
			local rect_height = round(rect.m_flVHeightSrc * atlas_height)
			local columns = math.min(rect_width, width - rect.m_nXLeftDst)

			for b, bundle in ipairs(rect.m_bundleDatas) do
				local first = bundles[b]
				local left, top = round(bundle.m_flULeftSrc * atlas_width),
				round(bundle.m_flVTopSrc * atlas_height)

				for c = 0, 3 do
					local range, offset = bundle.m_ranges[c + 1] / 255, bundle.m_offsets[c + 1]
					-- one of the steps is meant to be 0
					local zero = math.abs(range) / 2

					for y = 0, rect_height - 1 do
						local vertex = (rect.m_nYTopDst + y) * width + rect.m_nXLeftDst
						local pixel = ((top + y) * atlas_width + left) * 4 + c

						for x = 0, math.min(columns, vertex_count - vertex) - 1 do
							local value = pixels[pixel + x * 4] * range + offset

							if math.abs(value) > zero then
								local index = vertex + x
								values[index * 8 + first + c] = value

								if is_touched[index] == 0 then
									is_touched[index] = 1
									touched[touched_count] = index
									touched_count = touched_count + 1
								end
							end
						end
					end
				end
			end
		end

		local counts = {}

		for k = 0, touched_count - 1 do
			local d = draw_of[touched[k]]
			counts[d] = (counts[d] or 0) + 1
		end

		local shapes, filled = {}, {}

		for d, count in pairs(counts) do
			filled[d] = 0
			shapes[d] = {
				desc = desc,
				count = count,
				indices = ffi.new("uint32_t[?]", count),
				deltas = ffi.new("float[?]", count * 6),
				wrinkles = ffi.new("float[?]", count),
			}
		end

		for k = 0, touched_count - 1 do
			local index = touched[k]
			local d = draw_of[index]
			local shape, n = shapes[d], filled[d]
			local v, o = values + index * 8, n * 6
			filled[d] = n + 1
			shape.indices[n] = index - starts[d]
			shape.deltas[o], shape.deltas[o + 1], shape.deltas[o + 2] = -v[1] * SCALE, v[2] * SCALE, -v[0] * SCALE
			shape.deltas[o + 3], shape.deltas[o + 4], shape.deltas[o + 5] = -v[5], v[6], -v[4]
			shape.wrinkles[n] = v[7]
			shape.has_wrinkles = shape.has_wrinkles or v[7] ~= 0
			ffi.fill(v, 32)
			is_touched[index] = 0
		end

		if desc then
			for d = 1, draw_count do
				local shape = shapes[d]

				if shape then
					if not shape.has_wrinkles then shape.wrinkles = nil end

					table.insert(out[d], shape)
				end
			end
		end
	end

	return out
end

-- a flex of a skin (Polygon3D.Skin.Flexes). wrinkles may be nil
function morph.NewFlex(desc, count, indices, deltas, wrinkles)
	return {
		Desc = desc,
		Pair = 0,
		Targets = TARGETS,
		Count = count,
		Indices = indices,
		Deltas = deltas,
		Wrinkles = wrinkles,
		Sides = ffi.new("uint8_t[?]", count),
	}
end

return morph
