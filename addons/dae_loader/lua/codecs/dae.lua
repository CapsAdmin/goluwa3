local ffi = require("ffi")
local xml = import("goluwa/codecs/xml.lua")
local fs = import("goluwa/filesystem/fs.lua")
local vfs = import("goluwa/vfs.lua")
local dae = {}
dae.file_extensions = {"dae"}
local double_array_t = ffi.typeof("double[?]")
local int_array_t = ffi.typeof("int32_t[?]")
local uint8_ptr_t = ffi.typeof("const uint8_t*")
local TRIANGLE_TAGS = {
	triangles = true,
	polylist = true,
	polygons = true,
	tristrips = true,
	trifans = true,
}

local function find(node, tag)
	for _, child in ipairs(node.children) do
		if child.tag == tag then return child end
	end
end

local function find_all(node, tag)
	local out = {}

	for _, child in ipairs(node.children) do
		if child.tag == tag then out[#out + 1] = child end
	end

	return out
end

local function get_text(node)
	return node.children[1] and node.children[1].text or ""
end

local function get_id(url)
	return url:gsub("^#", "")
end

do
	local powers = double_array_t(23)

	for i = 0, 22 do
		powers[i] = 10 ^ i
	end

	-- the numbers of a text separated by white space, as a zero based array and how many there are
	function dae.ParseNumbers(str, array_t)
		local size = #str
		local out = (array_t or double_array_t)(math.floor(size / 2) + 1)
		local p = ffi.cast(uint8_ptr_t, str)
		local i, count = 0, 0

		while true do
			while i < size and p[i] <= 32 do
				i = i + 1
			end

			if i >= size then break end

			local start = i
			local sign = 1

			if p[i] == 45 then
				sign = -1
				i = i + 1
			elseif p[i] == 43 then
				i = i + 1
			end

			local mantissa, digits, exponent = 0, 0, 0

			while i < size and p[i] >= 48 and p[i] <= 57 do
				mantissa = mantissa * 10 + p[i] - 48
				digits = digits + 1
				i = i + 1
			end

			if i < size and p[i] == 46 then
				i = i + 1

				while i < size and p[i] >= 48 and p[i] <= 57 do
					mantissa = mantissa * 10 + p[i] - 48
					digits = digits + 1
					exponent = exponent - 1
					i = i + 1
				end
			end

			if i < size and (p[i] == 101 or p[i] == 69) then
				i = i + 1
				local exponent_sign, value = 1, 0

				if i < size and (p[i] == 45 or p[i] == 43) then
					if p[i] == 45 then exponent_sign = -1 end

					i = i + 1
				end

				while i < size and p[i] >= 48 and p[i] <= 57 do
					value = value * 10 + p[i] - 48
					i = i + 1
				end

				exponent = exponent + value * exponent_sign
			end

			if
				digits > 0 and
				digits < 16 and
				exponent >= -22 and
				exponent <= 22 and
				(
					i >= size or
					p[i] <= 32
				)
			then
				out[count] = sign * (
						exponent < 0 and
						mantissa / powers[-exponent] or
						mantissa * powers[exponent]
					)
			else
				while i < size and p[i] > 32 do
					i = i + 1
				end

				local word = str:sub(start + 1, i)
				out[count] = tonumber(word) or error("invalid number " .. word)
			end

			count = count + 1
		end

		return out, count
	end
end

-- matrices are row major with the translation in 4, 8 and 12, as in the file
function dae.Multiply(a, b)
	local out = {}

	for row = 0, 12, 4 do
		for column = 1, 4 do
			out[row + column] = a[row + 1] * b[column] + a[row + 2] * b[column + 4] + a[row + 3] * b[column + 8] + a[row + 4] * b[column + 12]
		end
	end

	return out
end

local IDENTITY = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}

local function read_matrix(numbers, offset)
	local out = {}

	for i = 1, 16 do
		out[i] = numbers[offset + i - 1]
	end

	return out
end

local TRANSFORMS = {}

function TRANSFORMS.matrix(n)
	return read_matrix(n, 0)
end

function TRANSFORMS.translate(n)
	return {1, 0, 0, n[0], 0, 1, 0, n[1], 0, 0, 1, n[2], 0, 0, 0, 1}
end

function TRANSFORMS.scale(n)
	return {n[0], 0, 0, 0, 0, n[1], 0, 0, 0, 0, n[2], 0, 0, 0, 0, 1}
end

function TRANSFORMS.rotate(n)
	local length = math.sqrt(n[0] ^ 2 + n[1] ^ 2 + n[2] ^ 2)

	if length == 0 then return IDENTITY end

	local x, y, z = n[0] / length, n[1] / length, n[2] / length
	local c, s = math.cos(math.rad(n[3])), math.sin(math.rad(n[3]))
	local t = 1 - c
	return {
		t * x * x + c,
		t * x * y - s * z,
		t * x * z + s * y,
		0,
		t * x * y + s * z,
		t * y * y + c,
		t * y * z - s * x,
		0,
		t * x * z - s * y,
		t * y * z + s * x,
		t * z * z + c,
		0,
		0,
		0,
		0,
		1,
	}
end

-- {Data, Offset, Stride, Count} of every source of a mesh or skin by id. Data are numbers, or strings for names
local function read_sources(node)
	local sources = {}

	for _, source in ipairs(find_all(node, "source")) do
		local technique = find(source, "technique_common")
		local accessor = technique and find(technique, "accessor")
		local info = {
			Offset = accessor and tonumber(accessor.attrs.offset) or 0,
			Stride = accessor and tonumber(accessor.attrs.stride) or 1,
		}

		for _, child in ipairs(source.children) do
			if child.tag == "float_array" then
				info.Data, info.Size = dae.ParseNumbers(get_text(child))
			elseif child.tag == "Name_array" or child.tag == "IDREF_array" then
				info.Data = {}

				for name in get_text(child):gmatch("%S+") do
					info.Data[#info.Data + 1] = name
				end

				info.Size = #info.Data
			end
		end

		info.Count = accessor and tonumber(accessor.attrs.count) or info.Size
		sources[source.attrs.id] = info
	end

	return sources
end

local function read_inputs(node, sources, vertex_inputs)
	local inputs, stride = {}, 0

	local function add(semantic, source, offset, set)
		-- the lowest set of a semantic is the one that is used
		if not inputs[semantic] or set < inputs[semantic].Set then
			inputs[semantic] = {
				Source = assert(sources[get_id(source)], "missing source " .. source),
				Offset = offset,
				Set = set,
			}
		end
	end

	for _, input in ipairs(find_all(node, "input")) do
		local offset = tonumber(input.attrs.offset) or 0
		stride = math.max(stride, offset + 1)

		if input.attrs.semantic == "VERTEX" then
			for _, vertex_input in ipairs(vertex_inputs) do
				add(vertex_input.attrs.semantic, vertex_input.attrs.source, offset, -1)
			end
		else
			add(input.attrs.semantic, input.attrs.source, offset, tonumber(input.attrs.set) or 0)
		end
	end

	return inputs, stride
end

-- {Material = symbol, Inputs = {[semantic] = {Source, Offset}}, Indices, Stride, Corners, CornerCount}. Corners are three per
-- triangle, counter clockwise, and the index of an input at one is Indices[corner * Stride + Offset]
local function read_primitive(node, sources, vertex_inputs)
	local inputs, stride = read_inputs(node, sources, vertex_inputs)
	local lists = find_all(node, "p")

	for _, hole in ipairs(find_all(node, "ph")) do
		lists[#lists + 1] = find(hole, "p")
	end

	local texts = {}

	for i, list in ipairs(lists) do
		texts[i] = get_text(list)
	end

	local indices, index_count = dae.ParseNumbers(table.concat(texts, " "), int_array_t)
	local total = index_count / stride
	local corners = int_array_t(math.max(total * 3, 1))
	local count = 0

	local function add(a, b, c)
		corners[count], corners[count + 1], corners[count + 2] = a, b, c
		count = count + 3
	end

	if node.tag == "triangles" then
		for i = 0, total - 3, 3 do
			add(i, i + 1, i + 2)
		end
	else
		local sizes, size_count

		if node.tag == "polylist" then
			sizes, size_count = dae.ParseNumbers(get_text(find(node, "vcount")), int_array_t)
		else
			size_count = #texts
			sizes = int_array_t(size_count + 1)

			for i, text in ipairs(texts) do
				local _, numbers = dae.ParseNumbers(text, int_array_t)
				sizes[i - 1] = numbers / stride
			end
		end

		local first = 0

		for i = 0, size_count - 1 do
			for k = 0, sizes[i] - 3 do
				if node.tag ~= "tristrips" then
					add(first, first + k + 1, first + k + 2)
				elseif k % 2 == 0 then
					add(first + k, first + k + 1, first + k + 2)
				else
					add(first + k + 1, first + k, first + k + 2)
				end
			end

			first = first + sizes[i]
		end
	end

	return {
		Material = node.attrs.material,
		Inputs = inputs,
		Indices = indices,
		Stride = stride,
		Corners = corners,
		CornerCount = count,
	}
end

local function read_geometry(node)
	local mesh = find(node, "mesh")

	if not mesh then return {Name = node.attrs.name, Primitives = {}} end

	local sources = read_sources(mesh)
	local vertices = find(mesh, "vertices")
	local vertex_inputs = vertices and find_all(vertices, "input") or {}
	local primitives = {}

	for _, child in ipairs(mesh.children) do
		if TRIANGLE_TAGS[child.tag] then
			primitives[#primitives + 1] = read_primitive(child, sources, vertex_inputs)
		end
	end

	return {Name = node.attrs.name, Primitives = primitives}
end

-- {Geometry = id, BindShape, Joints = {name}, InverseBind = {matrix}, Offsets, JointIndices, Weights}. The influences of
-- vertex i are Offsets[i] up to Offsets[i + 1]
local function read_controller(node)
	local skin = find(node, "skin")

	if not skin then
		local morph = find(node, "morph")
		return {Geometry = morph and get_id(morph.attrs.source)}
	end

	local sources = read_sources(skin)
	local joint_inputs = read_inputs(find(skin, "joints"), sources, {})
	local weights_node = find(skin, "vertex_weights")
	local inputs, stride = read_inputs(weights_node, sources, {})
	local bind_shape = find(skin, "bind_shape_matrix")
	local matrices = joint_inputs.INV_BIND_MATRIX.Source
	local inverse_bind = {}

	for i = 1, #joint_inputs.JOINT.Source.Data do
		inverse_bind[i] = read_matrix(matrices.Data, matrices.Offset + (i - 1) * matrices.Stride)
	end

	local counts, vertex_count = dae.ParseNumbers(get_text(find(weights_node, "vcount")), int_array_t)
	local values = dae.ParseNumbers(get_text(find(weights_node, "v")), int_array_t)
	local offsets = int_array_t(vertex_count + 1)

	for i = 0, vertex_count - 1 do
		offsets[i + 1] = offsets[i] + counts[i]
	end

	local influence_count = offsets[vertex_count]
	local joint_indices = int_array_t(influence_count + 1)
	local weights = double_array_t(influence_count + 1)
	local source = inputs.WEIGHT.Source

	for i = 0, influence_count - 1 do
		joint_indices[i] = values[i * stride + inputs.JOINT.Offset]
		weights[i] = source.Data[source.Offset + values[i * stride + inputs.WEIGHT.Offset] * source.Stride]
	end

	return {
		Geometry = get_id(skin.attrs.source),
		BindShape = bind_shape and read_matrix(dae.ParseNumbers(get_text(bind_shape)), 0) or IDENTITY,
		Joints = joint_inputs.JOINT.Source.Data,
		InverseBind = inverse_bind,
		Offsets = offsets,
		JointIndices = joint_indices,
		Weights = weights,
	}
end

-- {Color = {r, g, b, a}, Texture = image id} of the diffuse part of an effect
local function read_effect(node)
	local out = {}
	local profile = find(node, "profile_COMMON")

	if not profile then return out end

	local params = {}
	local technique = find(profile, "technique")

	for _, owner in ipairs{node, profile, technique} do
		for _, param in ipairs(find_all(owner, "newparam")) do
			params[param.attrs.sid] = param
		end
	end

	for _, shading in ipairs(technique.children) do
		local diffuse = shading.children and find(shading, "diffuse")
		local color = diffuse and find(diffuse, "color")
		local texture = diffuse and find(diffuse, "texture")

		if color then
			local n = dae.ParseNumbers(get_text(color))
			out.Color = {n[0], n[1], n[2], n[3]}
		end

		if texture then
			-- a texture names a sampler, which names a surface, which names an image; some files leave out steps
			local name = texture.attrs.texture

			while params[name] do
				local param = params[name]
				params[name] = nil
				local sampler = find(param, "sampler2D")
				local surface = find(param, "surface")
				local instance = sampler and find(sampler, "instance_image")

				if instance then
					name = get_id(instance.attrs.url)
				elseif sampler then
					name = get_text(find(sampler, "source"))
				elseif surface then
					name = get_text(find(surface, "init_from"))
				end
			end

			out.Texture = name
		end
	end

	return out
end

function dae.Decode(str)
	local root

	for _, node in ipairs(xml.Decode(str).children) do
		if node.tag == "COLLADA" then root = node end
	end

	assert(root, "not a collada file")
	local libraries = {}

	for _, node in ipairs(root.children) do
		if node.tag:starts_with("library_") then
			libraries[node.tag] = libraries[node.tag] or {}

			for _, child in ipairs(node.children) do
				table.insert(libraries[node.tag], child)
			end
		end
	end

	local function read_library(name, read)
		local out = {}

		for _, node in ipairs(libraries["library_" .. name] or {}) do
			if node.attrs and node.attrs.id then out[node.attrs.id] = read(node) end
		end

		return out
	end

	local asset = find(root, "asset")
	local up_axis = asset and find(asset, "up_axis")
	local unit = asset and find(asset, "unit")
	local out = {
		UpAxis = up_axis and get_text(up_axis) or "Y_UP",
		Unit = unit and tonumber(unit.attrs.meter) or 1,
		HasAnimations = libraries.library_animations ~= nil,
		Geometries = read_library("geometries", read_geometry),
		Controllers = read_library("controllers", read_controller),
		Images = read_library("images", function(node)
			local source = find(node, "init_from")
			return source and
				(
					find(source, "ref") and
					get_text(find(source, "ref")) or
					get_text(source)
				)
		end),
		Nodes = {},
	}
	local effects = read_library("effects", read_effect)
	out.Materials = read_library("materials", function(node)
		local instance = find(node, "instance_effect")
		local effect = instance and effects[get_id(instance.attrs.url)] or {}
		return {
			Name = node.attrs.name or node.attrs.id,
			Color = effect.Color,
			Texture = effect.Texture and out.Images[effect.Texture],
		}
	end)
	local library_nodes = {}

	local function index_nodes(node)
		if node.attrs and node.attrs.id then library_nodes[node.attrs.id] = node end

		for _, child in ipairs(node.children or {}) do
			if child.tag == "node" then index_nodes(child) end
		end
	end

	for _, node in ipairs(libraries.library_nodes or {}) do
		index_nodes(node)
	end

	-- Nodes is {Id, Sid, Name, IsJoint, Parent = index or nil, Matrix, Instances}, parents before their children
	local function visit(node, parent)
		local index = #out.Nodes + 1
		local info = {
			Id = node.attrs.id,
			Sid = node.attrs.sid,
			Name = node.attrs.name or node.attrs.id or node.attrs.sid or "node " .. index,
			IsJoint = node.attrs.type == "JOINT",
			Parent = parent,
			Matrix = IDENTITY,
			Instances = {},
		}
		out.Nodes[index] = info

		for _, child in ipairs(node.children) do
			if TRANSFORMS[child.tag] then
				info.Matrix = dae.Multiply(info.Matrix, TRANSFORMS[child.tag](dae.ParseNumbers(get_text(child))))
			elseif child.tag == "instance_geometry" or child.tag == "instance_controller" then
				local instance = {Skeletons = {}, Materials = {}}
				instance[child.tag == "instance_geometry" and "Geometry" or "Controller"] = get_id(child.attrs.url)

				for _, skeleton in ipairs(find_all(child, "skeleton")) do
					table.insert(instance.Skeletons, (get_id(get_text(skeleton))))
				end

				local bind = find(child, "bind_material")
				local technique = bind and find(bind, "technique_common")

				for _, material in ipairs(technique and find_all(technique, "instance_material") or {}) do
					instance.Materials[material.attrs.symbol] = get_id(material.attrs.target)
				end

				table.insert(info.Instances, instance)
			elseif child.tag == "node" then
				visit(child, index)
			elseif child.tag == "instance_node" then
				visit(
					assert(library_nodes[get_id(child.attrs.url)], "missing node " .. child.attrs.url),
					index
				)
			end
		end
	end

	local scene = find(root, "scene")
	local instance = scene and find(scene, "instance_visual_scene")
	local scene_id = instance and get_id(instance.attrs.url)

	for _, visual_scene in ipairs(libraries.library_visual_scenes or {}) do
		if visual_scene.attrs.id == scene_id or not scene_id then
			index_nodes(visual_scene)

			for _, node in ipairs(find_all(visual_scene, "node")) do
				visit(node)
			end

			break
		end
	end

	return out
end

function dae.Load(path)
	return dae.Decode(assert(vfs.Read(path) or fs.read_file(path), "cannot read " .. path))
end

return dae
