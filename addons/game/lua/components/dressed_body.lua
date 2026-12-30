local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
local objects = import("goluwa/objects/objects.lua")
local data_files = import("goluwa/data_files.lua")
local Entity = import("goluwa/entities/entity.lua")
local system = import("goluwa/system.lua")
local tasks = import("goluwa/tasks.lua")
local background = import("goluwa/render3d/procedural/background.lua")
local face_hair = import("lua/hair/face_hair.lua")
local live_face = RENDER_3D and import("lua/body/live_face.lua")
local live_clothes = RENDER_3D and import("lua/body/live_clothes.lua")
local garment_controls = import("lua/body/garment_controls.lua")
local heads = import("lua/body/heads.lua")
local bodies = import("lua/body/bodies.lua")
local files = import("lua/body/garment_files.lua")
local dressing = import("lua/body/dressing.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local wardrobe = import("lua/body/wardrobe.lua")
local makehuman = import("lua/body/makehuman.lua")
local people = import("lua/body/people.lua")
local hanging_skirt = import("lua/components/hanging_skirt.lua")
-- how long nothing has to change until the body is made again, or a slider that is dragged would make many
local SETTLE = 0.3
-- how many frames a body that has loaded may take to get its bones
local BIND_FRAMES = 10
-- a character made of parts: the head of one that has its own model (lua/body/heads.lua), with its hair, on a body of ours that
-- wears garments. The model of its entity is the character the head is from, which has its other meshes taken out, and the body
-- is a model of its own that goes along with the bones of that. So is the hair. Both are made here and are not saved. With a head of
-- its own (heads.Own) the model of its entity is the whole body, and only the hair is another.
-- What is changed is worn once it has loaded, until then it looks as before
local META = objects.CreateTemplate("dressed_body")
META.Network = {Person = {"number", 0.5, "reliable"}}
META:StartStorable()
-- what it starts from (lua/body/outfits), the others say what is different. All are edited as the rows GetDynamicProperties gives
META:GetSet("Outfit", "", {callback = "OnPartsChanged", Hidden = true})
-- a name of heads.List, empty is that of the outfit
META:GetSet("Head", "", {callback = "OnPartsChanged", Hidden = true})
-- the garments that are worn instead of those of the outfit, by slot, see wardrobe.Change. One that was changed here is not a name but has all
-- of it, see garment_files.GetGarment
META:GetSet("Garments", nil, {type = "table", callback = "OnPartsChanged", Hidden = true})
-- what of the build is different, see makehuman.GetShape
META:GetSet("Build", nil, {type = "table", callback = "Rebuild", Hidden = true})
-- a number of lua/body/people.lua whose settings those above are changes of, 0 for nobody
META:GetSet("Person", 0, {callback = "OnPersonChanged", Hidden = true})
META:EndStorable()

function META:Initialize()
	self.initialized = true
	-- what was different in the outfits it had before, to go back to one as it was
	self.left = {}
	self:Rebuild()
	self:AddGlobalEvent("Update")
	self:AddGlobalEvent("LateUpdate")
	self:AddGlobalEvent("GarmentsSaved")
end

-- the look it has now, for SetCompared
function META:GetParts()
	return {
		Outfit = self.Outfit,
		Head = self.Head,
		Garments = table.copy(self.Garments or {}),
		Build = table.copy(self.Build or {}),
		Person = self.Person,
	}
end

-- shows another look in place of its own, only here and without changing any of its properties, nil for its own again
function META:SetCompared(parts)
	if self.compared == parts then return end

	self.compared = parts
	self:Rebuild()
end

-- what it is to look like: the outfit with and without what is different, and the model of the body
local function get_look(self)
	-- another look can be there for a moment, see SetCompared
	local from = self.compared or self
	local person = from.Person > 0 and
		people.Get(math.min(math.floor(from.Person), people.Most)) or
		{}
	local outfit = from.Outfit ~= "" and from.Outfit or person.outfit or ""
	local data = data_files.IsName(outfit) and files.Outfits:TryRead(outfit)

	-- it can be one of another player that is not here
	if not data then
		-- nothing has been chosen yet
		if outfit == "" and not self.worn then return end

		outfit = (heads.List[from.Head] or heads.List.breen).outfit
		data = files.Outfits:Read(outfit)
	end

	local clean = dressing.Clean(
		data,
		{
			head = from.Head ~= "" and from.Head or person.head,
			garments = table.merge(table.copy(person.garments or {}), from.Garments or {}),
			build = table.merge(table.copy(person.build or {}), from.Build or {}),
		}
	)
	local head, garments, build = clean.head, clean.garments, clean.build
	-- the build that the sliders start from
	local plain = dressing.Change(data, {head = head, garments = person.garments, build = person.build})
	local changed = dressing.Change(data, {head = head, garments = garments, build = build})
	local look = {
		outfit = outfit,
		data = changed,
		body = data.body or bodies.Default,
		head = changed.skin.head,
		plain_build = plain.build,
		build = changed.build,
		plain_worn = wardrobe.GetWorn(plain.layers),
		worn = wardrobe.GetWorn(changed.layers),
	}
	-- the haircut is a model of its own, and colors are of the materials (ApplyLooks), so the body stays the same with others
	build = face_shapes.RemoveLooks(build)
	build.hair = nil
	look.parts = {outfit = outfit, head = head or "", garments = garments, build = build}

	-- an outfit as it is has a model of its own, which is made only once
	if head or next(garments) or next(build) then
		look.path = "models/body/generators/dressed.lua"
		look.config = look.parts
	else
		look.path = "models/body/clothes/" .. outfit .. ".lua"
	end

	look.generator = look.config and "dressed" or outfit
	local model_key = look.path .. table.serialize_sorted(look.config or {})

	-- the same table is the same model
	for _, other in ipairs{self.worn or false, self.waiting and self.waiting.look or false} do
		if other and other.model_key == model_key then
			look.config = other.config

			break
		end
	end

	look.model_key = model_key
	local info = heads.List[look.head]
	-- the model that the entity has, and the hair on it: model, config and rotation
	look.model = info and {path = info.model} or {path = look.path, config = look.config}
	look.is_whole = not info
	look.hair = info and info.hair or not info and dressing.GetHair(changed.build) or nil
	local hair_key = table.serialize_sorted(look.hair and {look.hair.model, look.hair.config or {}} or {})
	look.head_key = (info and look.head or model_key) .. hair_key
	look.key = model_key .. hair_key
	-- those with the same one are only different in the sliders of the face and the body
	look.slider_key = table.serialize_sorted{outfit, look.head, garments, dressing.RemoveSliders(look.build)}
	return look
end

local function remove(entity)
	if entity and entity:IsValid() then entity:Remove() end
end

-- only one at a time, they share what they are made with
local is_preparing = false

-- cuts the clothes of a look while the game goes on, since it takes seconds, and calls done. What is left when the model is
-- loaded is quick
local function prepare_clothes(look, done)
	if import("lua/body/body.lua").IsCached(look.generator, look.config) then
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

-- makes the models of a look on another thread, or without one only what takes longest here, and calls done. Returns the jobs that are left.
-- worn is what is seen until then, if anything
local function prepare_models(look, done, worn)
	local jobs = {}

	if not bodies.IsAvailable() then
		done()
		return jobs
	end

	local body, hair = import("lua/body/body.lua"), import("lua/hair/hair.lua")

	if not background.IsAvailable(body) then
		prepare_clothes(look, done)
		return jobs
	end

	local left = 1
	-- whoever changes something of somebody changes it again. The model of how they are in the end is made when they are worn the next time the
	-- game runs. There are only so many outfits as they are, which are kept
	local is_draft = worn ~= nil and look.config ~= nil

	local function finish()
		left = left - 1

		if left == 0 then done() end
	end

	local function make(library, name, config)
		left = left + 1
		jobs[#jobs + 1] = background.Build(library, name, config, finish, is_draft, worn ~= nil)
	end

	make(body, look.generator, look.config)

	if look.is_whole and look.hair then make(hair, "fitted", look.hair.config) end

	finish()
	return jobs
end

-- not shown yet
function META:MakeBody(look)
	if look.is_whole then return end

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
	self.looks = look
	self:UpdateLooks()

	if self.live then
		if look.is_whole and self.worn and self.worn.slider_key == look.slider_key then
			self.live:Follow(look.generator, look.config, look.build)
		else
			self.live:Remove()
			self.live = nil

			-- whoever moves one slider moves the next
			if look.is_whole then
				self.live = self:MakeLiveFace(look)
				self.live:Prepare()
			end
		end
	end

	self.head = heads.List[look.head]
	self.model = look.model
	remove(self.hair)
	self.hair = nil
	self:KeepModel()

	if RENDER_3D and look.hair then
		self.hair = Entity.New{
			Name = "hair",
			Parent = self.Owner,
			Transient = true,
			transform = {Attachment = heads.Bone, Rotation = look.hair.rotation},
			visual = {Visible = false, ModelConfig = look.hair.config, ModelPath = look.hair.model},
		}
	end
end

-- the colors of a look, and its face and body on the model that is there
function META:ShowFace(look)
	if not (self.looks and look.is_whole) then return end

	self.looks = look
	self:UpdateLooks()
	local rig = self.Owner.animator and self.Owner.animator:GetRig()

	if not (RENDER_3D and rig and live_face.IsAvailable()) then return end

	if self.live and self.live.rig and self.live.rig ~= rig then
		self.live:Unbind()
	end

	if look.key == self.worn.key then
		if self.live then self.live:Clear() end

		return
	end

	self.live = self.live or self:MakeLiveFace(self.worn)
	self.live:Set(rig, look.build)
end

-- the editor asks for the rows to show them, and whoever sees the sliders of the face moves one of them next
function META:PrepareLiveFace()
	if not RENDER_3D or self.live or not live_face.IsAvailable() then return end

	-- of the model that is there
	if self.model and self.worn and self.worn.is_whole and self.looks then
		self.live = self:MakeLiveFace(self.worn)
		self.live:Prepare()
	end
end

-- the same for whoever sees the rows of the clothes
function META:PrepareLiveClothes()
	if RENDER_3D and self.worn and self.model and live_clothes.IsAvailable() then
		self:GetLiveClothes():Prepare(self.worn.parts)
	end
end

-- the clothes of a look on the model that is there, if they can go with the head that it has. Returns true if they do
function META:ShowClothes(look)
	local worn = self.worn

	if
		not live_clothes.IsAvailable() or
		look.head ~= worn.head or
		look.build.body ~= worn.build.body or
		not self.model or
		not look.is_whole and
		not self.body
	then
		self:RemoveLiveClothes()
		return false
	end

	self:GetLiveClothes():Set(look.parts, look.worn)
	return true
end

function META:GetLiveClothes()
	self.clothes = self.clothes or
		live_clothes.New(self.Owner, function(visual)
			self:ApplyLooks(visual)
		end)
	self.clothes:SetBase(self.worn, not self.worn.is_whole and self.body or nil)
	return self.clothes
end

-- what garment_target.lua drags: the clothes that are seen (clothes_warp.lua), if they are on a rig
function META:GetClothesModel(rig)
	if not self.worn or not live_clothes.IsAvailable() then return end

	local model = self:GetLiveClothes():GetModel()
	return model and (not rig or model.warp.rig == rig) and model.warp or nil
end

function META:RemoveLiveClothes()
	if self.clothes then self.clothes:Clear() end
end

function META:MakeLiveFace(look)
	return live_face.New(
		look.generator,
		look.config,
		look.build,
		look.slider_key,
		look.data,
		function(size, offset, worn)
			if self.Owner.cloth then self.Owner.cloth:SetWorn(worn) end

			local hair = self.hair

			if not (hair and hair:IsValid()) then return end

			hair.transform:SetScale(Vec3(size[1], size[2], size[3]))
			hair.transform:SetPosition(hair.transform:GetRotation():VecMul(Vec3(offset[1], offset[2], offset[3])))
		end
	)
end

-- the skin and the hair of a head of its own have materials that only this one has, by what they are made of
function META:UpdateLooks()
	for _, own in pairs(self.materials or {}) do
		own.library.UpdateMaterial(
			own.material,
			own.recipe.kind,
			dressing.GetMaterial(own.recipe, self.looks.build).data
		)
	end
end

function META:ApplyLooks(visual)
	local primitives = visual and visual.ModelPrimitives

	if not (RENDER_3D and self.looks and self.looks.is_whole and primitives) then
		return
	end

	self.applied = self.applied or table.weak("k")

	if self.applied[primitives] == #primitives then return end

	self.applied[primitives] = #primitives
	self.materials = self.materials or {}

	for _, primitive in ipairs(primitives) do
		local material = primitive:IsValid() and primitive:GetMaterial()
		local recipe = material and material.procedural_recipe
		local wanted = recipe and dressing.GetMaterial(recipe, self.looks.build)

		if wanted then
			local library = material.procedural_library
			local key = library.namespace .. wanted.kind .. (wanted.data.base or "")
			self.materials[key] = self.materials[key] or
				{
					library = library,
					recipe = recipe,
					material = library.NewMaterial(wanted.kind, wanted.data),
				}
			primitive:SetMaterial(self.materials[key].material)
		end
	end
end

-- the model is that of the head, also when it is set to another one after this, as an outfit that is loaded does
function META:KeepModel()
	local model, wanted = self.Owner.model, self.model

	if not (wanted and model) then return end

	if model.ModelPath ~= wanted.path or model.ModelOptions ~= wanted.config then
		-- the visual stays, without which the editor would make all its rows again
		model:SetGenerated(wanted.path, wanted.config)
	end
end

-- what is on the bones of the model is seen once there are any
function META:ShowParts()
	local visual, animator = self.Owner.visual, self.Owner.animator

	if not visual or visual.Loading or not animator or not animator:GetRig() then
		return
	end

	-- other clothes can be there instead for now, see live_clothes.lua
	local body = not (self.clothes and self.clothes:IsShown()) and self.body or false

	for _, part in ipairs{body, self.hair or false} do
		if part and part == self.hair and part:IsValid() then
			self:ApplyLooks(part.visual)
		end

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

-- which rows there are and what can be chosen in them
local function get_rows_key(look)
	if not look then return "" end

	local names = {}

	for slot, garment in pairs(look.worn) do
		names[slot] = files.GetGarmentName(garment)
	end

	return table.serialize_sorted{look.outfit, look.head, look.build.body, names}
end

function META:OnPartsChanged()
	local before = get_rows_key(self.look)
	self:Rebuild()

	-- not while one garment is changed
	if self.initialized and get_rows_key(self.look) ~= before then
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

	-- only colors are different, which takes no model. Whoever waits for it to be made knows it by its table
	local waiting = self.waiting and self.waiting.look
	local same = self.worn and
		self.worn.key == look.key and
		self.worn or
		waiting and
		waiting.key == look.key and
		waiting

	if same then
		if same ~= waiting then self:StopWaiting() end

		self.look, self.due = same, nil

		for key, value in pairs(look) do
			same[key] = value
		end

		if same == self.worn then self:RemoveLiveClothes() end

		if same == self.worn or same.slider_key == self.worn.slider_key then
			self:ShowFace(same)
		elseif RENDER_3D then
			self:ShowClothes(same)
		end

		return
	end

	if self.worn and look.slider_key == self.worn.slider_key then
		-- what is loading would be a step back
		self:StopWaiting()
		self:RemoveLiveClothes()
		self:ShowFace(look)
	elseif self.worn and RENDER_3D and self:ShowClothes(look) then
		self:StopWaiting()
		self:ShowFace(look)
	end

	if self.worn and RENDER_3D then
		self.due = system.GetElapsedTime() + SETTLE
		return
	end

	self.worn = look

	if RENDER_3D and look.is_whole then
		-- there is nothing to see until it is made
		prepare_models(look, function()
			if self:IsValid() and self.worn == look and not self.model then
				self:PutOnHead(look)
			end
		end)

		return
	end

	self:PutOnHead(look)

	if RENDER_3D then self.body = self:MakeBody(look) end
end

function META:OnPersonChanged()
	if self.Person > 0 then
		self.Owner:CallLocalEvent("OnPersonDressed", people.Get(math.min(math.floor(self.Person), people.Most)))
	end

	self:OnPartsChanged()
end

function META:RemoveParts()
	self:StopWaiting()
	remove(self.body)
	remove(self.hair)
	self.body, self.hair, self.head, self.worn, self.due, self.model = nil, nil, nil, nil, nil, nil

	if self.live then self.live:Remove() end

	self:RemoveLiveClothes()
	self.looks, self.materials, self.applied, self.live = nil, nil, nil, nil
end

function META:StopWaiting()
	if self.waiting then
		remove(self.waiting.body)

		for _, job in pairs(self.waiting.jobs or {}) do
			background.Cancel(job)
		end
	end

	self.waiting = nil
end

-- loads what is to be worn next without showing it
function META:Prepare(look)
	self:StopWaiting()

	if look.key == self.worn.key then return end

	local waiting = {look = look, loading = 0, frames = 0}
	self.waiting = waiting
	local model_loader = import("goluwa/render3d/model/loader.lua")

	local function loaded()
		waiting.loading = waiting.loading - 1
	end

	local function load(path, config)
		waiting.loading = waiting.loading + 1
		model_loader.LoadModel(path, loaded, nil, loaded, config)
	end

	waiting.jobs = prepare_models(
		look,
		function()
			if self:IsValid() and self.waiting == waiting then
				waiting.is_cut = true
				waiting.body = self:MakeBody(look)

				if look.is_whole then load(look.path, look.config) end

				if look.hair and look.head_key ~= self.worn.head_key then
					load(look.hair.model, look.hair.config)
				end
			end
		end,
		self.worn
	)

	if look.head_key == self.worn.head_key then return end

	if not look.is_whole then load(look.model.path) end
end

function META:OnUpdate()
	self:KeepModel()
	self:ApplyLooks(self.Owner.visual)
	self:ShowParts()

	if self.clothes then self.clothes:Update() end

	if self.is_held then return end

	if self.due and system.GetElapsedTime() >= self.due then
		self.due = nil
		self:Prepare(self.look)
	end

	local waiting = self.waiting

	if
		not waiting or
		waiting.loading > 0 or
		not waiting.is_cut or
		waiting.body and
		waiting.body.visual.Loading
	then
		return
	end

	waiting.frames = waiting.frames + 1

	if
		waiting.body and
		not waiting.body.animator:GetRig()
		and
		waiting.frames < BIND_FRAMES
	then
		return
	end

	self.waiting = nil
	remove(self.body)
	self.body = waiting.body

	if self.body then self.body.visual:SetVisible(true) end

	self:RemoveLiveClothes()

	if waiting.look.head_key ~= self.worn.head_key then
		self:PutOnHead(waiting.look)
	end

	self.worn = waiting.look
end

-- the skirt of a jacket that is a part of the model, that of a body of its own goes along by its hanging_skirt
function META:OnLateUpdate()
	if not (self.worn and self.worn.is_whole) then return end

	local animator = self.Owner.animator
	local rig = animator and animator:GetRig()

	if not rig or not rig.bone_indices.skirt_front_r then return end

	self.skirt = self.skirt or setmetatable({}, {__index = hanging_skirt})
	self.skirt:OnBonesMerged(rig, rig)
	animator:Refresh()
end

function META:IsFemale()
	local look = self.worn
	return look ~= nil and look.build.body == "female"
end

-- whether what is worn is what was asked for
function META:IsReady()
	return not (self.due or self.waiting)
end

-- the point between the eyes, which the models of others have as an attachment and a body with its own head does not. The view of
-- an outfit is on it, whichever head is worn
local function add_eye_point(skeleton)
	local eyes = skeleton.Eyes

	if skeleton.Attachments or not eyes then return end

	local x, y, z = 0, 0, 0
	local index

	for _, eye in ipairs(eyes) do
		index = skeleton:GetBoneIndex(eye.name)
		local bind = skeleton.BindLocal + index * Skeleton.PoseSize
		x, y, z = x + bind[0] / #eyes, y + bind[1] / #eyes, z + bind[2] / #eyes
	end

	-- both are on the same bone, and turned like the model
	local bind = skeleton.BindLocal + index * Skeleton.PoseSize
	local matrix = Matrix44():Identity()
	matrix:SetRotation(Quat(bind[3], bind[4], bind[5], bind[6]))
	matrix:SetTranslation(x, y, z)
	skeleton.Attachments = {
		eyes = {bone = skeleton.BoneNames[skeleton.parents[index] + 1], matrix = matrix},
	}
end

-- before the skeleton takes the meshes of the model
function META:OnAnimatorBind(skeleton)
	local head = self.head

	if skeleton then add_eye_point(skeleton) end

	local face_skin = self.Owner.face_skin
	self:ApplyLooks(self.Owner.visual)

	if skeleton and self.model and face_skin then
		face_skin:SetWrinkles(head and head.wrinkles or 1)
	end

	if not (head and skeleton) then return end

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
	-- nobody in particular any more, whose clothes would be on top
	self:SetPerson(0)
	self:SetGarments(left.garments or {})
	self:SetBuild(left.build or {})
	self:SetHead(left.head or not own and head or "")
	self:SetOutfit(name)
end

-- somebody of lua/body/people.lua as they are
function META:WearPerson(number)
	self:SetGarments({})
	self:SetBuild({})
	self:SetHead("")
	self:SetOutfit("")
	self:SetPerson(number)
end

function META:WearHead(name)
	local own = files.Outfits:Read(self.look.outfit).skin.head or heads.Own
	self:SetHead(name == own and self.Person == 0 and "" or name)
end

function META:WearGarment(slot, name)
	local garments = table.copy(self.Garments or {})
	garments[slot] = name ~= (self.look.plain_worn[slot] or wardrobe.Nothing) and name or nil
	self:SetGarments(garments)
end

-- a control of garment_controls.List, for the garment that is worn in a slot. It is only different for whoever wears it here
function META:ChangeGarment(slot, key, value)
	self:WearGarment(slot, garment_controls.Change(self.look.worn[slot], key, value))
end

local function change_build(self, build, key, value)
	local plain = self.look.plain_build[key]

	if plain == nil and type(value) == "number" then
		plain = face_shapes.GetDefault(key, self.look.build.body)
	end

	local is_other = value ~= plain

	if type(value) == "number" then
		is_other = math.abs(value - plain) > 0.0001
	end

	build[key] = is_other and value or nil
end

function META:ChangeBuild(key, value)
	self:ChangeBuilds{[key] = value}
end

-- several at once, by their keys
function META:ChangeBuilds(values)
	local build = table.copy(self.Build or {})

	for key, value in pairs(values) do
		change_build(self, build, key, value)
	end

	self:SetBuild(build)
end

-- while it is held the model stays, whatever is changed, and only the live face follows. For whoever has a place of it in hand (face_drag.lua)
function META:SetHeld(is_held)
	self.is_held = is_held

	if not is_held and self.due then self.due = system.GetElapsedTime() + SETTLE end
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
				return self.look and
					(
						self.look.build[key] or
						face_shapes.GetDefault(key, self.look.build.body)
					)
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

	local function add_face_buttons(self, out)
		if not (RENDER_3D and RENDER_2D) or not self.look or heads.List[self.look.head] then
			return
		end

		import("lua/drag_tool.lua").AddRows(
			out,
			self,
			{
				text = "drag the face",
				button = "Edit face",
				key = "Face",
				name = "face",
				new = import("lua/body/shape_target.lua").New,
			}
		)
	end

	local function add_clothes_buttons(self, out)
		if not (RENDER_3D and RENDER_2D) or not self.look or not live_clothes.IsAvailable() then
			return
		end

		import("lua/drag_tool.lua").AddRows(
			out,
			self,
			{
				text = "drag the clothes",
				button = "Edit clothes",
				key = "Clothes",
				name = "clothes",
				new = import("lua/body/garment_target.lua").New,
			}
		)
	end

	function META:GetDynamicProperties()
		self:PrepareLiveFace()
		self:PrepareLiveClothes()
		local out = {}
		add_face_buttons(self, out)
		add_clothes_buttons(self, out)
		table.insert(
			out,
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
			}
		)
		out[#out + 1] = {
			var_name = "random person",
			key = "RandomPerson",
			type = "number",
			min = 0,
			max = people.Most,
			get = function(self)
				return self.Person
			end,
			set = function(self, value)
				self:WearPerson(math.floor(value))
			end,
			get_row_buttons = function(self)
				return {
					{
						Icon = "user",
						Tooltip = "somebody else",
						OnClick = function()
							self:WearPerson(math.random(1, people.Most))
							return true
						end,
					},
				}
			end,
		}

		if not self.look then return out end

		out[#out + 1] = {
			var_name = "head",
			key = "WornHead",
			type = "string",
			get_enums = function()
				return heads.GetNames()
			end,
			get = function(self)
				return self.look and self.look.head or heads.Own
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
					return self.look and files.GetGarmentName(self.look.worn[slot]) or wardrobe.Nothing
				end,
				set = function(self, name)
					self:WearGarment(slot, name)
				end,
				get_row_buttons = function(self)
					if not self.look.worn[slot] then return end

					local buttons = edit_button("edit what it is made from in the clothes editor", function()
						local look = self.look
						local garment = files.GetGarmentName(look.worn[slot])
						import("lua/body/open_editor.lua")(wardrobe.FindWearer(garment, look.body, bodies.Default, look.outfit), garment)
					end)
					table.insert(
						buttons,
						1,
						{
							Icon = "undo",
							Tooltip = "as it was before it was changed here",
							OnClick = function()
								self:WearGarment(slot, files.GetGarmentName(self.look.worn[slot]))
								return true
							end,
						}
					)
					return buttons
				end,
			}

			if
				self.look.worn[slot] and
				garment_controls.IsCloth(files.GetGarment(self.look.worn[slot]))
			then
				out[#out + 1] = {
					var_name = slot .. " material",
					key = "Garments." .. slot .. ".material",
					category = "clothes",
					type = "string",
					get_enums = garment_controls.GetMaterials,
					get = function(self)
						local garment = self.look and self.look.worn[slot]
						return garment and files.GetGarment(garment).material or ""
					end,
					set = function(self, name)
						self:WearGarment(slot, garment_controls.ChangeMaterial(self.look.worn[slot], name))
					end,
				}
			end

			for _, control in ipairs(self.look.worn[slot] and garment_controls.Get(self.look.worn[slot]) or {}) do
				out[#out + 1] = {
					var_name = slot .. " " .. control.key,
					key = "Garments." .. slot .. "." .. control.key,
					category = "clothes",
					type = "number",
					min = control.low,
					max = control.high,
					slider = true,
					get = function(self)
						local garment = self.look and self.look.worn[slot]
						return garment and garment_controls.GetValue(garment, control.key) or 0
					end,
					set = function(self, value)
						if self.look.worn[slot] then self:ChangeGarment(slot, control.key, value) end
					end,
				}
			end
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

		-- the heads of other models have the face they have
		if heads.List[self.look.head] then return out end

		for _, info in ipairs{{"body", "body"}, {"hair", "hair"}, {"beard", "hair"}} do
			local key, category = unpack(info)
			out[#out + 1] = {
				var_name = key == "hair" and "haircut" or key,
				key = "Build." .. key,
				category = category,
				type = "string",
				get_enums = function()
					return dressing.BuildChoices[key]
				end,
				get = function(self)
					return self.look and (self.look.build[key] or dressing.GetDefault(self.look.build, key))
				end,
				set = function(self, value)
					self:ChangeBuild(key, value)
				end,
			}
		end

		out[#out + 1] = {
			var_name = "random face",
			key = "Build." .. face_shapes.Seed,
			category = "face",
			category_collapsed = true,
			type = "number",
			min = 0,
			max = face_shapes.MostSeed,
			get = function(self)
				return self.look and self.look.build[face_shapes.Seed] or 0
			end,
			set = function(self, value)
				self:ChangeBuild(face_shapes.Seed, math.floor(value))
			end,
			get_row_buttons = function(self)
				return {
					{
						Icon = "user",
						Tooltip = "another one",
						OnClick = function()
							self:ChangeBuild(face_shapes.Seed, math.random(1, face_shapes.MostSeed))
							return true
						end,
					},
				}
			end,
		}

		-- the main ones, and then all others by the part they are of
		for _, is_main in ipairs{true, false} do
			for _, info in ipairs(face_shapes.Sliders) do
				if info.is_main == is_main then
					local name = info.part == "face" and info.name or info.part .. " " .. info.name
					add_slider(
						out,
						info.part == "hair" and
							"hair" or
							is_main and
							"face" or
							"face: " .. info.part,
						is_main and name or info.name,
						info.key
					)
				end
			end
		end

		return out
	end
end

return META:Register()
