local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local prefab = import("goluwa/entities/prefab.lua")
-- a part is something added to an entity in one pick: a prefab whose info says Part = true, with a Label, an Icon,
-- a Category and an Order within it. Adding one builds the prefab and unpacks it at once, so what is added is plain
-- entities and not an instance. info.Pick = {Category, Component, Property} asks for an asset first and sets it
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
				if name == HEAD then return HEAD end
			end

			for _, name in ipairs(armature:GetSocketNames()) do
				if name == HEAD then return HEAD end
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

-- adds the part under parent, at the parent's origin or on the head of its character, and returns it and whether
-- it was put on a bone. asset is the path picked for a part with info.Pick
function presets.Create(name, parent, asset)
	local info = prefab.Get(name).info
	local entity = Entity.New{
		Name = asset and asset:match("([^/]+)%.[^/.]+$") or info.Label or name,
		prefab = {Path = name},
	}
	entity:SetTransient(false)
	prefab.Unpack(entity)
	local attachment = presets.GetAttachment(parent)
	entity:SetParent(parent)

	if attachment then entity.transform:SetAttachment(attachment) end

	if asset then
		entity[info.Pick.Component]["Set" .. info.Pick.Property](entity[info.Pick.Component], asset)
	end

	return entity, attachment ~= nil
end

return presets
