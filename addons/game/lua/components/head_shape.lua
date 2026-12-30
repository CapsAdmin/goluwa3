local objects = import("goluwa/objects/objects.lua")
local system = import("goluwa/system.lua")
local dressing = import("lua/body/dressing.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local build_rows = import("lua/body/build_rows.lua")
local own_materials = import("lua/body/own_materials.lua")
local live_face = RENDER_3D and import("lua/body/live_face.lua")
local background = import("goluwa/render3d/procedural/background.lua")
-- how long nothing has to change until the head is made again, which takes seconds. Until then the one that is there is moved (live_face.lua)
local SETTLE = 0.4
local PATH = "models/body/heads/female.lua"
-- the shape and the colors of a head without a body (lua/body/generators/head.lua), which is the model of the visual of its entity
local META = objects.CreateTemplate("head_shape")
META:StartStorable()
-- what is different from the head as its model is, see makehuman.GetShape. It is edited as the rows GetDynamicProperties gives
META:GetSet("Build", nil, {type = "table", callback = "OnBuildChanged", Hidden = true})
META:EndStorable()

function META:Initialize()
	self.own_materials = own_materials.New()
	self:AddGlobalEvent("Update")
end

local function is_head(path)
	local body = import("lua/body/body.lua")
	local model = body.models[path]
	return model ~= nil and body.generators[model.generator].is_head == true
end

local function get_look(self, path)
	local body = import("lua/body/body.lua")
	local plain = body.GetModelConfig(path).build or {}
	local changes = dressing.CleanBuild(self.Build)
	local build = dressing.GetBuild(table.merge(table.copy(plain), changes), "male")
	local shape = face_shapes.RemoveLooks(changes)
	-- colors are of the materials, so the model stays the same with others
	local config = next(shape) and {build = face_shapes.RemoveLooks(build)} or nil
	return {
		build = build,
		plain_build = dressing.GetBuild(plain, "male"),
		config = config,
		full_config = body.GetModelConfig(path, config),
		key = table.serialize_sorted(config or {}),
		slider_key = table.serialize_sorted(dressing.RemoveSliders(build)),
	}
end

function META:StopMaking()
	if self.making and self.making.job then background.Cancel(self.making.job) end

	self.making, self.due = nil, nil
end

function META:RemoveLive()
	if self.live then self.live:Remove() end

	self.live = nil
end

function META:PrepareLiveFace()
	if self.live or not self.worn or not RENDER_3D or not live_face.IsAvailable() then
		return
	end

	local worn = self.worn
	self.live = live_face.New("head", worn.full_config, worn.build, worn.slider_key)
	self.live:Prepare()
end

-- the head that is there as it is to be
function META:ShowLive()
	local rig = self.rig

	if not rig or self.look.slider_key ~= self.worn.slider_key then return end

	if self.look.key == self.worn.key then
		if self.live then self.live:Clear() end

		return
	end

	self:PrepareLiveFace()

	if self.live then self.live:Set(rig, self.look.build) end
end

function META:OnBuildChanged()
	if not self.look then return end

	local before = self.look.build.body
	self.look = get_look(self, self.path)
	self.own_materials:Update(self.look.build)
	self:StopMaking()
	self:ShowLive()

	if self.look.key ~= self.worn.key then
		self.due = system.GetElapsedTime() + SETTLE
	end

	-- the plain values are others
	if self.look.build.body ~= before then
		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end
end

-- the model that was made takes the place of the one that is there in this frame, posed and cut, or there would be a whole head for a moment
function META:Wear(look)
	local visual, animator = self.Owner.visual, self.Owner.animator
	self.worn = look
	visual:SetModelConfig(look.config)

	if self.live then
		if self.live.input.same:ends_with(look.slider_key) then
			self.live:Follow("head", look.full_config, look.build)
		else
			self:RemoveLive()
		end
	end

	if visual.Loading or not animator or not visual.Skeleton then return end

	animator:Bind(visual.Skeleton)

	if visual.PendingClips then
		-- what it knows of the face is from the whole one
		if self.Owner.face_skin then self.Owner.face_skin:Update() end

		animator:GetRig():Compute()
		animator:CutClips()
	end
end

function META:Make()
	self:StopMaking()
	local look = self.look
	local making = {}
	self.making = making
	making.job = background.Build(
		import("lua/body/body.lua"),
		"head",
		look.full_config,
		function()
			if not self:IsValid() or self.making ~= making then return end

			self.making = nil
			self:Wear(look)
		end,
		false,
		true
	)
end

function META:OnUpdate()
	local visual, animator = self.Owner.visual, self.Owner.animator

	if not visual then return end

	if visual.ModelPath == "" then visual:SetModelPath(PATH) end

	if visual.ModelPath ~= self.path then
		self:StopMaking()
		self:RemoveLive()
		self.path, self.look = visual.ModelPath, nil

		if is_head(self.path) then
			self.look = get_look(self, self.path)
			self.own_materials:Update(self.look.build)
			self.worn = self.look

			if table.serialize_sorted(visual.ModelConfig or {}) ~= self.look.key then
				self:Wear(self.look)
			end
		end

		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end

	if not self.look or not RENDER_3D then return end

	self.own_materials:Apply(visual, self.look.build)
	local rig = animator and animator:GetRig()

	-- another model, or it was cut again
	if rig ~= self.rig then
		self.rig = rig

		if self.live then self.live:Unbind() end

		self:ShowLive()
	end

	if self.due and not self.is_held and system.GetElapsedTime() >= self.due then
		self:Make()
	end
end

function META:OnAnimatorBind()
	if self.look and RENDER_3D then
		self.own_materials:Apply(self.Owner.visual, self.look.build)
	end
end

function META:OnRemove()
	self:StopMaking()
	self:RemoveLive()
end

function META:ChangeBuild(key, value)
	self:ChangeBuilds{[key] = value}
end

-- several at once, by their keys
function META:ChangeBuilds(values)
	self:SetBuild(build_rows.Change(self, values))
end

-- while it is held the model stays and only the live face follows, see SetHeld of dressed_body
function META:SetHeld(is_held)
	self.is_held = is_held

	if self.making or self.due then
		self:StopMaking()
		self.due = system.GetElapsedTime() + SETTLE
	end
end

function META:GetDynamicProperties()
	local out = {}

	if not self.look then return out end

	-- whoever sees the sliders moves one of them next
	self:PrepareLiveFace()
	build_rows.AddFaceDrag(out, self)
	build_rows.AddFace(out, {"body", "beard", "eyebrows", "eyelashes"})
	return out
end

return META:Register()
