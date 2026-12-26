local system = import("goluwa/system.lua")
local History = import("goluwa/history.lua")
-- undo for tables that are changed in place and are known by which table they are: what is undone goes back into the same
-- tables, so whatever points at one of them still does. The document of plain data is lua/editor_document.lua
local document = {}
local META = {}
META.__index = META
local MAX_STEPS = 200

function document.Equal(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end

	for key, value in pairs(a) do
		if not document.Equal(value, b[key]) then return false end
	end

	for key in pairs(b) do
		if a[key] == nil then return false end
	end

	return true
end

-- a copy, and in owners which table each table in it is a copy of
local function copy_from(source, owners)
	local copy = {}
	owners[copy] = source

	for key, value in pairs(source) do
		copy[key] = type(value) == "table" and copy_from(value, owners) or value
	end

	return copy
end

function document.Capture(source)
	local owners = {}
	return {data = copy_from(source, owners), owners = owners}
end

-- puts a copy back into the tables it was made of. One that has none gets a new one
function document.Restore(copy, owners)
	local out = owners[copy] or {}

	for key in pairs(out) do
		out[key] = nil
	end

	for key, value in pairs(copy) do
		out[key] = type(value) == "table" and document.Restore(value, owners) or value
	end

	return out
end

-- read() returns a table with all that can be edited, and write(it) takes that over after a step back or forth
function document.New(read, write)
	local history = History.New()
	history:SetLimit(MAX_STEPS)
	local self = setmetatable({History = history, read = read, write = write}, META)
	self.last = document.Capture(read())
	history.OnSettled = function()
		history:Seal()
		self.write(document.Restore(self.last.data, self.last.owners))
		self.OnRestore(self.focus)
	end
	return self
end

-- called after any number of steps back or forth. focus is what Commit got for that place
function META.OnRestore(focus) end

-- to call after every change. Quick changes with the same key become one step, and so do slow ones while held is true.
-- before and after are what to look at when it is undone or done again. Returns false when nothing changed
function META:Commit(name, key, held, before, after)
	local state = document.Capture(self.read())
	local last = self.last

	if document.Equal(state.data, last.data) then return false end

	local history = self.History
	local entry = history:GetEntries()[history:GetIndex()]

	if held and self.held and entry and entry.Key == key then
		entry.Time = system.GetUnscaledElapsedTime()
	end

	self.held = held
	self.last = state
	history:Push{
		Name = name,
		Key = key,
		Undo = function()
			self.last, self.focus = last, before
		end,
		Redo = function()
			self.last, self.focus = state, after or before
		end,
	}
	return true
end

-- the mouse was let go: the next change is a step of its own
function META:Release()
	if self.held then
		self.held = false
		self.History:Seal()
	end
end

function META:Step(redo)
	self.History:Seal()

	if redo then return self.History:Redo() end

	return self.History:Undo()
end

return document
