local system = import("goluwa/system.lua")
local garments = import("lua/body/garments.lua")
local skin = import("lua/body/skin.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local posed_meshes = import("lua/body/posed_meshes.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local shape = import("lua/body/shape.lua")
local dressing = import("lua/body/dressing.lua")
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

-- get_outfit(config) makes the outfit of garments.Plan out of what is edited, pose is one of pose.lua to show it in
function garment_preview.New(config, get_outfit, get_material, name, pose)
	return setmetatable(
		{
			Config = config,
			get_outfit = get_outfit,
			get_material = get_material,
			name = name,
			Pose = pose,
			posed = pose and posed_meshes.New(pose),
			Pause = PAUSE,
			plan = {},
			shown = {},
			made = {},
			-- the same pieces as they were made for the body of the outfit, before they were moved to the one that wears it
			fitted = {},
			uses = 0,
			made_count = 0,
		},
		META
	)
end

-- takes over what is in Config now. Data that makes no sense is an error, and leaves all as it was
function META:Update()
	local outfit = self.get_outfit(self.Config)
	local plan, extra, shape_of, layers = garments.Plan(outfit)
	local before = {}
	-- the body that wears it, only made when there is something to put on it
	local build = self.Config.build and dressing.IsAvailable() and self.Config.build or nil
	local worn_by = build and table.serialize_sorted(build) or ""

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
				local key = piece.key .. "\n" .. detail .. "\n" .. worn_by
				-- no coarse one in between if the fine one is there
				todo[#todo + 1] = {
					piece = piece,
					level = level,
					detail = detail * level,
					key = key .. "\n" .. level,
					fitted = piece.key .. "\n" .. detail .. "\n" .. level,
					fine = key .. "\n" .. 1,
				}
			end
		end
	end

	self.plan, self.extra, self.todo, self.at = plan, extra, todo, 1
	self.shape_of, self.layers, self.outfit, self.build = shape_of, layers, outfit, build
	self.wearers = {}

	if not build then self.wearer = nil end

	local used = {}

	for _, job in ipairs(todo) do
		used[job.fitted] = self.fitted[job.fitted]
	end

	self.fitted = used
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

-- the skin of who wears it, in place of the pieces of the body it was made for
local function make_skin(self, wearer, id)
	local meshes = wearer:BuildSkin(self.layers, self.outfit.skin)

	if id == "skin/hands" then return {mesh = meshes.eyes, material = "eye"} end

	return {mesh = meshes.skin}
end

local function get_wearer(self, level)
	if not self.build then return end

	if not self.wearers[level] then
		self.wearers[level] = dressing.GetWearer(self.outfit.body, self.build, level ~= 1)
		-- the arrows go by this one until there is another
		self.wearer = self.wearers[level]
	end

	return self.wearers[level]
end

local function make(self, job)
	local id = job.piece.id
	local wearer = get_wearer(self, job.level)
	local made = wearer and self.fitted[job.fitted]

	if made then
		made = {mesh = wearer:Move(made)}
	elseif wearer and (id == "skin/hands" or id == "skin/body") then
		made = make_skin(self, wearer, id)
	else
		made = nil
	end

	if made then
		self.made[job.key] = made
		self.made_count = self.made_count + 1
		self.remade[id] = true
		return made
	end

	local entry = job.piece.build(job.detail)
	made = {}

	if not entry.mesh:IsEmpty() then
		local smoothing = math.ceil(entry.smoothing * job.level)
		local bound = skin.Bind(entry.mesh, smoothing, entry.follow, self.extra, self.shape_of)
		made.mesh = entry.mesh:Build{static = true, name = self.name}
		made.mesh.Skin = bound

		if wearer and not job.piece.stiff then
			local attached = wearer:Attach(made.mesh)
			self.fitted[job.fitted] = attached
			made.mesh = wearer:Move(attached)
		end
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

-- where a place on the model (in the meters of shape.lua) goes in the pose, as a function of a place and one of a
-- direction, to where it is on who wears it. nil if it stays where it is
function META:GetBend(x, y, z)
	local dx, dy, dz = 0, 0, 0

	if self.wearer then
		dx, dy, dz = self.wearer:GetShift(x, y, z)
		dx, dy, dz = dx * shape.Scale, dy * shape.Scale, dz * shape.Scale
	end

	if not (self.Pose and self.Pose:IsPosed()) then
		if not self.wearer then return end

		return function(x, y, z, w)
			return x + dx * w, y + dy * w, z + dz * w
		end
	end

	local source = self.posed:GetRig(self.extra).matrices
	local indices = body_skeleton.GetIndices(self.extra)
	local m = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}

	skin.AddWeights(
		self.shape_of,
		function(name, weight)
			local o = indices[name] * 12 - 1

			for i = 1, 12 do
				m[i] = m[i] + source[o + i] * weight
			end
		end,
		x,
		y,
		z
	)

	return function(x, y, z, w)
		x, y, z = x + dx * w, y + dy * w, z + dz * w
		return m[1] * x + m[2] * y + m[3] * z + m[4] * w,
		m[5] * x + m[6] * y + m[7] * z + m[8] * w,
		m[9] * x + m[10] * y + m[11] * z + m[12] * w
	end
end

-- what to show: {id, mesh, material}
function META:GetParts()
	local parts = {}
	local is_posed = self.Pose and self.Pose:IsPosed()

	for _, piece in ipairs(self.plan) do
		local made = self.shown[piece.id]

		if made and made.mesh then
			parts[#parts + 1] = {
				id = piece.id,
				mesh = is_posed and self.posed:Get(piece.id, made.mesh, self.extra) or made.mesh,
				material = self.get_material(made.material or piece.material),
			}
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

-- what is at a place on a piece, for the outline to find its row. hit is that of a raycast
function META:Find(id, position, hit)
	local source = hit and hit.poly.SkinSource

	-- where the corner of it is that is not bent
	if source then position = Vec3(source:GetVertexPosition(hit.vertex_index)) end

	for _, piece in ipairs(self.plan) do
		if piece.id == id then
			-- the model has the size of a character
			local x, y, z = position.x / shape.Scale, position.y / shape.Scale, position.z / shape.Scale
			return self.Outline:Find(id, piece.where and piece.where(x, y, z))
		end
	end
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
