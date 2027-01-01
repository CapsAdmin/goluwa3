local Entity = import("goluwa/entities/entity.lua")
local background = import("goluwa/render3d/procedural/background.lua")
local clothes_warp = import("lua/body/clothes_warp.lua")
-- shows other clothes on a character right after they were changed, until the model with them is made: only the clothes and the skin around
-- them, and coarser, as a model that goes along with the bones of the one that is there, which has its own hidden until then
local live_clothes = {}
local META = {}
META.__index = META
local GENERATOR = "dressed_rough"
local PATH = "models/body/generators/dressed_rough.lua"
-- the meshes that it is there instead of
local REPLACED = {clothes = true, person_skin = true}

function live_clothes.IsAvailable()
	return background.IsAvailable(import("lua/body/body.lua")) and
		import("lua/body/bodies.lua").IsAvailable()
end

-- on_bound(visual) is called when its materials are there
function live_clothes.New(owner, on_bound)
	return setmetatable({owner = owner, on_bound = on_bound}, META)
end

local function remove(entity)
	if entity and entity:IsValid() then entity:Remove() end
end

-- makes the same as a change does, so that the first one is as quick as the others. config has all of its garments as if they were changed
function META:Prepare(config)
	if self.job or self.is_prepared then return end

	self.is_prepared = true
	local library, job = import("lua/body/body.lua"), {}
	self.job = job
	job.running = background.Warm(
		library,
		GENERATOR,
		config,
		function()
			if self.job ~= job then return end

			self.job = nil
			self:Run()
		end,
		true
	)
	-- what comes after that when the slider is let go
	background.Warm(library, "dressed", config)
end

function META:Make(config, done)
	self.is_prepared = true
	local job = {}
	self.job = job
	local running = background.Build(
		import("lua/body/body.lua"),
		GENERATOR,
		config,
		function()
			if self.job ~= job then return end

			self.job = nil
			done()
			self:Run()
		end,
		true,
		true,
		true
	)
	job.running = running
end

-- the meshes of a model on the bones it has now, with the garments that it was made with by slot
local function get_model(self, entity, generator, config, worn, before)
	local rig = entity and entity:IsValid() and entity.animator and entity.animator:GetRig()

	if not rig then return end

	if before and before.warp.rig == rig then return before end

	if before then before.warp:Clear() end

	local warp = clothes_warp.New(rig, import("lua/body/body.lua").GetLoaded(generator, config))
	return warp and {warp = warp, worn = worn} or nil
end

-- look is what is there without this, see get_look of dressed_body
function META:SetBase(look, body)
	self.base, self.body = look, body
end

-- what is seen now, as {warp, worn}
function META:GetModel()
	if self.shown then
		self.shown_model = get_model(self, self.shown, GENERATOR, self.shown_config, self.shown_worn, self.shown_model)
		return self.shown_model
	end

	local base = self.base

	if not base then return end

	self.base_model = get_model(
		self,
		self.body or self.owner,
		base.generator,
		base.config,
		base.worn,
		self.base_model
	)
	return self.base_model
end

-- moves what is seen to about where the clothes will be
function META:Warp()
	local model = self.worn and self:GetModel()

	if model then model.warp:Show(model.worn, self.worn) end
end

-- config is that of the generator, and worn has the garments by slot
function META:Set(config, worn)
	self.worn = worn
	self:Warp()
	local key = table.serialize_sorted(config)

	if self.key == key then return end

	self.key, self.wanted, self.wanted_worn = key, config, worn
	self:Run()
end

function META:Run()
	-- one after the other, and what was changed meanwhile is only made as it is then
	if self.job or self.next or not self.wanted then return end

	local config, worn = self.wanted, self.wanted_worn
	self.wanted = nil

	self:Make(config, function()
		if not self.owner:IsValid() then return end

		self.next_config, self.next_worn = config, worn
		self.next = Entity.New{
			Name = "clothes",
			Parent = self.owner,
			Transient = true,
			transform = {},
			visual = {Visible = false, ModelConfig = config, ModelPath = PATH},
			animator = {},
			bone_merge = {},
			hanging_skirt = {},
		}
	end)
end

local function set_hidden(self, is_hidden)
	if self.body then
		if self.body:IsValid() then self.body.visual:SetVisible(not is_hidden) end

		return
	end

	local animator = self.owner:IsValid() and self.owner.animator

	-- those that are drawn are copies, only what they were made from has a name
	for _, target in ipairs(animator and animator.targets or {}) do
		local primitive = target.primitive

		if primitive:IsValid() and REPLACED[target.original:GetName()] then
			primitive:SetHidden(is_hidden)
		end
	end
end

function META:Update()
	local entity = self.next

	if not entity then return end

	if not entity:IsValid() then
		self.next = nil
		return self:Run()
	end

	if entity.visual.Loading then return end

	-- which otherwise is only done for one that is seen
	if not entity.animator:GetRig() then
		entity.animator:Bind(entity.visual.Skeleton)
	end

	self.on_bound(entity.visual)
	entity.visual:SetVisible(true)
	remove(self.shown)
	self.shown, self.next = entity, nil
	self.shown_config, self.shown_worn = self.next_config, self.next_worn
	set_hidden(self, true)
	-- what was changed while it was made
	self:Warp()
	self:Run()
end

function META:IsShown()
	return self.shown ~= nil
end

function META:GetVisual()
	return self.shown and self.shown:IsValid() and self.shown.visual or nil
end

-- the clothes of the model that is there are seen again
function META:Clear()
	if self.job and self.job.running then background.Cancel(self.job.running) end

	remove(self.next)
	remove(self.shown)

	if self.shown then set_hidden(self, false) end

	if self.base_model then self.base_model.warp:Clear() end

	self.base_model, self.shown_model, self.worn = nil, nil, nil
	self.job, self.next, self.shown, self.wanted, self.key = nil, nil, nil, nil, nil
end

return live_clothes
