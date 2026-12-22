local vfs = import("goluwa/vfs.lua")
local fs = import("goluwa/filesystem/fs.lua")
local assets = import("goluwa/assets.lua")
local previews = import("goluwa/render3d/tools/asset_preview.lua")
local prefab = import("goluwa/entities/prefab.lua")
local objects = import("goluwa/objects/objects.lua")
local material_bake = import("goluwa/render3d/material/bake.lua")
local tostring_object = import("goluwa/tostring_object.lua").tostring_object
local asset_info = {}

function asset_info.FormatBytes(bytes)
	if not bytes then return "unknown" end

	if bytes < 1024 then return ("%d B"):format(bytes) end

	if bytes < 1024 * 1024 then return ("%.1f KB"):format(bytes / 1024) end

	if bytes < 1024 * 1024 * 1024 then
		return ("%.2f MB"):format(bytes / 1024 / 1024)
	end

	return ("%.2f GB"):format(bytes / 1024 / 1024 / 1024)
end

function asset_info.GetProviders(entry)
	local out = {}

	for _, data in ipairs(vfs.TranslatePath(entry.path)) do
		local context = data.context

		if context:IsFile(data.path_info) then
			local provider = {filesystem = context.Name, path = data.path_info.full_path}

			if context.GetFileTree then
				local tree, relative, archive_path = context:GetFileTree(data.path_info)
				provider.archive = archive_path
				local node = tree and tree:GetEntry(relative)
				provider.size = node and node.size
			else
				local attributes = fs.get_attributes(data.path_info.full_path)
				provider.size = attributes and tonumber(attributes.size)
			end

			out[#out + 1] = provider
		end
	end

	return out
end

function asset_info.ReadSource(entry)
	local file = vfs.Open(entry.path)

	if not file then return nil end

	local data = file:ReadAll()
	file:Close()
	return data
end

function asset_info.GetVMTSummary(source)
	local summary = {}
	summary.shader = source:match("^%s*\"?([%w_%.]+)\"?%s*{")
	summary.keys = {}

	for key, value in source:gmatch("\"?(%$[%w_]+)\"?%s+\"?([^\"\r\n]-)\"?%s*[\r\n]") do
		summary.keys[#summary.keys + 1] = {key = key, value = value}
	end

	return summary
end

function asset_info.GetMaterialSection(material)
	local section = {title = "material", rows = {}}
	local rows = section.rows

	if material.Name ~= "" then rows[#rows + 1] = {"name", material.Name} end

	if material.vmt_surfaceprop then
		rows[#rows + 1] = {"surface prop", tostring_object(material.vmt_surfaceprop)}
	end

	for _, info in ipairs(material:GetTextures()) do
		local texture = info.texture
		local size = texture:GetSize()
		rows[#rows + 1] = {
			info.name:lower(),
			(
				"%d x %d  %s"
			):format(size.x, size.y, tostring(texture.format)),
		}
	end

	local flags = {}

	for name, set in pairs(material:GetDebugFlagMap()) do
		if set then flags[#flags + 1] = name end
	end

	table.sort(flags)
	rows[#rows + 1] = {"flags", #flags > 0 and table.concat(flags, ", ") or "none"}
	local meta = material_bake.GetMeta(material)

	if meta then
		rows[#rows + 1] = {
			"baked",
			meta.bake.version .. " " .. meta.bake.width .. " x " .. meta.bake.height,
		}

		if meta.source then
			rows[#rows + 1] = {"source", tostring(meta.source.engine) .. ": " .. tostring(meta.source.path)}
			rows[#rows + 1] = {"family", tostring(meta.source.family)}
		end

		local names = {}

		for name in pairs(meta.inputs) do
			names[#names + 1] = name
		end

		table.sort(names)

		for _, name in ipairs(names) do
			rows[#rows + 1] = {"from " .. name:gsub("Texture$", ""):lower(), tostring(meta.inputs[name].path)}
		end
	end

	return section
end

function asset_info.Get(entry, material)
	local sections = {}
	local general = {title = "asset", rows = {}}
	sections[1] = general
	local rows = general.rows
	rows[#rows + 1] = {"name", entry.name .. entry.extension}
	rows[#rows + 1] = {"path", entry.path}
	rows[#rows + 1] = {"category", entry.category}
	rows[#rows + 1] = {"kind", entry.kind .. (entry.source == "virtual" and " (virtual)" or "")}
	rows[#rows + 1] = {"root", entry.root}
	local provider_section = {title = "providers", rows = {}}

	if entry.source == "world" then
		local hit = entry.hit
		local rows = provider_section.rows
		rows[1] = {"source", "picked from the world"}
		rows[#rows + 1] = {"entity", hit.primitive.entity.VisualOwner.Owner:GetName()}
		rows[#rows + 1] = {"distance", ("%.2f"):format(hit.distance)}
		rows[#rows + 1] = {"position", tostring(hit.position)}
		rows[#rows + 1] = {"primitive", tostring(hit.primitive_index)}
	elseif entry.source == "virtual" then
		provider_section.rows[1] = {"source", "registered in code, no file"}
	else
		local providers = asset_info.GetProviders(entry)

		for i, provider in ipairs(providers) do
			local location = provider.archive or provider.path
			local label = i == 1 and "mounted from" or "also in"
			provider_section.rows[#provider_section.rows + 1] = {
				label,
				provider.filesystem .. ": " .. (
					location:match("([^/]+)/*$") or
					location
				),
			}

			if i == 1 then
				provider_section.rows[#provider_section.rows + 1] = {"location", location}

				if provider.size then
					provider_section.rows[#provider_section.rows + 1] = {"file size", asset_info.FormatBytes(provider.size)}
				end
			end
		end

		if #providers == 0 then
			provider_section.rows[1] = {"source", "not found in any mount"}
		end
	end

	sections[#sections + 1] = provider_section

	if entry.source == "world" then
		if material then
			sections[#sections + 1] = asset_info.GetMaterialSection(material)
		end

		return sections
	end

	local state = entry.preview
	local preview_section = {title = "preview", rows = {}}

	if state then
		preview_section.rows[1] = {"status", state.status}

		if state.error then
			preview_section.rows[#preview_section.rows + 1] = {"error", state.error}
		end

		if state.kind == "texture" and state.width then
			preview_section.rows[#preview_section.rows + 1] = {"dimensions", state.width .. " x " .. state.height}
			preview_section.rows[#preview_section.rows + 1] = {"format", tostring(state.format)}
			preview_section.rows[#preview_section.rows + 1] = {"mip levels", tostring(state.mip_levels)}
			preview_section.rows[#preview_section.rows + 1] = {"compressed", tostring(state.compressed == true)}

			if state.bytes and state.bytes > 0 then
				preview_section.rows[#preview_section.rows + 1] = {"vram (estimate)", asset_info.FormatBytes(state.bytes)}
			end
		end

		local info = state.info

		if info then
			preview_section.rows[#preview_section.rows + 1] = {"primitives", tostring(info.primitives)}
			preview_section.rows[#preview_section.rows + 1] = {"vertices", tostring(info.vertices)}
			preview_section.rows[#preview_section.rows + 1] = {"triangles", tostring(math.floor(info.triangles))}
			preview_section.rows[#preview_section.rows + 1] = {
				"size",
				(
					"%.2f x %.2f x %.2f"
				):format(info.size[1], info.size[2], info.size[3]),
			}

			for i, name in ipairs(info.materials) do
				preview_section.rows[#preview_section.rows + 1] = {i == 1 and "materials" or "", name}
			end
		end
	else
		preview_section.rows[1] = {"status", "not requested"}
	end

	sections[#sections + 1] = preview_section

	if entry.category == "prefabs" then
		local ok, info = pcall(prefab.Describe, prefab.GetAssetName(entry))
		local prefab_section = {title = "prefab", rows = {}}
		local rows = prefab_section.rows

		if ok then
			rows[#rows + 1] = {"nodes", tostring(info.nodes)}
			rows[#rows + 1] = {"instances", tostring(info.instances)}
			rows[#rows + 1] = {"scripts", tostring(info.scripts)}
			rows[#rows + 1] = {"components", table.concat(info.components, ", ")}

			if info.dependencies[1] then
				rows[#rows + 1] = {"contains", table.concat(info.dependencies, ", ")}
			end

			rows[#rows + 1] = {
				"saved",
				info.saved and
				"yes" or
				(
					info.builtin and
					"built in" or
					"no, only in memory"
				),
			}

			for i, input in ipairs(info.inputs) do
				rows[#rows + 1] = {
					i == 1 and
					"inputs" or
					"",
					(
						"%s (%s) = %s, %d targets"
					):format(input.Name, input.Type, tostring(input.Default), #input.Targets),
				}
			end
		else
			rows[1] = {"error", tostring(info)}
		end

		sections[#sections + 1] = prefab_section
	end

	if entry.category == "components" then
		local meta = assets.virtual_assets[entry.path].load()
		local component_section = {title = "properties", rows = {}}
		local rows = component_section.rows

		for _, info in ipairs(objects.GetStorableVariables(meta)) do
			if not info.Hidden then
				local default = info.default

				if default == nil then default = "nil" end

				local kind = info.enums and "enum" or type(info.default)
				rows[#rows + 1] = {
					info.var_name,
					(
						kind == "cdata" or
						kind == "table"
					)
					and
					tostring(default) or
					kind .. " = " .. tostring(default),
				}
			end
		end

		if #rows == 0 then rows[1] = {"", "no editable properties"} end

		table.insert(sections, 1, component_section)
	end

	if entry.category == "materials" and entry.extension == ".vmt" then
		local source = asset_info.ReadSource(entry)

		if source then
			local summary = asset_info.GetVMTSummary(source)
			local vmt_section = {title = "vmt", rows = {}}

			if summary.shader then
				vmt_section.rows[1] = {"shader", summary.shader}
			end

			for _, item in ipairs(summary.keys) do
				vmt_section.rows[#vmt_section.rows + 1] = {item.key, item.value}
			end

			sections[#sections + 1] = vmt_section
		end
	end

	if material then
		sections[#sections + 1] = asset_info.GetMaterialSection(material)
	end

	return sections
end

return asset_info
