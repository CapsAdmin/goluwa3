local document = import("lua/procedural/document.lua")
local files = import("lua/body/garment_files.lua")
local garments = import("lua/body/garments.lua")
-- an outfit that is being edited: its garments with their undo, and what of it goes into which file. Every garment has a
-- file of its own that other outfits may have too
local garment_document = {}
local META = {}
META.__index = META

-- name of the outfit, on_saved(outfit names, bodies) is called with those that look
-- different now and with the names of the bodies that were written as keys
function garment_document.New(name, on_saved)
	local data = files.Outfits:Read(name)
	local self = setmetatable(
		{
			Name = name,
			on_saved = on_saved,
			-- what the files held when they were last read or written
			outfit = data,
			garments = {},
			bodies = {},
			body_name = data.body or files.DefaultBody,
			-- by table: the name of a garment, and what any table is in its file
			names = setmetatable({}, {__mode = "k"}),
			origin = setmetatable({}, {__mode = "k"}),
			wearers = {},
		},
		META
	)
	local shape_of = files.Bodies:Read(self.body_name)
	self.bodies[self.body_name] = table.copy(shape_of)
	self.Config = {
		detail = 1,
		body = shape_of,
		skin = data.skin and table.copy(data.skin) or nil,
		build = data.build and table.copy(data.build) or nil,
		layers = {},
	}
	self.origin[self.Config] = {detail = 1}

	for i, garment in ipairs(data.layers) do
		self.Config.layers[i] = self:Load(garment)
	end

	self.steps = document.New(function()
		return self:read()
	end, function(state)
		self.Config.body, self.Config.skin = state.body, state.skin
		self.Config.build = state.build
		self.body_name = state.body_name

		for i, garment in ipairs(self.Config.layers) do
			self.names[garment] = state.names[i]
		end
	end)
	self.History = self.steps.History
	self.steps.OnRestore = function(focus)
		self.OnRestore(focus)
	end
	self:remember()
	return self
end

function META.OnRestore(focus) end

function META:read()
	local names = {}

	for i, garment in ipairs(self.Config.layers) do
		names[i] = self.names[garment]
	end

	return {
		body = self.Config.body,
		body_name = self.body_name,
		skin = self.Config.skin,
		build = self.Config.build,
		layers = self.Config.layers,
		names = names,
	}
end

-- the way it is now is the way it is in the files
function META:remember()
	self.saved = document.Capture(self:read())
	self:update_origin(self.saved.owners)
end

function META:update_origin(owners)
	for copy, source in pairs(owners) do
		self.origin[source] = copy
	end
end

function META:is_worn(name)
	for _, garment in ipairs(self.Config.layers) do
		if self.names[garment] == name then return true end
	end

	return false
end

function META:exists(name)
	return self:is_worn(name) or files.Garments:TryRead(name) ~= nil
end

function META:get_free_name(name)
	if not self:exists(name) then return name end

	local base, i = name:gsub("_%d+$", ""), 2

	while self:exists(base .. "_" .. i) do
		i = i + 1
	end

	return base .. "_" .. i
end

-- the table of a garment from its file. A second one of the same is a garment of its own
function META:Load(name)
	local data = files.Garments:Read(name)

	if self:is_worn(name) then
		self.names[data] = self:get_free_name(name)
	else
		self.names[data] = name
		self.garments[name] = table.copy(data)
	end

	self:update_origin(document.Capture(data).owners)
	return data
end

-- names a copy of a garment
function META:NameCopy(copy, source)
	self.names[copy] = self:get_free_name(self.names[source])
end

-- returns why a name can not be had
function META:CheckGarmentName(text)
	local name = files.ToName(text)

	if not name then return "a name needs a letter" end

	if self:exists(name) then return "there is a garment named " .. name end
end

function META:CheckOutfitName(text)
	local name = files.ToName(text)

	if not name then return "a name needs a letter" end

	if files.Outfits:TryRead(name) then
		return "there is an outfit named " .. name
	end
end

function META:Rename(garment, text)
	self.names[garment] = files.ToName(text)
end

function META:body_exists(name)
	return self.body_name == name or files.Bodies:TryRead(name) ~= nil
end

function META:CheckBodyName(text)
	local name = files.ToName(text)

	if not name then return "a name needs a letter" end

	if self:body_exists(name) then return "there is a body named " .. name end
end

function META:RenameBody(text)
	self.body_name = files.ToName(text)
end

function META:Commit(...)
	return self.steps:Commit(...)
end

function META:Release()
	self.steps:Release()
end

function META:Step(redo)
	return self.steps:Step(redo)
end

function META:get_outfit()
	local state = self:read()
	return {
		note = self.outfit.note,
		body = (self.outfit.body or state.body_name ~= files.DefaultBody) and state.body_name or nil,
		skin = state.skin,
		build = state.build,
		layers = state.names,
	}
end

-- what is not in its file yet: {files, name, data, last}, last is what the file held
function META:GetChanged()
	local changed = {}
	local last_body = self.bodies[self.body_name]

	if not document.Equal(self.Config.body, last_body) then
		changed[1] = {
			files = files.Bodies,
			name = self.body_name,
			data = self.Config.body,
			last = last_body,
		}
	end

	for _, garment in ipairs(self.Config.layers) do
		local name = self.names[garment]

		if not document.Equal(garment, self.garments[name]) then
			changed[#changed + 1] = {files = files.Garments, name = name, data = garment, last = self.garments[name]}
		end
	end

	local outfit = self:get_outfit()

	if not document.Equal(outfit, self.outfit) then
		changed[#changed + 1] = {files = files.Outfits, name = self.Name, data = outfit, last = self.outfit}
	end

	return changed
end

function META:IsDirty()
	return self:GetChanged()[1] ~= nil
end

function META:check()
	garments.Plan{body = self.Config.body, skin = self.Config.skin, layers = self.Config.layers}
end

-- the outfits that have one of these garments, and those named
function META:notify(changed, name)
	local outfits, bodies = {[name] = true}, {}
	self.wearers, self.users = {}, nil

	for _, entry in ipairs(changed) do
		if entry.files == files.Garments then
			for _, wearer in ipairs(files.GetWearers(entry.name)) do
				outfits[wearer] = true
			end
		elseif entry.files == files.Bodies then
			bodies[entry.name] = true

			for _, user in ipairs(files.GetUsers(entry.name)) do
				outfits[user] = true
			end
		end
	end

	local names = {}

	for outfit in pairs(outfits) do
		names[#names + 1] = outfit
	end

	table.sort(names)
	self.on_saved(names, bodies)
end

-- returns whether it was saved, and what to tell. A file that something else wrote to in the meantime is only written
-- over when it is asked for again
function META:Save()
	local ok, err = pcall(self.check, self)

	if not ok then return false, "not saved: " .. tostring(err) end

	local changed = self:GetChanged()

	if not changed[1] then return true, "nothing to save" end

	local conflicts, names = {}, {}

	for i, entry in ipairs(changed) do
		local held = entry.files:TryRead(entry.name)
		names[i] = entry.name

		if
			held and
			not document.Equal(held, entry.last)
			and
			not document.Equal(held, entry.data)
		then
			conflicts[#conflicts + 1] = entry.name
		end
	end

	local conflict = table.concat(conflicts, ", ")

	if conflict ~= "" and self.warned ~= conflict then
		self.warned = conflict
		return false,
		"not saved: the file of " .. conflict .. " was changed by something else. Save again to write over it"
	end

	self.warned = nil

	for _, entry in ipairs(changed) do
		files.Write(entry.files, entry.name, entry.data)

		if entry.files == files.Garments then
			self.garments[entry.name] = table.copy(entry.data)
		elseif entry.files == files.Bodies then
			self.bodies[entry.name] = table.copy(entry.data)
		else
			self.outfit = table.copy(entry.data)
		end
	end

	self:remember()
	self:notify(changed, self.Name)
	return true, "saved " .. table.concat(names, ", ")
end

-- writes what is here as another outfit and puts this one back to how it is in its files, which can be undone. A body and
-- garments that were changed get files of their own, so what they came from stays as it was. Returns the name, or nil and why not
function META:SaveAs(text)
	local ok, err = pcall(self.check, self)

	if not ok then return nil, "not saved: " .. tostring(err) end

	local name = files.ToName(text)
	local outfit = table.copy(self:get_outfit())
	local changed = {}
	local last_body = self.bodies[self.body_name]

	if not document.Equal(self.Config.body, last_body) then
		if last_body then
			local base, i = self.body_name .. "_" .. name, 2
			outfit.body = base

			while self:body_exists(outfit.body) do
				outfit.body = base .. "_" .. i
				i = i + 1
			end
		end

		changed[1] = {
			files = files.Bodies,
			name = outfit.body or self.body_name,
			data = self.Config.body,
		}
	end

	for i, garment in ipairs(self.Config.layers) do
		local garment_name = self.names[garment]
		local last = self.garments[garment_name]

		if not document.Equal(garment, last) then
			if last then
				garment_name = self:get_free_name(garment_name .. "_" .. name)
				outfit.layers[i] = garment_name
			end

			changed[#changed + 1] = {files = files.Garments, name = garment_name, data = garment}
		end
	end

	for _, entry in ipairs(changed) do
		files.Write(entry.files, entry.name, entry.data)
	end

	files.Write(files.Outfits, name, outfit)
	self:Revert()
	self:notify(changed, name)
	return name
end

-- as it is in the files, which can be undone
function META:Revert(focus)
	self.steps.write(document.Restore(self.saved.data, self.saved.owners))

	if self:Commit("go back to what was saved", nil, false, focus) then
		self.OnRestore(focus)
	end
end

-- takes over a body and garments that were changed in their files, by another outfit or by hand, unless they were changed here too
function META:Refresh()
	for i, copy in ipairs(self.saved.data.layers) do
		local name = self.saved.data.names[i]
		local held, last = files.Garments:TryRead(name), self.garments[name]
		local garment = self.saved.owners[copy]

		if held and not document.Equal(held, last) and document.Equal(garment, last) then
			local fresh = table.copy(held)
			self.saved.owners[fresh] = garment
			self.saved.data.layers[i] = fresh
			self.garments[name] = held
			document.Restore(fresh, self.saved.owners)
		end
	end

	local name = self.saved.data.body_name
	local held, last = files.Bodies:TryRead(name), self.bodies[name]
	local own = self.saved.owners[self.saved.data.body]

	if held and not document.Equal(held, last) and document.Equal(own, last) then
		local fresh = table.copy(held)
		self.saved.owners[fresh] = own
		self.saved.data.body = fresh
		self.bodies[name] = held
		document.Restore(fresh, self.saved.owners)
	end

	self:update_origin(self.saved.owners)
	self.wearers, self.users = {}, nil
	self:Commit("changes from the files")
end

-- other outfits that have the body
function META:GetOtherUsers()
	if not self.users or self.users.name ~= self.body_name then
		self.users = {name = self.body_name}

		for _, user in ipairs(files.GetUsers(self.body_name)) do
			if user ~= self.Name then self.users[#self.users + 1] = user end
		end
	end

	return self.users
end

-- other outfits that have a garment
function META:GetOtherWearers(garment)
	local name = self.names[garment]

	if not self.wearers[name] then
		local others = {}

		for _, wearer in ipairs(files.GetWearers(name)) do
			if wearer ~= self.Name then others[#others + 1] = wearer end
		end

		self.wearers[name] = others
	end

	return self.wearers[name]
end

return garment_document
