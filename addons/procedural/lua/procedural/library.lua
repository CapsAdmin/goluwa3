local assets = import("goluwa/assets.lua")
local Material = import("goluwa/render3d/material/material.lua")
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

	function self.Build(name, config)
		local resolved, generator = self.Resolve(name, config)
		local key = name .. serialize(resolved)
		local parts = self.cache[key]

		if parts then return parts end

		parts = generator.build(resolved, Random.New(resolved.seed))
		assert(parts[1], name .. " made nothing")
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
		local out = {
			textures = {},
			material = table.copy(definition.material),
			back = definition.back,
		}
		out.material.Grime = step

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
