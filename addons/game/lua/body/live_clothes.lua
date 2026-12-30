local Entity = import("goluwa/entities/entity.lua")
local background = import("goluwa/render3d/procedural/background.lua")
-- shows other clothes on a character right after they were changed, until the model with them is made: only the clothes and the skin around
-- them, and coarser, as a model that goes along with the bones of the one that is there, which has its own hidden until then
local live_clothes = {}
local META = {}
META.__index = META
local GENERATOR = "dressed_rough"
local PATH = "models/body/generators/dressed_rough.lua"
-- the meshes that it is there instead of
local REPLACED = {clothes = true, makehuman_skin = true}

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

-- loads what it needs, so that the first change is as quick as the others
function META:Prepare(config)
	if self.job or self.is_prepared then return end

	self:Make(config, function() end)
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

-- config is that of the generator. body is the entity that has the clothes, if it is not the owner itself
function META:Set(config, body)
	self.body = body
	local key = table.serialize_sorted(config)

	if self.key == key then return end

	self.key, self.wanted = key, config
	self:Run()
end

function META:Run()
	-- one after the other, and what was changed meanwhile is only made as it is then
	if self.job or self.next or not self.wanted then return end

	local config = self.wanted
	self.wanted = nil

	self:Make(config, function()
		if not self.owner:IsValid() then return end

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
	set_hidden(self, true)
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

	self.job, self.next, self.shown, self.wanted, self.key = nil, nil, nil, nil, nil
end

return live_clothes
