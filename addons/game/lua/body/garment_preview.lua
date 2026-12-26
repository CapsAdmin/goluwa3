local system = import("goluwa/system.lua")
local garments = import("lua/body/garments.lua")
local skin = import("lua/body/skin.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local shape = import("lua/body/shape.lua")
-- builds an outfit piece by piece while its data is edited. Only pieces with something changed in what they depend on
-- are made again: first a coarse one of the garment that was edited, then of what lies over and under it, then the
-- fine ones. Until a piece is there again its last one is shown
local garment_preview = {}
local COARSE = 0.35
-- how long nothing has to be edited before the fine ones are made: one takes longer than a frame
local PAUSE = 0.25
-- how many pieces are remembered, so that going back to earlier numbers is instant
local REMEMBERED = 128
local META = {}
META.__index = META

-- get_outfit(config) makes the outfit of garments.Plan out of what is edited
function garment_preview.New(config, get_outfit, get_material, name)
	return setmetatable(
		{
			Config = config,
			get_outfit = get_outfit,
			get_material = get_material,
			name = name,
			Pause = PAUSE,
			plan = {},
			shown = {},
			made = {},
			uses = 0,
			made_count = 0,
		},
		META
	)
end

-- takes over what is in Config now. Data that makes no sense is an error, and leaves all as it was
function META:Update()
	local plan, extra, shape_of = garments.Plan(self.get_outfit(self.Config))
	local before = {}

	for _, piece in ipairs(self.plan) do
		before[piece.id] = piece
	end

	local edited, others = {}, {}

	for _, piece in ipairs(plan) do
		local last = before[piece.id]
		local list = last and last.own ~= piece.own and edited or others
		list[#list + 1] = piece
	end

	local detail = self.Config.detail or 1
	local todo = {}

	for _, level in ipairs{COARSE, 1} do
		for _, list in ipairs{edited, others} do
			for _, piece in ipairs(list) do
				local key = piece.key .. "\n" .. detail
				-- no coarse one in between if the fine one is there
				todo[#todo + 1] = {
					piece = piece,
					level = level,
					detail = detail * level,
					key = key .. "\n" .. level,
					fine = key .. "\n" .. 1,
				}
			end
		end
	end

	self.plan, self.extra, self.todo, self.at = plan, extra, todo, 1
	self.shape_of = shape_of
	self.remade, self.seconds, self.first = {}, 0, nil
	self.changed = true
	self.updated = system.GetTime()
end

local function forget(self)
	while self.made_count > REMEMBERED do
		local oldest, key = math.huge

		for other, entry in pairs(self.made) do
			if entry.used < oldest then oldest, key = entry.used, other end
		end

		self.made[key] = nil
		self.made_count = self.made_count - 1
	end
end

local function make(self, job)
	local entry = job.piece.build(job.detail)
	local made = {}

	if not entry.mesh:IsEmpty() then
		local smoothing = math.ceil(entry.smoothing * job.level)
		local bound = skin.Bind(entry.mesh, smoothing, entry.follow, self.extra, self.shape_of)
		made.mesh = entry.mesh:Build{static = true, name = self.name}
		made.mesh.Skin = bound
	end

	self.made[job.key] = made
	self.made_count = self.made_count + 1
	self.remade[job.piece.id] = true
	return made
end

-- works for so long, but at least on one piece if it is time for it. Returns whether there is something new to show
function META:Step(seconds)
	local started = system.GetTime()
	local changed = self.changed
	self.changed = false

	while self.todo and self.todo[self.at] do
		local job = self.todo[self.at]

		if
			job.level == 1 and
			not self.made[job.fine] and
			started - self.updated < self.Pause
		then
			break
		end

		self.at = self.at + 1
		local made = self.made[job.fine] or self.made[job.key]
		local is_new = not made

		if is_new then made = make(self, job) end

		self.uses = self.uses + 1
		made.used = self.uses

		if is_new then forget(self) end

		if self.shown[job.piece.id] ~= made then
			self.shown[job.piece.id] = made
			changed = true
		end

		if is_new and system.GetTime() - started >= seconds then break end
	end

	local spent = system.GetTime() - started

	if self.todo then
		self.seconds = self.seconds + spent

		if self.at > #self.plan then self.first = self.first or self.seconds end

		if not self.todo[self.at] then self.todo = nil end
	end

	return changed
end

function META:IsDone()
	return self.todo == nil
end

-- is there something to see of every piece
function META:IsWhole()
	for _, piece in ipairs(self.plan) do
		if not self.shown[piece.id] then return false end
	end

	return true
end

-- what to show: {id, mesh, material}
function META:GetParts()
	local parts = {}

	for _, piece in ipairs(self.plan) do
		local made = self.shown[piece.id]

		if made and made.mesh then
			parts[#parts + 1] = {id = piece.id, mesh = made.mesh, material = self.get_material(piece.material)}
		end
	end

	return parts
end

-- how far forward the cloth is at a place, by the id of a piece of it. nil if that is not worn
function META:GetSurface(id)
	for _, piece in ipairs(self.plan) do
		if piece.id == id then return piece.surface end
	end
end

-- what is at a place on a piece, for the outline to find its row
function META:Find(id, position)
	for _, piece in ipairs(self.plan) do
		if piece.id == id then
			-- the model has the size of a character
			local x, y, z = position.x / shape.Scale, position.y / shape.Scale, position.z / shape.Scale
			return self.Outline:Find(id, piece.where and piece.where(x, y, z))
		end
	end
end

-- the bones that the model is bound to, without those that only hold things
function META:GetBones()
	if not self.bones or self.bones.extra ~= self.extra then
		self.bones = {extra = self.extra}
		local places = {}

		for i, bone in ipairs(body_skeleton.GetModelBones(self.extra)) do
			local name = bone[1]:gsub("^ValveBiped%.Bip01_", "")

			if not name:find("^ValveBiped") then
				places[i] = #self.bones
				self.bones[#self.bones + 1] = {name, places[bone[2] + 1] or -1, bone[3], bone[4], bone[5]}
			end
		end
	end

	return self.bones
end

function META:GetStatus()
	local count = 0

	for _ in pairs(self.remade) do
		count = count + 1
	end

	return (
		"%d of %d pieces made again, %s in %.0f ms"
	):format(
		count,
		#self.plan,
		self.todo and "coarse" or "all",
		(self.todo and self.first or self.seconds) * 1000
	)
end

return garment_preview
