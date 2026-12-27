local objects = import("goluwa/objects/objects.lua")
local data_files = import("goluwa/data_files.lua")
local Entity = import("goluwa/entities/entity.lua")
local system = import("goluwa/system.lua")
local tasks = import("goluwa/tasks.lua")
local face_hair = import("lua/hair/face_hair.lua")
local heads = import("lua/body/heads.lua")
local bodies = import("lua/body/bodies.lua")
local files = import("lua/body/garment_files.lua")
local dressing = import("lua/body/dressing.lua")
local wardrobe = import("lua/body/wardrobe.lua")
local makehuman = import("lua/body/makehuman.lua")
-- how long nothing has to change until the body is made again, or a slider that is dragged would make many
local SETTLE = 0.3
-- how many frames a body that has loaded may take to get its bones
local BIND_FRAMES = 10
-- a character made of parts: the head of one that has its own model (lua/body/heads.lua), with its hair, on a body of ours that
-- wears garments. The model of its entity is the character the head is from, which has its other meshes taken out, and the body
-- is a model of its own that goes along with the bones of that. So is the hair. Both are made here and are not saved.
-- What is changed is worn once it has loaded, until then it looks as before
local META = objects.CreateTemplate("dressed_body")
META:StartStorable()
-- what it starts from (lua/body/outfits), the others say what is different. All are edited as the rows GetDynamicProperties gives
META:GetSet("Outfit", "", {callback = "OnPartsChanged", Hidden = true})
-- a name of heads.List, empty is that of the outfit
META:GetSet("Head", "", {callback = "OnPartsChanged", Hidden = true})
-- the garments that are worn instead of those of the outfit, by slot, see wardrobe.Change
META:GetSet("Garments", nil, {type = "table", callback = "OnPartsChanged", Hidden = true})
-- what of the build is different, see makehuman.GetShape
META:GetSet("Build", nil, {type = "table", callback = "Rebuild", Hidden = true})
META:EndStorable()

function META:Initialize()
	self.initialized = true
	-- what was different in the outfits it had before, to go back to one as it was
	self.left = {}
	self:Rebuild()
	self:AddGlobalEvent("Update")
	self:AddGlobalEvent("GarmentsSaved")
end

-- what it is to look like: the outfit with and without what is different, and the model of the body
local function get_look(self)
	local outfit = self.Outfit
	local data = data_files.IsName(outfit) and files.Outfits:TryRead(outfit)

	-- it can be one of another player that is not here
	if not data then
		-- nothing has been chosen yet
		if outfit == "" and not self.worn then return end

		outfit = (heads.List[self.Head] or heads.List.breen).outfit
		data = files.Outfits:Read(outfit)
	end

	local clean = dressing.Clean(data, {head = self.Head, garments = self.Garments, build = self.Build})
	local head, garments, build = clean.head, clean.garments, clean.build
	-- the build that the sliders start from
	local plain = dressing.Change(data, {head = head})
	local changed = dressing.Change(data, {head = head, garments = garments, build = build})
	local look = {
		outfit = outfit,
		data = changed,
		body = data.body or bodies.Default,
		head = changed.skin.head,
		plain_build = plain.build,
		build = changed.build,
		plain_worn = wardrobe.GetWorn(data.layers),
		worn = wardrobe.GetWorn(changed.layers),
	}

	-- an outfit as it is has a model of its own, which is made only once
	if head or next(garments) or next(build) then
		look.path = "models/body/generators/dressed.lua"
		look.config = {outfit = outfit, head = head or "", garments = garments, build = build}
	else
		look.path = "models/body/clothes/" .. outfit .. ".lua"
	end

	look.generator = look.config and "dressed" or outfit
	look.key = look.path .. table.serialize_sorted(look.config or {})
	return look
end

local function remove(entity)
	if entity and entity:IsValid() then entity:Remove() end
end

-- not shown yet
function META:MakeBody(look)
	return Entity.New{
		Name = "clothes",
		Parent = self.Owner,
		Transient = true,
		transform = {},
		visual = {Visible = false, ModelConfig = look.config, ModelPath = look.path},
		animator = {},
		bone_merge = {},
		hanging_skirt = {},
	}
end

function META:PutOnHead(look)
	local info = heads.List[look.head]
	self.head = info
	remove(self.hair)
	self.hair = nil

	if not info then return end

	self:KeepModel()

	if RENDER_3D and info.hair then
		self.hair = Entity.New{
			Name = "hair",
			Parent = self.Owner,
			Transient = true,
			transform = {Attachment = heads.Bone, Rotation = info.hair.rotation},
			visual = {Visible = false, ModelPath = info.hair.model},
		}
	end
end

-- the model is that of the head, also when it is set to another one after this, as an outfit that is loaded does
function META:KeepModel()
	local model = self.Owner.model

	if self.head and model and model.ModelPath ~= self.head.model then
		model:SetModelPath(self.head.model)
	end
end

-- what is on the bones of the model is seen once there are any
function META:ShowParts()
	local visual, animator = self.Owner.visual, self.Owner.animator

	if not visual or visual.Loading or not animator or not animator:GetRig() then
		return
	end

	for _, part in ipairs{self.body or false, self.hair or false} do
		if part and part:IsValid() and part.visual.OwnVisible == false then
			part.visual:SetVisible(true)
		end
	end
end

-- written is {{files, name}, ...}. What is worn is made again if it is one of them, and what can be chosen may be different
function META:OnGarmentsSaved(written)
	local worn = self.worn

	for _, entry in ipairs(worn and written or {}) do
		if
			entry.files == files.Outfits and
			entry.name == worn.outfit or
			entry.files == files.Garments and
			table.has_value(worn.data.layers, entry.name)
		then
			-- it is not the same as any other
			worn.key = nil
		end
	end

	self:OnPartsChanged()
end

function META:OnPartsChanged()
	self:Rebuild()

	-- what can be chosen depends on what is worn
	if self.initialized then
		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end
end

function META:Rebuild()
	if not self.initialized then return end

	local look = get_look(self)
	self.look = look

	if not look then
		self:RemoveParts()
		return
	end

	if self.worn and RENDER_3D then
		self.due = system.GetElapsedTime() + SETTLE
		return
	end

	self.worn = look
	self:PutOnHead(look)

	if RENDER_3D then self.body = self:MakeBody(look) end
end

function META:RemoveParts()
	self:StopWaiting()
	remove(self.body)
	remove(self.hair)
	self.body, self.hair, self.head, self.worn, self.due = nil, nil, nil, nil, nil
end

function META:StopWaiting()
	if self.waiting then remove(self.waiting.body) end

	self.waiting = nil
end

-- only one at a time, they share what they are made with
local is_preparing = false

-- cuts the clothes of a look while the game goes on, since it takes seconds, and calls done. What is left when the model is
-- loaded is quick
local function prepare_clothes(look, done)
	if
		not bodies.IsAvailable() or
		import("lua/body/body.lua").IsCached(look.generator, look.config)
	then
		return done()
	end

	local held = false

	local function finish()
		if held then is_preparing = false end

		held = false
		done()
	end

	tasks.CreateTask(
		function()
			while is_preparing do
				tasks.Wait()
			end

			is_preparing, held = true, true
			dressing.Prepare(dressing.Resolve(look.data), tasks.Wait)
		end,
		finish,
		true,
		-- loading the model tells what is wrong
		finish
	)
end

-- loads what is to be worn next without showing it
function META:Prepare(look)
	self:StopWaiting()

	if look.key == self.worn.key then return end

	local waiting = {look = look, loading = 0, frames = 0}
	self.waiting = waiting

	prepare_clothes(look, function()
		if self:IsValid() and self.waiting == waiting then
			waiting.body = self:MakeBody(look)
		end
	end)

	local info = look.head ~= self.worn.head and heads.List[look.head]

	if not info then return end

	local model_loader = import("goluwa/render3d/model/loader.lua")

	local function loaded()
		waiting.loading = waiting.loading - 1
	end

	for _, path in ipairs{info.model, info.hair and info.hair.model} do
		waiting.loading = waiting.loading + 1
		model_loader.LoadModel(path, loaded, nil, loaded)
	end
end

function META:OnUpdate()
	self:KeepModel()
	self:ShowParts()

	if self.due and system.GetElapsedTime() >= self.due then
		self.due = nil
		self:Prepare(self.look)
	end

	local waiting = self.waiting

	if
		not waiting or
		waiting.loading > 0 or
		not waiting.body or
		waiting.body.visual.Loading
	then
		return
	end

	waiting.frames = waiting.frames + 1

	if not waiting.body.animator:GetRig() and waiting.frames < BIND_FRAMES then
		return
	end

	self.waiting = nil
	remove(self.body)
	self.body = waiting.body
	self.body.visual:SetVisible(true)

	if waiting.look.head ~= self.worn.head then self:PutOnHead(waiting.look) end

	self.worn = waiting.look
end

-- whether what is worn is what was asked for
function META:IsReady()
	return not (self.due or self.waiting)
end

-- before the skeleton takes the meshes of the model
function META:OnAnimatorBind(skeleton)
	local head = self.head

	if not (head and skeleton) then return end

	local face_skin = self.Owner.face_skin

	if face_skin then face_skin:SetWrinkles(head.wrinkles or 1) end

	local taken = {}

	for _, child in ipairs(self.Owner:GetChildrenList()) do
		local primitive = child.visual_primitive
		local material = primitive and primitive:GetMaterial()
		local name = material and tostring(material:GetName()):lower()

		if
			name and
			(
				name:find(head.body_mesh, 1, true) or
				head.model_glasses and
				name:find(head.model_glasses, 1, true)
			)
		then
			taken[#taken + 1] = child
		end
	end

	for _, child in ipairs(taken) do
		child:Remove()
	end

	if RENDER_3D then
		self.primitives = self.primitives or {}
		face_hair.Add(self.Owner.visual, skeleton, head, self.primitives)
	end
end

function META:OnRemove()
	self:RemoveParts()
end

-- another outfit as it is, or as it was when it was worn here before. The head stays when the outfit has none
function META:WearOutfit(name)
	if name == self.Outfit then return end

	local head = self.look and self.look.head
	self.left[self.Outfit] = {head = self.Head, garments = self.Garments, build = self.Build}
	local left = self.left[name] or {}
	local own = files.Outfits:Read(name).skin.head
	self:SetGarments(left.garments or {})
	self:SetBuild(left.build or {})
	self:SetHead(left.head or not own and head or "")
	self:SetOutfit(name)
end

function META:WearHead(name)
	self:SetHead(name == files.Outfits:Read(self.look.outfit).skin.head and "" or name)
end

function META:WearGarment(slot, name)
	local garments = table.copy(self.Garments or {})
	garments[slot] = name ~= (self.look.plain_worn[slot] or wardrobe.Nothing) and name or nil
	self:SetGarments(garments)
end

function META:ChangeBuild(key, value)
	local build = table.copy(self.Build or {})
	build[key] = math.abs(value - (self.look.plain_build[key] or 0)) > 0.0001 and value or nil
	self:SetBuild(build)
end

do
	local function add_slider(out, category, text, key)
		out[#out + 1] = {
			var_name = text,
			key = "Build." .. key,
			category = category,
			category_collapsed = category ~= "body",
			type = "number",
			min = dressing.LowestBuild[key],
			max = 1,
			slider = true,
			get = function(self)
				return self.look and self.look.build[key] or 0
			end,
			set = function(self, value)
				self:ChangeBuild(key, value)
			end,
		}
	end

	local function edit_button(tooltip, on_click)
		return {
			{
				Icon = "edit",
				Tooltip = tooltip,
				OnClick = function()
					on_click()
					return true
				end,
			},
		}
	end

	function META:GetDynamicProperties()
		local out = {
			{
				var_name = "start from",
				key = "WornOutfit",
				type = "string",
				get_enums = wardrobe.GetOutfits,
				get = function(self)
					return self.look and self.look.outfit or self.Outfit
				end,
				set = self.WearOutfit,
				get_row_buttons = function(self)
					if not self.look then return end

					return edit_button("edit it in the clothes editor", function()
						import("lua/body/open_editor.lua")(self.look.outfit)
					end)
				end,
			},
		}

		if not self.look then return out end

		out[2] = {
			var_name = "head",
			key = "WornHead",
			type = "string",
			get_enums = function()
				local names = heads.GetNames()
				-- that of the body itself
				table.remove(names, 1)
				return names
			end,
			get = function(self)
				return self.look and self.look.head or ""
			end,
			set = self.WearHead,
		}

		for _, slot in ipairs(wardrobe.Slots) do
			out[#out + 1] = {
				var_name = slot,
				key = "Garments." .. slot,
				category = "clothes",
				type = "string",
				get_enums = function(self)
					return wardrobe.GetChoices(slot, self.look.body, bodies.Default, self.look.worn)
				end,
				get = function(self)
					return self.look and self.look.worn[slot] or wardrobe.Nothing
				end,
				set = function(self, name)
					self:WearGarment(slot, name)
				end,
				get_row_buttons = function(self)
					if not self.look.worn[slot] then return end

					return edit_button("edit it in the clothes editor", function()
						local look = self.look
						local garment = look.worn[slot]
						import("lua/body/open_editor.lua")(wardrobe.FindWearer(garment, look.body, bodies.Default, look.outfit), garment)
					end)
				end,
			}
		end

		add_slider(out, "body", "muscle", "muscle")
		add_slider(out, "body", "weight", "weight")

		for _, region in ipairs(makehuman.Regions) do
			add_slider(out, region, "muscle", region .. "_muscle")
			add_slider(out, region, "weight", region .. "_weight")
		end

		for _, key in ipairs(makehuman.Sliders) do
			local region, name = key:match("^(%a+)_(.+)$")
			add_slider(out, region, name:gsub("_", " "), key)
		end

		return out
	end
end

return META:Register()
