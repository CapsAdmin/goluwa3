local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local History = objects.CreateTemplate("history")
History:GetSet("Limit", 500)
History:GetSet("MergeTime", 0.75)

function History.New()
	return History:CreateObject{
		entries = {},
		index = 0,
		depth = 0,
		applying = false,
	}
end

local function notify(self)
	event.Call("HistoryChanged", self)
end

function History:Push(entry)
	if self.applying then return end

	assert(
		entry.Undo and entry.Redo and entry.Name,
		"a history entry needs Name, Undo and Redo"
	)
	local now = system.GetUnscaledElapsedTime()

	if self.depth > 0 then
		self.group[#self.group + 1] = entry
		return
	end

	local entries = self.entries
	local last = entries[self.index]

	if
		entry.Key and
		last and
		self.index == #entries and
		last.Key == entry.Key and
		now - last.Time < self.MergeTime
	then
		last.Redo = entry.Redo
		last.Time = now
		notify(self)
		return
	end

	for i = #entries, self.index + 1, -1 do
		entries[i] = nil
	end

	entry.Time = now
	entries[#entries + 1] = entry

	if #entries > self.Limit then table.remove(entries, 1) end

	self.index = #entries
	notify(self)
end

-- with a key, a group pushed right after one with the same key becomes one entry with it, as single entries do
function History:Begin(name, key)
	self.depth = self.depth + 1

	if self.depth == 1 then
		self.group = {}
		self.group_name = name
		self.group_key = key
	end
end

function History:End()
	self.depth = self.depth - 1

	if self.depth > 0 then return end

	local group = self.group
	self.group = nil

	if #group == 0 then return end

	if #group == 1 then
		group[1].Name = self.group_name
		group[1].Key = self.group_key
		self:Push(group[1])
		return
	end

	self:Push{
		Name = self.group_name,
		Key = self.group_key,
		-- what the last of them was about is what the group is about, with what the others were about beside it
		Focus = group[#group].Focus and
			setmetatable({group = group}, {__index = group[#group].Focus}) or
			nil,
		Undo = function()
			for i = #group, 1, -1 do
				group[i].Undo()
			end
		end,
		Redo = function()
			for i = 1, #group do
				group[i].Redo()
			end
		end,
	}
end

-- what is pushed next stays an entry of its own, whatever its key
function History:Seal()
	local last = self.entries[self.index]

	if last then last.Time = -math.huge end
end

function History:CanUndo()
	return self.index > 0
end

function History:CanRedo()
	return self.index < #self.entries
end

local function step(self, redo)
	if redo and self.index == #self.entries or not redo and self.index == 0 then
		return false
	end

	local entry = self.entries[redo and self.index + 1 or self.index]
	self.applying = true
	local ok, err = pcall(redo and entry.Redo or entry.Undo)
	self.applying = false
	self.index = self.index + (redo and 1 or -1)
	notify(self)

	if not ok then error(err, 0) end

	event.Call("HistoryApplied", self, entry, redo and "redo" or "undo")
	return true
end

-- called once after any number of steps were undone or redone in one go
function History:OnSettled() end

function History:Undo()
	if not step(self, false) then return false end

	self:OnSettled()
	return true
end

function History:Redo()
	if not step(self, true) then return false end

	self:OnSettled()
	return true
end

function History:GoTo(index)
	if self.index == index then return end

	while self.index > index and step(self, false) do

	end

	while self.index < index and step(self, true) do

	end

	self:OnSettled()
end

function History:Clear()
	self.entries = {}
	self.index = 0
	notify(self)
end

function History:GetEntries()
	return self.entries
end

function History:GetIndex()
	return self.index
end

function History:IsApplying()
	return self.applying
end

History:Register()
return History
