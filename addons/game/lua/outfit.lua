local prefab = import("goluwa/entities/prefab.lua")
local pvars = import("goluwa/cli/pvars.lua")
local assets = import("goluwa/assets.lua")
local vfs = import("goluwa/vfs.lua")
local event = import("goluwa/event.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local outfit_source = import("lua/outfit_source.lua")
local eye_pose = import("lua/eye_pose.lua")
local outfit_writer = import("lua/body/outfit_writer.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local outfit = {}
-- outfits are the prefabs under this folder: the built in ones, which stay as they are, and the player's own, which
-- are copies they edit
outfit.Folder = "outfits/"
outfit.CustomFolder = "outfits/custom/"
outfit.DefaultName = "outfits/default"
-- the one outfit of the player's own that has no name yet: what an outfit that is not theirs is loaded into
outfit.DraftName = outfit.CustomFolder .. "untitled"
-- the outfit the local player has on when the game starts: the one of their own by this name, which is saved
-- over like any other. Without it they start in the default one
outfit.AutoloadName = outfit.CustomFolder .. "autoload"
-- what the local player wears now, which lasts until the game is closed
local worn
-- how many times something was put on, the same outfit again included
local worn_count = 0

-- the outfit the local player wears: what they put on since the game started, before that the autoload outfit,
-- and the default one when that is not there (anymore)
function outfit.GetLocalName()
	local name = worn or outfit.AutoloadName

	-- the outfit of a source model is there once its game is mounted
	if not outfit.Exists(name) then outfit_source.Register() end

	if not outfit.Exists(name) then return outfit.DefaultName end

	return name
end

-- what the local player wears from now on, without telling anyone
function outfit.SetLocal(name)
	worn = name
end

-- changes each time an outfit is put on, for what wears it to know that it is to be made again
function outfit.GetWornCount()
	return worn_count
end

function outfit.IsCustom(name)
	return name:starts_with(outfit.CustomFolder)
end

outfit.EyeScript = [=[
local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local aim_pose = import("lua/aim_pose.lua")
local character_scale = import("lua/character_scale.lua")
local META = objects.CreateTemplate("outfit_eye")
local scratch = Quat(0, 0, 0, 1)

local function place(node, from, to)
	local transform = node.transform
	transform:SetPosition(Vec3((from.m30 + to.m30) * 0.5, (from.m31 + to.m31) * 0.5, (from.m32 + to.m32) * 0.5))
	aim_pose.SetBetween(scratch, 0, 1, 0, to.m30 - from.m30, to.m31 - from.m31, to.m32 - from.m32)
	transform:SetRotation(scratch:Copy())
end

function META:Initialize()
	local prefab = self.Owner:GetParent().prefab
	local nodes = {eye = prefab:GetNode("eye")}
	self.head_visuals = {nodes.eye.visual, prefab:GetNode("iris").visual, prefab:GetNode("pupil").visual}
	self.sides = {}

	for i, name in ipairs({"l", "r"}) do
		for _, part in ipairs({"arm_upper", "arm_lower", "hand", "leg_upper", "leg_lower", "foot"}) do
			nodes[part .. "_" .. name] = prefab:GetNode(part .. "_" .. name)
		end

		self.sides[i] = name
	end

	self.nodes = nodes
	self.base_scales = {}

	for name, node in pairs(nodes) do
		self.base_scales[name] = node.transform:GetScale():Copy()
	end

	self:AddGlobalEvent("Update")
end

function META:OnUpdate()
	if not self.player then
		local node = self.Owner:GetParent():GetParent()

		while node:IsValid() and not node.player_avatar do
			node = node:GetParent()
		end

		if not node:IsValid() then return end

		self.player = node
	end

	local player = self.player
	local avatar = player.player_avatar
	local bones = player.procedural_pose:GetBones()
	local nodes = self.nodes
	local scale = character_scale.Get(player)

	if self.applied_scale ~= scale then
		self.applied_scale = scale

		for name, node in pairs(nodes) do
			node.transform:SetScale(self.base_scales[name] * scale)
		end
	end

	local neck = bones.neck
	nodes.eye.transform:SetPosition(Vec3(neck.m30, neck.m31, neck.m32))
	nodes.eye.transform:SetRotation(neck:GetRotation())
	if self.head_hidden ~= avatar.first_person then
		self.head_hidden = avatar.first_person

		for _, visual in ipairs(self.head_visuals) do
			visual:SetViewHidden(avatar.first_person)
		end
	end

	for _, name in ipairs(self.sides) do
		local upperarm, forearm, hand = bones["upperarm_" .. name], bones["forearm_" .. name], bones["hand_" .. name]

		place(nodes["arm_upper_" .. name], upperarm, forearm)
		place(nodes["arm_lower_" .. name], forearm, hand)
		nodes["hand_" .. name].transform:SetPosition(Vec3(hand.m30, hand.m31, hand.m32))
		local thigh, calf, foot = bones["thigh_" .. name], bones["calf_" .. name], bones["foot_" .. name]
		place(nodes["leg_upper_" .. name], thigh, calf)
		place(nodes["leg_lower_" .. name], calf, foot)
		nodes["foot_" .. name].transform:SetPosition(Vec3(foot.m30, foot.m31, foot.m32))
		nodes["foot_" .. name].transform:SetRotation(foot:GetRotation())
	end
end

return META:Register()
]=]

function outfit.GetName(owner_id)
	return "outfit_" .. owner_id:gsub("[^%w_%-%. ]", "_")
end

function outfit.Exists(name)
	return prefab.definitions[name] ~= nil or
		vfs.IsFile(prefab.GetPath(name)) or
		-- one that is listed and made when it is first asked for, like a pac3 outfit
		assets.virtual_assets[assets.categories.prefabs.get_path(name)] ~= nil
end

-- makes the local player wear the prefab name until the game is closed. This is also when other players get to see it as it is
-- now: what is changed in it after that stays with the local player until it is worn again. The one that is worn
-- already is read and made again, as its file may have changed or something in it may have broken. Changes to it that
-- are not saved are kept, while those to the outfit that is taken off are left as its backup
function outfit.Wear(name)
	prefab.Flush()
	local previous = outfit.GetLocalName()

	if previous ~= name and outfit.IsCustom(previous) then
		local definition = prefab.definitions[previous]

		if definition and definition.unsaved then prefab.Reload(previous) end
	end

	if not prefab.Get(name).unsaved then prefab.Reload(name) end

	worn = name
	worn_count = worn_count + 1
	event.Call("OutfitWorn", name)
end

-- wears an outfit to edit it, as it is where it comes from: changes to it that are not saved are left as its
-- backup. One that is not the player's own is copied into the draft
function outfit.Load(name)
	prefab.Flush()
	prefab.Reload(name)
	name = outfit.GetEditable(name, true)
	outfit.Wear(name)
	return name
end

-- the prefabs with changes that are not saved among the outfit that is worn and the prefabs in it
function outfit.GetUnsaved()
	local name = outfit.GetLocalName()
	local names = prefab.GetDependencies(name)
	names[name] = true
	local out = {}

	for _, unsaved in ipairs(prefab.GetUnsaved()) do
		if names[unsaved] then out[#out + 1] = unsaved end
	end

	return out
end

-- a name under the player's own outfits that nothing has yet, base or base followed by a number
function outfit.GetFreeName(base)
	base = base:match("[^/]+$")
	local name, n = outfit.CustomFolder .. base, 2

	while outfit.Exists(name) do
		name = outfit.CustomFolder .. base .. " " .. n
		n = n + 1
	end

	return name
end

-- whether an outfit is the one that has no name yet
function outfit.IsDraft(name)
	return name == outfit.DraftName
end

-- what an outfit is edited as: one of the player's own is itself, any other is copied into the draft, the one
-- outfit of theirs without a name, which is what is asked for when it is saved. The draft that was already made
-- from the same outfit is gone on with unless fresh is set
function outfit.GetEditable(name, fresh)
	if outfit.IsCustom(name) then return name end

	if not fresh and outfit.Exists(outfit.DraftName) then
		local ok, draft = pcall(prefab.Get, outfit.DraftName)
		local base = ok and draft.info.Base

		-- it can know it by the name it used to have
		if ok and (prefab.renamed[base] or base) == name then return outfit.DraftName end
	end

	return outfit.Copy(name, outfit.DraftName)
end

-- a name for an outfit of the player's own from what they typed
function outfit.GetCustomName(text)
	return outfit.CustomFolder .. (text:gsub("[^%w_%-%. ]", "_"))
end

-- saves an outfit of the player's own under another name and wears that. The draft is gone once it has a name
function outfit.SaveAs(name, new_name)
	assert(outfit.IsCustom(new_name), "an outfit is saved among the player's own")

	if new_name == name then
		prefab.Save(name)
		return name
	end

	-- the one that was there by that name is written over
	outfit.Copy(name, new_name)
	-- what was changed went to the new one, the old one is as it was saved
	prefab.Revert(name)
	outfit.Wear(new_name)

	if outfit.IsDraft(name) then outfit.Delete(name) end

	return new_name
end

-- the file of lua/body/outfits that a name typed as builtin/aerith is about, or nil and why there is none. Nothing if it is no such name
function outfit.GetBuiltinFile(text)
	if not text:starts_with("builtin/") then return end

	for _, info in ipairs(outfit_source.Dressed) do
		if info.Name == outfit.Folder .. text then return info.Outfit end
	end

	return nil, "there is no built in outfit made of clothes named " .. text
end

local function get_dressed(name)
	for _, entity in ipairs(prefab.Get(name).entities) do
		local dressed = entity.components and entity.components.dressed_body

		if dressed then return dressed end
	end
end

-- why an outfit can not be written over a built in one, if so
function outfit.GetBuiltinProblem(name)
	local dressed = get_dressed(name)

	if not dressed then
		return "only a body with clothes can be a built in outfit"
	end

	local _, why = outfit_writer.GetData(dressed)
	return why
end

-- makes the body and the clothes of an outfit those of a built in one, in its lua file (GetBuiltinFile). For whoever works on the game: the
-- outfit it is made from stays as it is and goes on being worn, as a built in one only has the body. Returns the path
function outfit.SaveBuiltin(name, file)
	return outfit_writer.Write(file, assert(get_dressed(name), "an outfit without a body"))
end

-- gives an outfit of the player's own another name. It is saved as it is now, and stays worn when it was
function outfit.Rename(name, new_name)
	assert(
		outfit.IsCustom(name) and outfit.IsCustom(new_name),
		"an outfit of the player's own is renamed"
	)
	assert(not outfit.Exists(new_name), "an outfit named " .. new_name .. " already exists")
	local was_worn = outfit.GetLocalName() == name
	outfit.Copy(name, new_name)

	if was_worn then outfit.Wear(new_name) end

	outfit.Delete(name)
	return new_name
end

-- whether an outfit is offered where outfits are listed: one that needs a game that is not mounted is not
function outfit.IsListed(name)
	local listed = assets.virtual_assets[assets.categories.prefabs.get_path(name)]
	return not listed or assets.IsVirtualAssetAvailable(listed)
end

local function get_copy(name)
	local copy = prefab.Snapshot(name)
	-- which outfit that is not the player's own it was made from
	copy.info.Base = not outfit.IsCustom(name) and name or copy.info.Base
	return copy
end

-- makes a saved copy of an outfit among the player's own, which is one they can change, and returns its name
function outfit.Copy(name, new_name)
	new_name = new_name or outfit.GetFreeName(name)
	local definition = prefab.Register(new_name, get_copy(name))
	definition.local_only = true
	prefab.Save(new_name)
	return new_name
end

-- the outfit a cleared one starts again from: a source player model, or the default one while its game is not mounted
function outfit.GetTemplateName()
	if not outfit_source.IsAvailable() then return outfit.DefaultName end

	outfit_source.Register()
	return outfit_source.GetName(outfit_source.Model)
end

-- starts again from a copy of the template, as the outfit without a name. One that has a name stays as it was saved,
-- and what was changed in it and not saved is left as its backup
function outfit.Clear(name)
	local template = outfit.GetTemplateName()

	if outfit.IsDraft(name) then
		prefab.Restore(name, get_copy(template))
		return name
	end

	if outfit.IsCustom(name) then prefab.Reload(name) end

	outfit.Copy(template, outfit.DraftName)
	outfit.Wear(outfit.DraftName)
	return outfit.DraftName
end

function outfit.GetDefault()
	local hue = math.random()
	local limb_material = {Color = Color.FromHSV(hue, 0.55, 0.9), Roughness = 0.5, Metallic = 0}
	local R = eye_pose.EyeRadius
	local entities = {
		{guid = "root", components = {}},
		{
			guid = "eye",
			parent = "root",
			properties = {Name = "eye"},
			components = {
				transform = {},
				model = {
					ModelPath = "models/sphere.lua",
					ModelOptions = {radius = R},
					MaterialConfig = {Color = Color(0.95, 0.94, 0.92, 1), Roughness = 0.15, Metallic = 0},
				},
			},
		},
		{
			guid = "iris",
			parent = "eye",
			properties = {Name = "iris"},
			components = {
				transform = {Position = FORWARD * R * 0.88, Scale = Vec3(1, 1, 0.25)},
				model = {
					ModelPath = "models/sphere.lua",
					ModelOptions = {radius = R * 0.55},
					MaterialConfig = {Color = Color.FromHSV(hue, 0.8, 0.8), Roughness = 0.2, Metallic = 0},
				},
			},
		},
		{
			guid = "pupil",
			parent = "eye",
			properties = {Name = "pupil"},
			components = {
				transform = {Position = FORWARD * R * 0.94, Scale = Vec3(1, 1, 0.25)},
				model = {
					ModelPath = "models/sphere.lua",
					ModelOptions = {radius = R * 0.26},
					MaterialConfig = {Color = Color(0.02, 0.02, 0.02, 1), Roughness = 0.1, Metallic = 0},
				},
			},
		},
		{
			guid = "rig",
			parent = "root",
			properties = {Name = "rig"},
			components = {transform = {}, script = {Source = outfit.EyeScript}},
		},
	}

	for _, side in ipairs({"l", "r"}) do
		local parts = {
			{"arm_upper", eye_pose.ArmLength * 0.5},
			{"arm_lower", eye_pose.ArmLength * 0.5},
			{"leg_upper", eye_pose.LegLength * 0.5},
			{"leg_lower", eye_pose.LegLength * 0.5},
		}

		for _, part in ipairs(parts) do
			entities[#entities + 1] = {
				guid = part[1] .. "_" .. side,
				parent = "root",
				properties = {Name = part[1] .. "_" .. side},
				components = {
					transform = {},
					model = {
						ModelPath = "models/capsule.lua",
						ModelOptions = {radius = eye_pose.LimbRadius, height = part[2] + eye_pose.LimbRadius * 2},
						MaterialConfig = limb_material,
					},
				},
			}
		end

		entities[#entities + 1] = {
			guid = "hand_" .. side,
			parent = "root",
			properties = {Name = "hand_" .. side},
			components = {
				transform = {},
				model = {
					ModelPath = "models/sphere.lua",
					ModelOptions = {radius = eye_pose.LimbRadius * 2.2},
					MaterialConfig = limb_material,
				},
			},
		}
		entities[#entities + 1] = {
			guid = "foot_" .. side,
			parent = "root",
			properties = {Name = "foot_" .. side},
			components = {
				transform = {Scale = Vec3(1, 0.6, 1.8)},
				model = {
					ModelPath = "models/sphere.lua",
					ModelOptions = {radius = eye_pose.FootHeight * 1.6},
					MaterialConfig = limb_material,
				},
			},
		}
	end

	-- it sizes its own parts to the character
	return {inputs = {}, entities = entities, info = {Label = "eye"}}
end

-- removes one of the player's own outfits for good. Worn, the default one is worn instead
function outfit.Delete(name)
	assert(outfit.IsCustom(name), "only an outfit of the player's own is deleted")

	if outfit.GetLocalName() == name then outfit.Wear(outfit.DefaultName) end

	vfs.Delete(prefab.GetPath(name))
	vfs.Delete(prefab.GetBackupPath(name))
	prefab.definitions[name] = nil
	assets.InvalidateIndex("prefabs")
end

function outfit.LoadLocal()
	local name = outfit.GetLocalName()
	local definition = prefab.Get(name)

	if outfit.IsCustom(name) then definition.local_only = true end

	return name
end

prefab.Register(outfit.DefaultName, outfit.GetDefault()).builtin = true

-- the one custom outfit there used to be, and the names outfits used to have
do
	local old = prefab.GetDirectory() .. "player_outfit.prefab"
	local new = prefab.GetPath(outfit.CustomFolder .. "player_outfit")

	if vfs.IsFile(old) and not vfs.IsFile(new) then
		vfs.CreateDirectoriesFromPath("os:" .. new)
		vfs.Write(new, vfs.Read(old))
		vfs.Delete(old)
	end

	local renamed = {
		player_outfit = outfit.CustomFolder .. "player_outfit",
		player_outfit_default = outfit.DefaultName,
		player_outfit_source = outfit_source.GetName(outfit_source.Model),
	}

	for from, to in pairs(renamed) do
		prefab.Rename(from, to)
	end
end

return outfit
