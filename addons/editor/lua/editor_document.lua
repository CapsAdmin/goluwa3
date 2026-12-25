local ffi = require("ffi")
local History = import("goluwa/history.lua")
-- a plain table that an editor changes in place, with a history of named steps and what its file holds. Data is the live
-- one: Commit compares it with how it was at the last step, so whoever changes it doesn't have to say what
local editor_document = {}
local META = {}
META.__index = META
local MAX_STEPS = 200
local NAME_SEGMENTS = 3

local function equal(a, b)
	if a == b then return true end

	local kind = type(a)

	if kind ~= type(b) then return false end

	if kind == "cdata" then
		return ffi.typeof(a) == ffi.typeof(b) and
			ffi.string(a, ffi.sizeof(a)) == ffi.string(b, ffi.sizeof(b))
	end

	-- a file that is read again has other functions that do the same
	if kind == "function" then return true end

	if kind ~= "table" then return false end

	for key, value in pairs(a) do
		if b[key] == nil or not equal(value, b[key]) then return false end
	end

	for key in pairs(b) do
		if a[key] == nil then return false end
	end

	return true
end

-- the path to the innermost table that holds everything that differs, or to the one value that does
local function find_change(a, b)
	local path = {}

	while true do
		local changed, count = nil, 0

		for key, value in pairs(a) do
			if b[key] == nil or not equal(value, b[key]) then
				changed, count = key, count + 1
			end
		end

		for key in pairs(b) do
			if a[key] == nil then changed, count = key, count + 1 end
		end

		if count == 0 then return end

		if count > 1 then return path, a, b end

		-- one more or one less in a list is a change of the list
		if type(changed) == "number" and path[1] and (a[changed] == nil or b[changed] == nil) then
			return path, a, b
		end

		path[#path + 1] = changed
		a, b = a[changed], b[changed]

		if type(a) ~= "table" or type(b) ~= "table" then
			-- the numbers of a vector, a color or a key belong together
			if type(changed) == "number" and #path > 1 then
				path[#path] = nil
			end

			return path, a, b
		end
	end
end

local function describe(path, before, after)
	local segments = {}

	for _, key in ipairs(path) do
		if type(key) == "number" and segments[1] then
			segments[#segments] = segments[#segments] .. " " .. key
		else
			segments[#segments + 1] = tostring(key)
		end
	end

	if not segments[1] then return "several values" end

	local name = table.concat(segments, " / ", math.max(#segments - NAME_SEGMENTS + 1, 1))

	if after == nil then return "clear " .. name end

	if type(before) == "table" and type(after) == "table" then
		if #after > #before then return "add to " .. name end

		if #after < #before then return "remove from " .. name end
	end

	return name
end

local function is_within(path, other)
	return path == other or path:sub(1, #other + 1) == other .. "/"
end

-- saved is what the file holds, nil when there is none yet
function editor_document.New(data, saved)
	local history = History.New()
	history:SetLimit(MAX_STEPS)
	local self = setmetatable({Data = data, Last = table.copy(data), History = history}, META)
	self:SetSaved(saved)

	history.OnSettled = function()
		history:Seal()
		self.Data = table.copy(self.Last)
		self.Path = nil
		self:UpdateDirty()

		if self.OnRestore then self.OnRestore(self.Data) end
	end

	return self
end

-- the document of something that is registered under a key, kept with its history for as long as what is registered is
-- what the document put there. The source is what is registered now, create makes a document of it
function editor_document.Open(documents, key, source, create)
	local document = documents[key]

	if document and equal(document.Applied, source) then return document end

	document = create()
	document.Applied = source
	documents[key] = document
	return document
end

function META:SetSaved(saved)
	self.Saved = saved and table.copy(saved) or nil
	self:UpdateDirty()
end

function META:IsSavedAs(saved)
	return self.Saved ~= nil and equal(self.Saved, saved)
end

function META:MarkSaved()
	self:SetSaved(self.Last)
end

function META:UpdateDirty()
	self.Dirty = not self.Saved or not equal(self.Last, self.Saved)
end

-- as of the last step
function META:IsDirty()
	return self.Dirty
end

-- quick changes of the same thing become one step, unless force starts a new one. Returns false when nothing changed
function META:Commit(force, name)
	local path, from, to = find_change(self.Last, self.Data)

	if not path then return false end

	local history = self.History
	local before, after = self.Last, table.copy(self.Data)
	local key = table.concat(list.map(path, tostring), "/")

	if force then
		history:Seal()
	elseif self.Path and self.Path ~= "" and key ~= "" then
		-- a drag may move what is next to it along for a part of the way
		if is_within(key, self.Path) then
			key = self.Path
		elseif is_within(self.Path, key) then
			local last = history:GetEntries()[history:GetIndex()]

			if last then last.Key = key end
		end
	end

	self.Last = after
	self.Path = key
	history:Push{
		Name = name or describe(path, from, to),
		Key = key ~= "" and key or nil,
		Undo = function()
			self.Last = before
		end,
		Redo = function()
			self.Last = after
		end,
	}
	self:UpdateDirty()
	return true
end

-- takes data that came from somewhere else over as a step that can be undone
function META:Adopt(data, name)
	self.Data = data
	return self:Commit(true, name)
end

function META:Step(redo)
	self.History:Seal()

	if redo then return self.History:Redo() end

	return self.History:Undo()
end

return editor_document
