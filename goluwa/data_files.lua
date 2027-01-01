local vfs = import("goluwa/vfs.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local data_files = {}

local function get_constructor(key)
	if type(key) ~= "string" then return end

	if key == "ShapeSize" then return Vec3 end

	if key == "EmissiveMultiplier" or key:find("Color") then return Color end
end

function data_files.IsColorKey(key)
	return get_constructor(key) == Color
end

function data_files.Realize(value)
	for key, child in pairs(value) do
		if type(child) == "table" then
			local constructor = get_constructor(key)

			if constructor and #child >= 3 then
				value[key] = constructor(unpack(child))
			else
				data_files.Realize(child)
			end
		end
	end

	return value
end

local META = {}
META.__index = META

function data_files.New(directory, key_priority)
	return setmetatable(
		{Directory = directory, KeyPriority = key_priority, Source = {}, Compiled = {}},
		META
	)
end

-- a name can come from another player and what it finds is run: it stays in the directory
function data_files.IsName(name)
	return type(name) == "string" and
		name:find("^[%w_%-%. /]+$") ~= nil and
		not name:find("..", 1, true)
end

function META:GetPath(name)
	if not data_files.IsName(name) then
		error("not a name of a file: " .. tostring(name), 2)
	end

	return self.Directory .. name .. ".lua"
end

-- what the file says now, as a table of its own. It is only compiled again when that is something else
function META:Read(name)
	local path = self:GetPath(name)
	local file = assert(io.open(vfs.GetAbsolutePath(path) or error("there is no " .. path, 2), "rb"))
	local source = file:read("*a")
	file:close()
	local compiled = self.Compiled[name]

	if not compiled or compiled.source ~= source then
		compiled = {source = source, run = assert(loadstring(source, "@" .. path))}
		self.Compiled[name] = compiled
	end

	return compiled.run()
end

-- nil when it has no file
function META:TryRead(name)
	if vfs.IsFile(self:GetPath(name)) then return self:Read(name) end
end

function META:ReadSource(name)
	local path = self:GetPath(name)
	return assert(vfs.Read(path), "there is no " .. path)
end

function META:Remember(name, data)
	self.Source[name] = table.copy(data)
end

function META:Save(name)
	return self:Write(name, table.to_source(self.Source[name], self.KeyPriority))
end

function META:Write(name, source)
	local relative = self:GetPath(name)
	local path = vfs.IsFile(relative) and
		vfs.GetAbsolutePath(relative) or
		vfs.GetAbsolutePath(self.Directory) .. name .. ".lua"
	local file = assert(io.open(path, "wb"))
	file:write(source)
	file:close()
	-- a new file is found from now on
	vfs.ClearCallCache()
	return path
end

return data_files
