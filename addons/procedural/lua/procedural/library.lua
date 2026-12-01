local ffi = require("ffi")
local assets = import("goluwa/assets.lua")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local codec = import("goluwa/codec.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local convex_hull = import("goluwa/physics/convex_hull.lua")
local lz4 = import("goluwa/codecs/lz4.lua")
local weathering_bake = import("goluwa/render3d/model/weathering_bake.lua")
local textures = import("lua/procedural/textures.lua")
local Random = import("lua/procedural/random.lua")
local library = {}
local TEXTURE_KEYS = {
	albedo = "AlbedoTexture",
	normal = "NormalTexture",
	roughness = "RoughnessTexture",
	transmission = "TransmissionTexture",
	albedo2 = "Albedo2Texture",
	normal2 = "Normal2Texture",
	blend = "BlendTexture",
}

local function serialize(value)
	if type(value) ~= "table" then return tostring(value) end

	local keys = {}

	for key in pairs(value) do
		keys[#keys + 1] = key
	end

	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)

	local out = {}

	for i, key in ipairs(keys) do
		out[i] = tostring(key) .. "=" .. serialize(value[key])
	end

	return "{" .. table.concat(out, ",") .. "}"
end

library.Serialize = serialize
local MODEL_CACHE = "storage/cache/procedural_models/"
-- engine code that decides the vertex data a generator ends up with, besides the generators themselves
local ENGINE_SOURCES = {
	"goluwa/render3d/gbuffer/vertex_layout.lua",
	"goluwa/render3d/gbuffer/vertex_math.lua",
	"goluwa/render3d/scatter/vegetation_pivots.lua",
	"goluwa/render3d/model/weathering_bake.lua",
	"goluwa/physics/convex_hull.lua",
}
local PART_KEYS = {mesh = true, material = true}

local function u32(value)
	return string.char(
		value % 256,
		math.floor(value / 256) % 256,
		math.floor(value / 65536) % 256,
		math.floor(value / 16777216) % 256
	)
end

local function source_hash(namespace)
	local paths = {}

	for _, root in ipairs{"addons/procedural/lua/", "addons/" .. namespace .. "/lua/"} do
		for _, path in ipairs(assert(fs.get_files_recursive(root))) do
			if path:sub(-4) == ".lua" then paths[#paths + 1] = path end
		end
	end

	table.sort(paths)

	for _, path in ipairs(ENGINE_SOURCES) do
		paths[#paths + 1] = path
	end

	local text = {}

	for i, path in ipairs(paths) do
		text[i] = path .. "\0" .. assert(fs.read_file(path))
	end

	return crypto.SHA1(table.concat(text, "\0"))
end

-- a built model as its packed vertex and index arrays, polygon settings, material names and collision hulls; nil when
-- a part holds something else (the model is then rebuilt every time)
local function encode_model(namespace, parts)
	local header = {parts = {}}
	local blobs, size = {}, 0

	local function add(pointer, bytes)
		local offset = size
		blobs[#blobs + 1] = ffi.string(pointer, bytes)
		size = size + bytes
		return offset
	end

	for i, part in ipairs(parts) do
		for key in pairs(part) do
			if not PART_KEYS[key] then return nil end
		end

		local polygon, material = part.mesh, part.material:GetName()
		local packed = polygon.packed

		if not packed or material:sub(1, #namespace + 1) ~= namespace .. "/" then
			return nil
		end

		local index_size = ffi.sizeof(packed.indices) / packed.index_count
		header.parts[i] = {
			material = material:sub(#namespace + 2),
			name = polygon:GetName(),
			vertex_count = packed.vertex_count,
			index_count = packed.index_count,
			index_type = index_size == 2 and "uint16_t" or "uint32_t",
			vertex_offset = add(packed.vertices, packed.vertex_count * vertex_layout.Stride),
			index_offset = add(packed.indices, packed.index_count * index_size),
			bend_height = polygon:GetBendHeight(),
			root_chain = polygon:GetRootChain(),
			lod_level = polygon:GetLODLevel(),
			lod_distance = polygon:GetLODDistance(),
		}
	end

	if parts.physics then
		local children = {}

		for i, child in ipairs(parts.physics.children) do
			local p = child.Position
			children[i] = {hull = convex_hull.ToPlain(child.ConvexHull), position = {p.x, p.y, p.z}}
		end

		header.physics = {body = parts.physics.body, children = children}
	end

	local text = codec.Encode("luadata", header, true)
	local raw = u32(#text) .. text .. table.concat(blobs)
	local compressed, size = lz4.EncodeBlock(ffi.cast("const uint8_t *", raw), #raw)
	return u32(#raw) .. ffi.string(compressed, size)
end

function library.New(namespace)
	local self = {
		namespace = namespace,
		generators = {},
		materials = {},
		models = {},
		presets = {},
		cache = {},
		Random = Random,
		textures = textures,
		Serialize = serialize,
	}

	function self.AddGenerator(name, generator)
		assert(
			generator.category and generator.defaults and generator.build,
			name .. " needs a category, defaults and build"
		)
		generator.defaults.seed = generator.defaults.seed or 1
		self.generators[name] = generator
	end

	function self.Resolve(name, config)
		local generator = self.generators[name]

		if not generator then
			error(("unknown %s generator %s"):format(namespace, tostring(name)), 3)
		end

		local out = {}

		for key, value in pairs(generator.defaults) do
			out[key] = value
		end

		for key, value in pairs(config or {}) do
			if generator.defaults[key] == nil then
				error(("unknown %s key %s"):format(name, tostring(key)), 3)
			end

			out[key] = value
		end

		return out, generator
	end

	local function decode_model(file)
		local s1, s2, s3, s4 = file:byte(1, 4)
		local data = lz4.DecodeBlock(
			ffi.cast("const uint8_t *", file) + 4,
			0,
			#file - 4,
			s1 + s2 * 256 + s3 * 65536 + s4 * 16777216
		)
		local length = data[0] + data[1] * 256 + data[2] * 65536 + data[3] * 16777216
		local header = assert(codec.Decode("luadata", ffi.string(data + 4, length)))
		local blob = data + 4 + length
		local parts = {}

		for i, info in ipairs(header.parts) do
			local vertices = vertex_layout.ArrayType(info.vertex_count)
			ffi.copy(vertices, blob + info.vertex_offset, info.vertex_count * vertex_layout.Stride)
			local indices = ffi.new(info.index_type .. "[?]", info.index_count)
			ffi.copy(indices, blob + info.index_offset, ffi.sizeof(indices))
			local polygon = Polygon3D.New()
			polygon:UploadVertexArray(vertices, info.vertex_count, indices, info.index_count, true)
			polygon:SetBendHeight(info.bend_height)
			polygon:SetRootChain(info.root_chain)
			polygon:SetLODLevel(info.lod_level)
			polygon:SetLODDistance(info.lod_distance)

			if info.name then polygon:SetName(info.name) end

			local material = info.material
			local base, percent = material:match("^(.*)_age(%d+)$")

			if not self.materials[material] and base then
				material = self.GetMaterial(base, tonumber(percent) / 100)
			else
				material = self.GetMaterial(material)
			end

			parts[i] = {mesh = polygon, material = material}
		end

		if header.physics then
			local children = {}

			for i, child in ipairs(header.physics.children) do
				local p = child.position
				children[i] = {
					ConvexHull = convex_hull.FromPlain(child.hull),
					Position = Vec3(p[1], p[2], p[3]),
				}
			end

			parts.physics = {children = children, body = header.physics.body}
		end

		return parts
	end

	-- built models are cached on disk under the generator, its resolved config and the sources that build it
	function self.Build(name, config)
		local resolved, generator = self.Resolve(name, config)
		local key = name .. serialize(resolved)
		local parts = self.cache[key]

		if parts then return parts end

		self.source_hash = self.source_hash or source_hash(namespace)
		local hash = crypto.SHA1(self.source_hash .. key):gsub(".", function(c)
			return ("%02x"):format(c:byte())
		end)
		local path = MODEL_CACHE .. namespace .. "/" .. hash .. ".bin"
		local data = fs.read_file(path)

		if data then
			parts = decode_model(data)
		else
			parts = generator.build(resolved, Random.New(resolved.seed))
			assert(parts[1], name .. " made nothing")
			-- the parts that weather are baked together, so seams between them collect grime, then uploaded again
			local weathering = {}

			for _, part in ipairs(parts) do
				if part.mesh.packed and part.material.Grime > 0 then
					weathering[#weathering + 1] = part.mesh
				end
			end

			if weathering[1] then
				local packed = {}

				for i, polygon in ipairs(weathering) do
					local p = polygon.packed
					packed[i] = {
						vertices = p.vertices,
						vertex_count = p.vertex_count,
						indices = p.indices,
						index_count = p.index_count,
					}
				end

				weathering_bake.BakeModel(packed)

				for i, polygon in ipairs(weathering) do
					local p = packed[i]
					polygon:UploadVertexArray(p.vertices, p.vertex_count, p.indices, p.index_count, true)
				end
			end

			local encoded = encode_model(namespace, parts)

			if encoded then
				assert(fs.create_directory_recursive(MODEL_CACHE .. namespace))
				assert(fs.write_file(path, encoded))
			end
		end

		self.cache[key] = parts
		return parts
	end

	function self.GetTexturePath(name, channel)
		return "textures/" .. namespace .. "/" .. name .. "_" .. channel .. ".lua"
	end

	function self.GetMaterialPath(name)
		return "materials/" .. namespace .. "/" .. name .. ".lua"
	end

	function self.AddMaterial(name, definition)
		self.materials[name] = definition

		if next(definition.textures) then
			for _, channel in ipairs{"albedo", "normal", "roughness"} do
				assert(definition.textures[channel], name .. " has no " .. channel .. " map")
			end
		end

		for channel, texture in pairs(definition.textures) do
			assert(TEXTURE_KEYS[channel], "unknown texture channel " .. channel)
			textures.Register(self.GetTexturePath(name, channel), texture[1], (channel:gsub("2$", "")), texture[2])
		end

		local material
		assets.RegisterVirtualAsset(
			self.GetMaterialPath(name),
			{
				category = "materials",
				kind = "lua",
				load = function()
					if material then return material end

					local config = {}

					for key, value in pairs(definition.material) do
						config[key] = value
					end

					for channel in pairs(definition.textures) do
						config[TEXTURE_KEYS[channel]] = assets.GetTexture(self.GetTexturePath(name, channel))
					end

					if definition.back then
						config.BackMaterial = self.GetMaterial(definition.back)
					end

					material = Material.New(config)
					material:SetName(namespace .. "/" .. name)
					return material
				end,
			}
		)
	end

	self.aging = {}

	function self.AddAging(kind, age_config)
		self.aging[kind] = age_config
	end

	function self.GetAgedMaterialName(name, age)
		local step = math.floor(age * 4 + 0.5) / 4

		if step == 0 then return name end

		local variant = ("%s_age%d"):format(name, step * 100)

		if self.materials[variant] then return variant end

		local definition = self.materials[name]
		local aged = {}
		local out = {textures = {}, material = definition.material, back = definition.back}

		for channel, texture in pairs(definition.textures) do
			local kind, config = texture[1], texture[2]

			if not aged[config] then
				local age_config = self.aging[kind]
				aged[config] = age_config and
					age_config(table.copy(config), step, textures.kinds[kind].defaults) or
					config
			end

			out.textures[channel] = {kind, aged[config]}
		end

		self.AddMaterial(variant, out)
		return variant
	end

	function self.GetMaterial(name, age)
		assert(self.materials[name], ("unknown %s material %s"):format(namespace, tostring(name)))

		if age and age > 0 then name = self.GetAgedMaterialName(name, age) end

		return assets.GetMaterial(self.GetMaterialPath(name))
	end

	function self.RegisterModel(path, name, config)
		self.Resolve(name, config)
		self.models[path] = {generator = name, config = config}
		assets.RegisterVirtualAsset(
			path,
			{
				category = "models",
				kind = "lua",
				load = function()
					return {
						name = path:match("([^/]+)%.lua$"),
						kind = "procedural_model",
						generator = name,
						weathering = self.Resolve(name, config).age,
						create_primitives = function(options)
							local merged = {}

							for key, value in pairs(config) do
								merged[key] = value
							end

							for key, value in pairs(options or {}) do
								merged[key] = value
							end

							local parts = self.Build(name, merged)
							local lods = self.generators[name].lods

							if not lods then return parts end

							parts = table.shallow_copy(parts)

							for level = 1, lods do
								merged.lod = level

								for _, part in ipairs(self.Build(name, merged)) do
									parts[#parts + 1] = part
								end
							end

							return parts
						end,
					}
				end,
			}
		)
		return path
	end

	function self.GetModelPath(category, preset)
		return "models/" .. namespace .. "/" .. category .. "/" .. preset .. ".lua"
	end

	function self.AddPreset(category, preset, generator, config)
		self.presets[category] = self.presets[category] or {}
		self.presets[category][preset] = {generator = generator, config = config or {}}
	end

	function self.RegisterAll()
		for category, presets in pairs(self.presets) do
			for preset, entry in pairs(presets) do
				self.RegisterModel(self.GetModelPath(category, preset), entry.generator, entry.config)
			end
		end
	end

	function self.GetModelPaths(category)
		local out = {}

		for preset in pairs(self.presets[category] or {}) do
			out[#out + 1] = self.GetModelPath(category, preset)
		end

		table.sort(out)
		return out
	end

	return self
end

return library
