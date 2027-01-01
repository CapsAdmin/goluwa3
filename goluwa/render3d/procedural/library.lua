local assets = import("goluwa/assets.lua")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local Material = import("goluwa/render3d/material/material.lua")
local model_file = import("goluwa/render3d/model/file.lua")
local cluster_lod = import("goluwa/render3d/model/cluster_lod/cluster_lod.lua")
local planar_card = import("goluwa/render3d/vfx/planar_card.lua")
local textures = import("goluwa/render3d/procedural/textures.lua")
local source_version = import("goluwa/source_version.lua")
local resource = import("goluwa/resource.lua")
local vfs = import("goluwa/vfs.lua")
local Random = import("goluwa/math/random.lua")
local library = {}
local TEXTURE_KEYS = {
	albedo = "AlbedoTexture",
	normal = "NormalTexture",
	roughness = "RoughnessTexture",
	transmission = "TransmissionTexture",
	albedo2 = "Albedo2Texture",
	normal2 = "Normal2Texture",
	blend = "BlendTexture",
	height = "HeightTexture",
	wrinkle_slope = "WrinkleSlopeTexture",
	wrinkle_hollow = "WrinkleHollowTexture",
}
local MODEL_CACHE = "storage/cache/procedural_models/"
local BASE_SOURCES = {
	"goluwa/render3d/procedural/library.lua",
	"goluwa/render3d/model/mesh_builder.lua",
	"goluwa/render3d/model/iso_surface.lua",
	"goluwa/render/lua_program.lua",
	"goluwa/render/lua_compute.lua",
	"goluwa/physics/collision_builder.lua",
	"goluwa/math/random.lua",
	"goluwa/render3d/model/file.lua",
	"goluwa/render3d/gbuffer/vertex_layout.lua",
	"goluwa/render3d/gbuffer/vertex_math.lua",
	"goluwa/render3d/scatter/vegetation_pivots.lua",
	"goluwa/physics/convex_hull.lua",
}
local CARD_SOURCES = {
	"goluwa/render3d/vfx/planar_card.lua",
	"goluwa/render3d/tools/forward_preview.lua",
	"goluwa/render/cutout_texture.lua",
	"goluwa/render/cutout_pixels.lua",
	"goluwa/render/texture_compress.lua",
}

-- deletes all but the newest models of a generator
local function prune(directory, keep)
	local files = {}

	for _, name in ipairs(fs.get_files(directory) or {}) do
		local attributes = fs.get_attributes(directory .. name)
		files[#files + 1] = {path = directory .. name, time = attributes and attributes.last_modified or 0}
	end

	table.sort(files, function(a, b)
		return a.time > b.time
	end)

	for i = keep + 1, #files do
		fs.remove_file(files[i].path)
	end
end

local PART_KEYS = {mesh = true, material = true, planar_card = true}
local libraries = {}
local building = {}
local cache_files = setmetatable({}, {__mode = "k"})

-- the file of a model as a string, or nil and why it cannot be written. has_morphs is that of model_file.Serialize
local function serialize_model(namespace, parts, extra, has_morphs)
	local meshes = {}

	for i, part in ipairs(parts) do
		for key in pairs(part) do
			if not PART_KEYS[key] then return nil, "a part has " .. tostring(key) end
		end

		local polygon, material = part.mesh, part.material

		if not model_file.GetGeometry(polygon) then
			return nil, "a mesh has no geometry left"
		end

		local name = material:GetName()

		if material.procedural_recipe then
			meshes[i] = {polygon = polygon, material = material.procedural_recipe}
		elseif name:sub(1, #namespace + 1) == namespace .. "/" then
			meshes[i] = {polygon = polygon, material = name:sub(#namespace + 2)}
		else
			return nil, "a material is not one of the library: " .. tostring(name)
		end
	end

	return model_file.Serialize(
		{
			meshes = meshes,
			physics = parts.physics,
			skeleton = parts.skeleton,
			extra = extra,
		},
		has_morphs
	)
end

-- returns false and why if it cannot be
local function write_model(namespace, path, parts, extra)
	local data, reason = serialize_model(namespace, parts, extra)

	if not data then return false, reason end

	assert(fs.create_directory_recursive(path:match("^(.*/)")))
	assert(fs.write_file(path, data))

	for _, part in ipairs(parts) do
		cache_files[part.mesh] = {namespace = namespace, path = path, parts = parts, extra = extra}
	end

	return true
end

cluster_lod.OnBuilt(function(polygon)
	local entry = cache_files[polygon]

	if entry then
		write_model(entry.namespace, entry.path, entry.parts, entry.extra)
	end
end)

planar_card.OnBaked(function(model_path, config, polygon, material, files)
	for _, owner in pairs(libraries) do
		if owner.models[model_path] then
			owner.StoreCard(model_path, config, polygon, material, files)
			return
		end
	end
end)

-- stands in for a material on a thread that only makes models, where there are no textures: what write_model and the generators ask for
local PlainMaterial = {}
PlainMaterial.__index = PlainMaterial

function PlainMaterial:GetName()
	return self.name
end

function PlainMaterial:GetStrand()
	return self.strand
end

-- module is what the library is imported as, for those whose models can be made on another thread (background.lua)
function library.New(namespace, module)
	local self = {
		module = module,
		namespace = namespace,
		generators = {},
		materials = {},
		material_kinds = {},
		models = {},
		presets = {},
		cache = {},
		Random = Random,
		textures = textures,
	}
	libraries[namespace] = self

	-- keep of a generator is how many of its models stay in the cache, all without it
	function self.AddGenerator(name, generator)
		assert(
			generator.category and generator.defaults and generator.build,
			name .. " needs a category, defaults and build"
		)
		generator.defaults.seed = generator.defaults.seed or 1
		generator.sources = {}

		for i, path in ipairs(BASE_SOURCES) do
			generator.sources[i] = path
		end

		generator.sources[#generator.sources + 1] = source_version.GetPath(generator.build)

		-- files that the build reads its data from
		for _, path in ipairs(generator.data or {}) do
			generator.sources[#generator.sources + 1] = path
		end

		-- files that may have to be downloaded, the generator named fallback is used without them
		if generator.assets then
			assert(generator.fallback, name .. " needs a fallback for when its assets are missing")

			for _, path in ipairs(generator.assets) do
				generator.sources[#generator.sources + 1] = path
			end
		end

		self.generators[name] = generator
	end

	local function get_missing_assets(name)
		local missing = {}

		for _, path in ipairs(self.generators[name].assets or {}) do
			if not vfs.IsFile(path) then missing[#missing + 1] = path end
		end

		return missing
	end

	-- calls done when what the generator needs is there, or cannot be had
	function self.PrepareAssets(name, done)
		local missing = get_missing_assets(name)
		local left = #missing

		if left == 0 then return done() end

		local function finish()
			left = left - 1

			if left == 0 then done() end
		end

		for _, path in ipairs(missing) do
			resource.Download(path):Then(finish):Catch(function(reason)
				wlog(
					"%s %s is replaced by %s: %s",
					namespace,
					name,
					self.generators[name].fallback,
					reason
				)
				finish()
			end)
		end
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

	function self.GetVersion(name)
		return source_version.Get(self.generators[name].sources)
	end

	-- update(material, data) changes one that build made to other data, for those that NewMaterial makes
	function self.AddMaterialKind(kind, build, update)
		local sources = {}

		for i, path in ipairs(BASE_SOURCES) do
			sources[i] = path
		end

		sources[#sources + 1] = source_version.GetCaller(2)
		self.material_kinds[kind] = {build = build, update = update, made = {}, sources = sources}
	end

	self.AddMaterialKind("planar_card", function(data)
		return planar_card.CreateMaterial(planar_card.LoadTexture(data.albedo, true), planar_card.LoadTexture(data.normal, false))
	end)

	local function material_version(material)
		local recipe = material.procedural_recipe

		if recipe then
			return source_version.Get(self.material_kinds[recipe.kind].sources)
		end

		local definition = self.materials[material:GetName():sub(#namespace + 2)]
		local paths = {definition.source}

		for _, texture in pairs(definition.textures) do
			for _, path in ipairs(textures.kinds[texture[1]].sources) do
				paths[#paths + 1] = path
			end
		end

		return source_version.Get(paths)
	end

	local function card_version(parts)
		local versions = {source_version.Get(CARD_SOURCES)}

		for _, part in ipairs(parts) do
			if not part.planar_card then
				versions[#versions + 1] = material_version(part.material)
			end
		end

		table.sort(versions)
		return crypto.CRC32(table.concat(versions, ","))
	end

	function self.StoreCard(model_path, config, polygon, material, files)
		local parts = self.Build(self.models[model_path].generator, self.GetModelConfig(model_path, config))
		local entry = cache_files[parts[1].mesh]

		if not entry or parts.has_planar_card then return end

		local base = entry.path:gsub("%.mesh$", "")
		local data = {albedo = base .. "_card_albedo.dds", normal = base .. "_card_normal.dds"}
		assert(fs.write_file(data.albedo, files.albedo))
		assert(fs.write_file(data.normal, files.normal))
		material.procedural_recipe = {kind = "planar_card", data = data}
		parts[#parts + 1] = {mesh = polygon, material = material, planar_card = true}
		parts.has_planar_card = true
		entry.extra.card_version = card_version(parts)
		write_model(namespace, entry.path, parts, entry.extra)
	end

	function self.MakeMaterial(kind, data)
		local entry = self.material_kinds[kind]
		local key = table.serialize_sorted(data)

		if not entry.made[key] then
			local material = entry.build(data)
			material.procedural_recipe = {kind = kind, data = data}
			material.procedural_library = self
			entry.made[key] = material
		end

		return entry.made[key]
	end

	-- one that nothing else shares, which UpdateMaterial can change again and again
	function self.NewMaterial(kind, data)
		return self.material_kinds[kind].build(data)
	end

	function self.UpdateMaterial(material, kind, data)
		self.material_kinds[kind].update(material, data)
	end

	local function read_material(material)
		if type(material) == "table" then return self.GetMaterial(material) end

		local base, percent = material:match("^(.*)_age(%d+)$")

		if not self.materials[material] and base then
			return self.GetMaterial(base, tonumber(percent) / 100)
		end

		return self.GetMaterial(material)
	end

	local function is_current(extra, key)
		if not extra or extra.key ~= key then return false end

		for id, version in pairs(extra.versions) do
			local namespace, name = id:match("^(.-):(.+)$")
			local owner = libraries[namespace]
			local outline = name:match("^outline/(.+)$")

			if outline then
				if
					not owner or
					not owner.materials[outline] or
					owner.GetOutlineVersion(outline) ~= version
				then
					return false
				end
			elseif not owner or not owner.generators[name] or owner.GetVersion(name) ~= version then
				return false
			end
		end

		return true
	end

	-- data is a string or a blob, see model_file.Read. wait is called now and then if there is one, and can let the game go on
	local function read_model(data, key, wait)
		-- one from another thread is as new as this
		local is_compatible, header, header_length = true

		if type(data) == "string" then
			is_compatible, header, header_length = model_file.IsCompatible(data)
		end

		if not is_compatible then return nil end

		local reader
		header, reader = model_file.Read(data, header, header_length)

		if not is_current(header.extra, key) then return nil end

		local parts = {}
		local chains = {}
		local skins = {}
		local card

		for _, info in ipairs(header.meshes) do
			if type(info.material) == "table" and info.material.kind == "planar_card" then
				card = info
			else
				local polygon = reader.Polygon(info)
				local chain = polygon:GetRootChain()

				if info.skin then
					local skin = skins[info.skin]

					if not skin then
						skin = reader.Skin(header.skins[info.skin], wait)
						skins[info.skin] = skin

						-- all that a rig would have to do with it when it is seen
						if wait then
							local skinning = import("goluwa/render3d/animation/skinning.lua")
							local ranges, entries, total, count = reader.Morph(header.skins[info.skin])

							if ranges then
								skinning.SetMorphData(skin, count, ranges, entries, total, wait)
							end

							skinning.GetBoneBuffer(skin, info.vertex_count)
							wait()
						end
					end

					polygon.Skin = skin
				end

				if chain then
					local chain_key = table.serialize_sorted(chain)
					chains[chain_key] = chains[chain_key] or chain
					polygon:SetRootChain(chains[chain_key])
				end

				parts[#parts + 1] = {mesh = polygon, material = read_material(info.material)}

				if wait then wait() end
			end
		end

		if
			card and
			header.extra.card_version == card_version(parts)
			and
			fs.is_file(card.material.data.albedo) and
			fs.is_file(card.material.data.normal)
		then
			parts[#parts + 1] = {
				mesh = reader.Polygon(card),
				material = read_material(card.material),
				planar_card = true,
			}
			parts.has_planar_card = true
		end

		if header.physics then parts.physics = reader.Physics(header.physics) end

		if header.skeleton then parts.skeleton = reader.Skeleton(header.skeleton) end

		parts.cloth = header.extra.cloth
		-- whatever the generator has to say about it
		parts.info = header.extra.info
		local anchors = header.extra.anchors

		if anchors then
			if anchors.root_chain then
				local chain_key = table.serialize_sorted(anchors.root_chain)
				anchors.root_chain = chains[chain_key] or anchors.root_chain
			end

			parts.anchors = anchors
		end

		return parts, header.extra
	end

	local function note_use(id, version)
		for _, used in ipairs(building) do
			used[id] = version
		end
	end

	local function get_cache_path(name, key)
		return MODEL_CACHE .. namespace .. "/" .. name .. "/" .. crypto.SHA1Hex(key) .. model_file.Extension
	end

	-- makes a model anew. Returns its parts and which versions of the generators are in it
	local function make(name, resolved, generator)
		local used = {[namespace .. ":" .. name] = self.GetVersion(name)}
		building[#building + 1] = used
		local ok, result = xpcall(generator.build, debug.traceback, resolved, Random.New(resolved.seed))
		building[#building] = nil

		if not ok then error(result, 0) end

		assert(result[1], name .. " made nothing")
		return result, used
	end

	local function get_extra(key, parts, used)
		return {
			key = key,
			versions = used,
			anchors = parts.anchors,
			cloth = parts.cloth,
			info = parts.info,
		}
	end

	-- for a thread that hands a model to another one: the file of a model as a string, with its flexes as the gpu has them, for Adopt. That
	-- of a draft is not written to the disk
	function self.GetData(name, config, is_draft)
		local resolved, generator = self.Resolve(name, config)
		local key = table.serialize_sorted(resolved)
		local path = get_cache_path(name, key)
		local data = fs.read_file(path)
		local parts, extra

		if data then parts, extra = read_model(data, key) end

		if not parts then
			local used
			parts, used = make(name, resolved, generator)
			extra = get_extra(key, parts, used)

			if not is_draft and write_model(namespace, path, parts, extra) and generator.keep then
				prune(path:match("^(.*/)"), generator.keep)
			end
		end

		return assert(serialize_model(namespace, parts, extra, true))
	end

	-- drafts are the models of someone who is still changing things. Only the last ones of a generator are remembered, as nobody goes back to the others
	local drafts = {}
	local MOST_DRAFTS = 4

	local function forget(memory_key)
		local parts = self.cache[memory_key]
		self.cache[memory_key] = nil
		local model_loader = import.loaded["goluwa/render3d/model/loader.lua"]

		if not (parts and model_loader) then return end

		for key, model in pairs(model_loader.model_cache) do
			if model[1] and model[1].mesh == parts[1].mesh then
				model_loader.model_loads:Forget(key)

				break
			end
		end
	end

	-- takes what GetData returned on another thread, as {ptr, len}, so that Build has it at once. wait is called again and again and can let the
	-- game go on
	function self.Adopt(name, config, blob, is_draft, wait)
		local key = table.serialize_sorted((self.Resolve(name, config)))
		local memory_key = name .. "\n" .. key

		if self.cache[memory_key] then return end

		local parts, extra = read_model(blob, key, wait)

		-- the sources were changed since
		if not parts or self.cache[memory_key] then return end

		if parts.skeleton and parts.skeleton.Flex then
			local meshes = {}

			for i, part in ipairs(parts) do
				meshes[i] = part.mesh
			end

			import("goluwa/render3d/animation/face.lua").Prepare(meshes, parts.skeleton)
			wait()
		end

		self.cache[memory_key] = parts

		if is_draft then
			drafts[name] = drafts[name] or {}
			table.insert(drafts[name], memory_key)

			if #drafts[name] > MOST_DRAFTS then forget(table.remove(drafts[name], 1)) end
		else
			local path = get_cache_path(name, key)

			for _, part in ipairs(parts) do
				cache_files[part.mesh] = {namespace = namespace, path = path, parts = parts, extra = extra}
			end
		end
	end

	-- the parts of a model that is in memory, or nil
	function self.GetLoaded(name, config)
		return self.cache[name .. "\n" .. table.serialize_sorted((self.Resolve(name, config)))]
	end

	function self.HasAssets(name)
		return get_missing_assets(name)[1] == nil
	end

	-- one that is a draft is not written to the disk
	function self.Build(name, config, is_draft)
		local resolved, generator = self.Resolve(name, config)
		local is_missing = get_missing_assets(name)[1] ~= nil

		if is_missing then return self.Build(generator.fallback) end

		local key = table.serialize_sorted(resolved)
		local memory_key = name .. "\n" .. key
		local id = namespace .. ":" .. name
		local version = self.GetVersion(name)
		note_use(id, version)
		local parts = self.cache[memory_key]

		if parts then return parts end

		local path = get_cache_path(name, key)
		local data = fs.read_file(path)
		local extra

		if data then parts, extra = read_model(data, key) end

		if parts then
			for _, part in ipairs(parts) do
				cache_files[part.mesh] = {namespace = namespace, path = path, parts = parts, extra = extra}
			end
		else
			local used
			parts, used = make(name, resolved, generator)

			if is_draft then return parts end

			local is_written, reason = write_model(namespace, path, parts, get_extra(key, parts, used))

			if not is_written then
				logf("[procedural] %s is not cached and will be made again: %s\n", id, reason)
			elseif generator.keep then
				prune(path:match("^(.*/)"), generator.keep)
			end
		end

		self.cache[memory_key] = parts
		return parts
	end

	-- whether a model is there already, so that Build does not have to make it
	function self.IsCached(name, config)
		local resolved, generator = self.Resolve(name, config)

		if get_missing_assets(name)[1] then return self.IsCached(generator.fallback) end

		local key = table.serialize_sorted(resolved)

		if self.cache[name .. "\n" .. key] then return true end

		-- not all of it, which can be a hundred megabytes
		local header = model_file.ReadFileHeader(get_cache_path(name, key))
		return header ~= nil and is_current(header.extra, key)
	end

	-- to call when the data of a generator was changed: its models are made again the next time they are loaded
	function self.Refresh(name)
		for _, path in ipairs(self.generators[name].sources) do
			source_version.Forget(path)
		end

		for key in pairs(self.cache) do
			if key:sub(1, #name + 1) == name .. "\n" then self.cache[key] = nil end
		end

		local model_loader = import.loaded["goluwa/render3d/model/loader.lua"]

		if not model_loader then return end

		for path, model in pairs(self.models) do
			if model.generator == name then
				for key in pairs(model_loader.model_cache) do
					if key == path or key:sub(1, #path + 1) == path .. "|" then
						model_loader.model_loads:Forget(key)
					end
				end
			end
		end
	end

	function self.GetOutlineVersion(material)
		local albedo = self.materials[material].textures.albedo
		return textures.GetOutlineVersion(albedo[1], albedo[2])
	end

	function self.GetCardOutline(material, atlas)
		local albedo = self.materials[material].textures.albedo
		note_use(namespace .. ":outline/" .. material, self.GetOutlineVersion(material))
		local outline = textures.GetOutline(albedo[1], albedo[2])
		assert(
			#outline == atlas,
			material .. " has " .. #outline .. " atlas tiles, its cards use " .. atlas
		)
		return outline
	end

	function self.GetTexturePath(name, channel)
		return "textures/" .. namespace .. "/" .. name .. "_" .. channel .. ".lua"
	end

	function self.GetMaterialPath(name)
		return "materials/" .. namespace .. "/" .. name .. ".lua"
	end

	-- textures has a kind and its config for each channel, files the path of an image instead
	function self.AddMaterial(name, definition)
		definition.source = definition.source or source_version.GetCaller(2)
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

					for channel, path in pairs(definition.files or {}) do
						config[TEXTURE_KEYS[channel]] = assets.GetTexture(path, {config = {srgb = channel == "albedo"}})
					end

					if definition.back then
						config.BackMaterial = self.GetMaterial(definition.back)
					end

					material = Material.New(config)
					material:SetName(namespace .. "/" .. name)

					if definition.finish then definition.finish(material) end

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
			material = definition.material,
			back = definition.back,
			finish = definition.finish,
			source = definition.source,
		}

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

	-- name can be {kind = kind, data = data} for one of MakeMaterial
	function self.GetMaterial(name, age)
		if _G._WORKER_THREAD then
			local is_recipe = type(name) == "table"
			local base = is_recipe and name.data.base or name
			local definition = self.materials[base]
			assert(
				definition or is_recipe,
				("unknown %s material %s"):format(namespace, tostring(base))
			)
			local aged = not is_recipe and age and age > 0 and self.GetAgedMaterialName(name, age) or name
			return setmetatable(
				{
					name = namespace .. "/" .. (is_recipe and name.kind or aged),
					strand = definition and definition.material and definition.material.Strand or 0,
					procedural_recipe = is_recipe and {kind = name.kind, data = name.data} or nil,
				},
				PlainMaterial
			)
		end

		if type(name) == "table" then return self.MakeMaterial(name.kind, name.data) end

		assert(self.materials[name], ("unknown %s material %s"):format(namespace, tostring(name)))

		if age and age > 0 then name = self.GetAgedMaterialName(name, age) end

		return assets.GetMaterial(self.GetMaterialPath(name))
	end

	function self.GetModelConfig(path, options)
		local merged = {}

		for key, value in pairs(self.models[path].config) do
			merged[key] = value
		end

		for key, value in pairs(options or {}) do
			merged[key] = value
		end

		return merged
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
						prepare = self.generators[name].assets and
							function(done)
								self.PrepareAssets(name, done)
							end,
						create_primitives = function(options)
							local merged = self.GetModelConfig(path, options)
							local parts = self.Build(name, merged)
							local resolved, generator = self.Resolve(name, merged)
							parts.weathering = resolved.age
							parts.planar_card = generator.planar_card and generator.planar_card(resolved) or false
							return parts
						end,
					}
				end,
			}
		)
		return path
	end

	function self.GetGeneratorPath(name)
		return "models/" .. namespace .. "/generators/" .. name .. ".lua"
	end

	function self.GetModelPath(category, preset)
		return "models/" .. namespace .. "/" .. category .. "/" .. preset .. ".lua"
	end

	function self.AddPreset(category, preset, generator, config)
		self.presets[category] = self.presets[category] or {}
		self.presets[category][preset] = {generator = generator, config = config or {}}
	end

	function self.RegisterAll()
		for name in pairs(self.generators) do
			self.RegisterModel(self.GetGeneratorPath(name), name, {})
		end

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
