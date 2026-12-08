local ffi = require("ffi")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local unreal_texture = import("lua/unreal_loader/texture.lua")
local texture_decode = import("lua/unreal_loader/texture_decode.lua")
local units = import("lua/unreal_loader/units.lua")
local landscape = {}
local uint32_array_t = ffi.typeof("uint32_t[?]")
local float_array_t = ffi.typeof("float[?]")
local heightmaps = setmetatable({}, {__mode = "k"})

-- a heightmap texel holds the height in red (high byte) and green (low byte), 32768 is zero and 128 steps are one unit
local function get_heights(pkg, export)
	local cached = heightmaps[export]

	if cached then return cached end

	local info, payload = unreal_texture.ReadSourcePayload(pkg, export)
	local meta, blob = texture_decode.Decode(texture_decode.Encode(info, payload))
	local texels = ffi.cast("const uint8_t *", blob)
	local count = meta.width * meta.height
	local heights = float_array_t(count)

	for i = 0, count - 1 do
		heights[i] = (texels[i * 4] * 256 + texels[i * 4 + 1] - 32768) / 128
	end

	cached = {width = meta.width, height = meta.height, heights = heights, blob = blob}
	heightmaps[export] = cached
	return cached
end

-- builds the component as a grid every `step` quads, in the engine local space static meshes use (units.SCALE)
function landscape.BuildGrid(component, heightmap_pkg, heightmap_export, step)
	local map = get_heights(heightmap_pkg, heightmap_export)
	local size = component.size_quads
	local sub = component.subsection_quads
	local subsections = component.subsections
	local bias = component.scale_bias or {}
	local offset_x = math.floor((bias.z or 0) * map.width + 0.5)
	local offset_y = math.floor((bias.w or 0) * map.height + 0.5)
	local heights = map.heights
	local width = map.width
	local samples = {}

	for q = 0, size, step do
		samples[#samples + 1] = q
	end

	if samples[#samples] ~= size then samples[#samples + 1] = size end

	local n = #samples

	local function texel(q, offset)
		local section = math.min(math.floor(q / sub), subsections - 1)
		return offset + section * (sub + 1) + q - section * sub
	end

	local function height_at(qx, qy)
		return heights[texel(qy, offset_y) * width + texel(qx, offset_x)]
	end

	local vertex_count = n * n
	local vertices = vertex_math.VertexType(vertex_count)
	local scale = units.SCALE
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

	for j = 1, n do
		local qy = samples[j]

		for i = 1, n do
			local qx = samples[i]
			local h = height_at(qx, qy)
			local dx = height_at(math.min(qx + 1, size), qy) - height_at(math.max(qx - 1, 0), qy)
			local dy = height_at(qx, math.min(qy + 1, size)) - height_at(qx, math.max(qy - 1, 0))
			local wx = math.min(qx + 1, size) - math.max(qx - 1, 0)
			local wy = math.min(qy + 1, size) - math.max(qy - 1, 0)
			local nx, ny, nz = -dx / wx, -dy / wy, 1
			local length = math.sqrt(nx * nx + ny * ny + nz * nz)
			local vertex = vertices[(j - 1) * n + i - 1]
			local x, y, z = qy * scale, h * scale, -qx * scale
			vertex.position[0], vertex.position[1], vertex.position[2] = x, y, z
			vertex.normal[0], vertex.normal[1], vertex.normal[2] = ny / length, nz / length, -nx / length
			vertex.uv[0], vertex.uv[1] = qx / size, qy / size
			vertex.vertex_color[0], vertex.vertex_color[1], vertex.vertex_color[2], vertex.vertex_color[3] = 1, 1, 1, 1
			min_x, min_y, min_z = math.min(min_x, x), math.min(min_y, y), math.min(min_z, z)
			max_x, max_y, max_z = math.max(max_x, x), math.max(max_y, y), math.max(max_z, z)
		end
	end

	local index_count = (n - 1) * (n - 1) * 6
	local indices = uint32_array_t(index_count)
	local k = 0

	for j = 0, n - 2 do
		for i = 0, n - 2 do
			local a = j * n + i
			local b, c, d = a + 1, a + n, a + n + 1
			indices[k], indices[k + 1], indices[k + 2] = a, b, c
			indices[k + 3], indices[k + 4], indices[k + 5] = b, d, c
			k = k + 6
		end
	end

	vertex_math.BuildTangents(vertices, vertex_count, indices, index_count)
	return {
		vertices = vertices,
		vertex_count = vertex_count,
		indices = indices,
		index_count = index_count,
		min = {min_x, min_y, min_z},
		max = {max_x, max_y, max_z},
	}
end

return landscape
