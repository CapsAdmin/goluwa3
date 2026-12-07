local fs = import("goluwa/filesystem/fs.lua")
local package = import("lua/unreal_loader/package.lua")
local project = {}
project.SCENES_DIR = "addons/unreal_loader/scenes/"
project.cache = project.cache or {}
local META = {}
META.__index = META

function project.Get(root)
	if root:sub(-1) ~= "/" then root = root .. "/" end

	if project.cache[root] then return project.cache[root] end

	local self = setmetatable({root = root, content = root .. "Content/", packages = {}}, META)
	project.cache[root] = self
	return self
end

function project.GetProjectRoots()
	local roots = {}

	for _, name in ipairs(fs.get_files(project.SCENES_DIR) or {}) do
		if fs.is_directory(project.SCENES_DIR .. name .. "/Content") then
			roots[#roots + 1] = project.SCENES_DIR .. name .. "/"
		end
	end

	table.sort(roots)
	return roots
end

function project.GetMaps()
	local maps = {}

	for _, root in ipairs(project.GetProjectRoots()) do
		local project_name = root:match("([^/]+)/$")

		for _, path in ipairs(fs.get_files_recursive(root .. "Content/") or {}) do
			if path:ends_with(".umap") then
				local relative = path:sub(#root + #"Content/" + 1, -#".umap" - 1)
				maps[#maps + 1] = {
					id = project_name .. "/" .. relative,
					name = relative:match("([^/]+)$"),
					package_name = "/Game/" .. relative,
					project_name = project_name,
					root = root,
					path = path,
				}
			end
		end
	end

	table.sort(maps, function(a, b)
		return a.id < b.id
	end)

	return maps
end

function project.FindMap(name)
	local lower = name:lower()
	local maps = project.GetMaps()

	for _, map in ipairs(maps) do
		if map.id:lower() == lower then return map end
	end

	for _, map in ipairs(maps) do
		if map.name:lower() == lower then return map end
	end

	for _, map in ipairs(maps) do
		if map.id:lower():find(lower, 1, true) then return map end
	end
end

function META:GetPackageFile(package_name)
	local relative = package_name:match("^/Game/(.+)$")

	if not relative then return nil end

	for _, extension in ipairs({".uasset", ".umap"}) do
		local path = self.content .. relative .. extension

		if fs.is_file(path) then return path end
	end
end

function META:LoadPackage(package_name)
	local cached = self.packages[package_name]

	if cached ~= nil then return cached or nil end

	local path = self:GetPackageFile(package_name)

	if not path then
		self.packages[package_name] = false
		return nil
	end

	local pkg = package.Open(path)
	pkg.project = self
	self.packages[package_name] = pkg
	return pkg
end

function META:ResolveObject(pkg, index)
	if index == nil or index == 0 then return nil end

	if index > 0 then return pkg, pkg.exports[index] end

	local package_name, object_name, parts = pkg:GetImportPackageAndName(index)
	local target = self:LoadPackage(package_name)

	if not target then return nil, nil, package_name end

	for _, export in ipairs(target.exports) do
		if export.object_name == object_name and export.outer_index == 0 then
			return target, export
		end
	end

	if #parts > 2 then
		for _, export in ipairs(target.exports) do
			if export.object_name == object_name then return target, export end
		end
	end

	return nil, nil, package_name
end

function META:ResolveSoftPath(path)
	local package_name, object_name = path:match("^([^.]+)%.?(.*)$")
	local target = self:LoadPackage(package_name)

	if not target then return nil end

	object_name = object_name ~= "" and object_name or package_name:match("([^/]+)$")

	for _, export in ipairs(target.exports) do
		if export.object_name == object_name and export.outer_index == 0 then
			return target, export
		end
	end
end

project.META = META
return project
