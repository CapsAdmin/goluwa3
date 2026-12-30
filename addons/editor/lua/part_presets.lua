local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Entity = import("goluwa/entities/entity.lua")
local prefab = import("goluwa/entities/prefab.lua")
local event = import("goluwa/event.lua")
-- a part is something added to an entity in one pick: a prefab whose info says Part = true, with a Label, an Icon,
-- a Category and an Order within it. Adding one builds the prefab and unpacks it at once, so what is added is plain
-- entities and not an instance. info.Pick = {Category, Component, Property} asks for an asset first and sets it,
-- as the one entry of a list with List. info.Link = {Component, Property, Node} sets a property of the part to
-- another of its entities, the one named Node, for a part made of more than one
local presets = {}
local HEAD = "head"
local SCRIPT = [[
local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("part_script")

function META:Initialize()
	self:AddGlobalEvent("Update")
end

function META:OnUpdate(dt) end

return META:Register()
]]
local builtin = {
	["parts/group"] = {
		info = {Label = "group", Icon = "entity", Category = "general", Order = 1},
		entities = {{guid = "root", components = {}}},
	},
	-- where the wearer of an outfit sees from
	["parts/first_person_view"] = {
		info = {
			Label = "first person view",
			Icon = "eye",
			Category = "general",
			Order = 3,
			Attachment = "eyes",
		},
		entities = {{guid = "root", components = {first_person_view = {}}}},
	},
	["parts/model"] = {
		info = {
			Label = "model",
			Icon = "cube",
			Category = "general",
			Order = 2,
			Pick = {Category = "models", Component = "model", Property = "ModelPath"},
		},
		entities = {{guid = "root", components = {model = {}}}},
	},
	["parts/light"] = {
		info = {Label = "light", Icon = "power", Category = "effects", Order = 1},
		entities = {
			{
				guid = "root",
				components = {light_point = {Lumen = 800, Range = 10, OcclusionMap = false}},
			},
		},
	},
	["parts/particles"] = {
		info = {Label = "particles", Icon = "palette", Category = "effects", Order = 2},
		entities = {
			{
				guid = "root",
				components = {
					particle_emitter_gpu = {
						MaxParticles = 256,
						Rate = 30,
						Spread = 30,
						Speed = {0.3, 0.8},
						Lifetime = {0.7, 1.4},
						Size = {Keys = {{0, 0.02}, {1, 0}}},
						Drag = 0.4,
						Lit = false,
						GravityScale = -0.05,
						Emissive = 200000,
						Color = {Keys = {{0, Color(1, 0.85, 0.5, 1)}, {1, Color(1, 0.35, 0.1, 0)}}},
					},
				},
			},
		},
	},
	["parts/spot_light"] = {
		info = {Label = "spot light", Icon = "power", Category = "effects", Order = 3},
		entities = {
			{
				guid = "root",
				components = {
					light_spot = {Lumen = 800, Range = 10, InnerCone = 15, OuterCone = 30, OcclusionMap = false},
				},
			},
		},
	},
	["parts/sprite"] = {
		info = {Label = "sprite", Icon = "image", Category = "effects", Order = 4},
		entities = {{guid = "root", components = {sprite = {Size = Vec2(0.15, 0.15)}}}},
	},
	-- a strip from the part to its end, which is moved to where the strip should go
	["parts/beam"] = {
		info = {
			Label = "beam",
			Icon = "minus",
			Category = "effects",
			Order = 5,
			Link = {Component = "beam", Property = "Target", Node = "end"},
		},
		entities = {
			{guid = "root", components = {beam = {Width = 0.02, Bend = 0}}},
			{
				guid = "end",
				parent = "root",
				properties = {Name = "end"},
				components = {transform = {Position = Vec3(0, 0.5, 0)}},
			},
		},
	},
	["parts/sound"] = {
		info = {
			Label = "sound",
			Icon = "play",
			Category = "effects",
			Order = 6,
			Pick = {
				Category = "sounds",
				Component = "sound_emitter",
				Property = "Paths",
				List = true,
			},
		},
		entities = {{guid = "root", components = {sound_emitter = {Loop = true}}}},
	},
	-- what is put under it swings behind it like a weight on a spring
	["parts/jiggle"] = {
		info = {Label = "jiggle", Icon = "move", Category = "behaviour", Order = 2},
		entities = {{guid = "root", components = {spring_follow = {Speed = 1, Strain = 0.5}}}},
	},
	-- what is put under it faces the camera
	["parts/look_at"] = {
		info = {Label = "look at", Icon = "eye", Category = "behaviour", Order = 3},
		entities = {{guid = "root", components = {look_at = {At = "camera"}}}},
	},
	["parts/script"] = {
		info = {Label = "script", Icon = "code", Category = "behaviour", Order = 1},
		entities = {{guid = "root", components = {script = {Source = SCRIPT}}}},
	},
}
local CATEGORY_ORDER = {general = 1, effects = 2, behaviour = 3}

for name, data in pairs(builtin) do
	data.info.Part = true
	prefab.Register(name, data).builtin = true
	-- the name it had before prefabs were in folders
	prefab.Rename("part_" .. name:match("[^/]+$"), name)
end

-- the parts there are, as {Name, Info}, sorted by category and then by order within it
function presets.GetList()
	local list = {}

	for _, name in ipairs(prefab.Find{Part = true}) do
		list[#list + 1] = {Name = name, Info = prefab.Get(name).info}
	end

	table.sort(list, function(a, b)
		local a_category = a.Info.Category or ""
		local b_category = b.Info.Category or ""

		if a_category ~= b_category then
			local a_order = CATEGORY_ORDER[a_category] or math.huge
			local b_order = CATEGORY_ORDER[b_category] or math.huge

			if a_order ~= b_order then return a_order < b_order end

			return a_category < b_category
		end

		local a_order = a.Info.Order or math.huge
		local b_order = b.Info.Order or math.huge

		if a_order ~= b_order then return a_order < b_order end

		return a.Name < b.Name
	end)

	return list
end

-- the bone a new part under parent hangs on: the head of the character it is on. Nothing for a parent that is on
-- a bone itself (a part under a hat sits on the hat), and for one that is not on a character
function presets.GetAttachment(parent)
	local current = parent

	while current:IsValid() do
		local armature = current.armature

		if armature then
			for _, name in ipairs(armature:GetBoneNames()) do
				if name == HEAD then return HEAD, armature end
			end

			for _, name in ipairs(armature:GetSocketNames()) do
				if name == HEAD then return HEAD, armature end
			end

			return nil
		end

		if current.transform and current.transform:GetAttachment() ~= "root" then
			return nil
		end

		current = current:GetParent()
	end

	return nil
end

-- the socket of a character that is where its head is and faces forward with y up, which the head itself need
-- not: the bone of a model has the axes its maker gave it
local UPRIGHT = {[HEAD] = "mouth"}

-- puts a model that was made to be worn on the head where it is worn: whoever reads the model says where that is
-- (GetModelWornFit gives what it is worn on, and how it is turned and moved on a head that faces forward with y
-- up). Without that the model is left at the head's origin, turned as the head's bone is
function presets.Fit(entity, attachment, armature, asset)
	local worn_on, rotation, position = event.Call("GetModelWornFit", asset)

	if worn_on ~= attachment then return false end

	local upright = armature:GetSocketRotation(UPRIGHT[attachment])

	if upright then
		rotation = upright * rotation
		position = upright:VecMul(position)
	end

	entity.transform:SetRotation(rotation)
	entity.transform:SetPosition(position)
	return true
end

-- points the property a part's info.Link names at its other entity: by the name that entity has as a node once
-- the part is taken into a prefab, which is the one its entity has
local function link_nodes(entity, link)
	local function find(parent)
		for _, child in ipairs(parent:GetChildren()) do
			if child:GetName() == link.Node then return child end

			local found = find(child)

			if found then return found end
		end
	end

	local target = find(entity)

	if not target then return end

	local component = entity[link.Component]
	component["Set" .. link.Property](component, target:GetGUID())
end

-- parent or the first model under it that has the attachment or bone
local function find_model_with(parent, attachment)
	local animator = parent.animator

	if animator and animator:GetBoneMatrix(attachment) then return parent end

	for _, child in ipairs(parent:GetChildren()) do
		local found = find_model_with(child, attachment)

		if found then return found end
	end
end

-- adds the part under parent, at the parent's origin or on the head of its character, and returns it and whether
-- it was put on a bone. asset is the path picked for a part with info.Pick
function presets.Create(name, parent, asset)
	local info = prefab.Get(name).info
	local entity = Entity.New{
		Name = asset and asset:match("([^/]+)%.[^/.]+$") or info.Label or name,
		prefab = {Path = name},
	}
	prefab.Unpack(entity)

	-- all of a part is kept, not only its first entity
	local function keep(node)
		node:SetTransient(false)

		for _, child in ipairs(node:GetChildren()) do
			keep(child)
		end
	end

	keep(entity)

	if info.Link then link_nodes(entity, info.Link) end

	local attachment, armature = presets.GetAttachment(parent)

	-- a part that belongs on an attachment of a model goes under the model, which is what has it
	if info.Attachment then
		local model = find_model_with(parent, info.Attachment)

		if model then parent, attachment, armature = model, info.Attachment, nil end
	end

	entity:SetParent(parent)

	if attachment then entity.transform:SetAttachment(attachment) end

	if asset then
		local component = entity[info.Pick.Component]
		component["Set" .. info.Pick.Property](component, info.Pick.List and {asset} or asset)
	end

	local model = entity.visual and entity.visual:GetModelPath() or asset

	if attachment and model and not (info.Pick and info.Pick.List) then
		presets.Fit(entity, attachment, armature, model)
	end

	return entity, attachment ~= nil
end

return presets
