local prefab = import("goluwa/entities/prefab.lua")
local pvars = import("goluwa/cli/pvars.lua")
local assets = import("goluwa/assets.lua")
local vfs = import("goluwa/vfs.lua")
local event = import("goluwa/event.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local outfit_source = import("lua/outfit_source.lua")
local eye_pose = import("lua/eye_pose.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local outfit = {}
-- outfits are the prefabs under this folder: the built in ones, which stay as they are, and the player's own, which
-- are copies they edit
outfit.Folder = "outfits/"
outfit.CustomFolder = "outfits/custom/"
outfit.DefaultName = "outfits/default"
local selected = pvars.Setup2{
	key = "cl_outfit",
	category = "Game",
	group = "Player",
	default = outfit.DefaultName,
	help = "prefab used as your player outfit, one under outfits/: outfits/default is the generated eye, outfits/source/ has the source player models and outfits/custom/ your own",
}
local head_camera = pvars.Setup2{
	key = "cl_outfit_head_camera",
	category = "Game",
	group = "Player",
	default = false,
	help = "the view and the aim origin follow the middle of the eyes of a source outfit instead of the eye point of the capsule",
}
local head_vertical = pvars.Setup2{
	key = "cl_outfit_head_vertical",
	category = "Game",
	group = "Player",
	default = true,
	help = "the head camera follows the vertical movement of the eyes too (crouching, walking, idle sway), off keeps the height of the capsule eye",
}
local head_smoothing = pvars.Setup2{
	key = "cl_outfit_head_smoothing",
	category = "Game",
	group = "Player",
	default = 0.05,
	min = 0,
	max = 0.5,
	help = "time constant in seconds that smooths the head camera, 0 follows the head exactly",
}
local head_near = pvars.Setup2{
	key = "cl_outfit_head_near",
	category = "Game",
	group = "Player",
	default = 0.05,
	min = 0.001,
	max = 0.3,
	help = "near plane in meters while the head camera is on, it replaces the normal one so it can be much closer, what is closer than this to the camera is not drawn",
}

function outfit.GetHeadNear()
	return head_near:Get()
end

function outfit.GetHeadCamera()
	return head_camera:Get(), head_vertical:Get(), head_smoothing:Get()
end

-- the outfit the local player wears, the default one when what they chose is not there (anymore)
function outfit.GetLocalName()
	local name = selected:Get()

	-- the outfit of a source model is there once its game is mounted
	if not outfit.Exists(name) then outfit_source.Register() end

	if not outfit.Exists(name) then return outfit.DefaultName end

	return name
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

-- makes the local player wear the prefab name from now on. This is also when other players get to see it as it is
-- now: what is changed in it after that stays with the local player until it is worn again
function outfit.Wear(name)
	prefab.Get(name)
	selected:Set(name)
	event.Call("OutfitWorn", name)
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

-- the player's own copy of an outfit that is not theirs: the newest one made of it, or a new one. What an outfit
-- that cannot be changed is edited as
function outfit.GetEditable(name)
	if outfit.IsCustom(name) then return name end

	local found, found_time

	for _, entry in ipairs(
		assets.Enumerate("prefabs", {prefix = "prefabs/" .. outfit.CustomFolder, recursive = true})
	) do
		local custom = prefab.GetAssetName(entry)
		local ok, definition = pcall(prefab.Get, custom)

		if ok and definition.info.Base == name then
			local time = vfs.GetLastModified(prefab.GetPath(custom)) or 0

			if not found or time > found_time then found, found_time = custom, time end
		end
	end

	return found or outfit.Copy(name)
end

-- makes a saved copy of an outfit among the player's own, which is one they can change, and returns its name
function outfit.Copy(name, new_name)
	local source = prefab.Get(name)
	new_name = new_name or outfit.GetFreeName(name)
	local info = prefab.CopyValue(source.info)
	-- what a copy of an outfit that is not the player's own was made from is what clearing it goes back to
	info.Base = not outfit.IsCustom(name) and name or info.Base
	local definition = prefab.Register(
		new_name,
		{
			inputs = prefab.CopyValue(source.inputs),
			entities = prefab.CopyValue(source.entities),
			info = info,
		}
	)
	definition.local_only = true
	prefab.Save(new_name)
	return new_name
end

-- what is left of an outfit when it is cleared: the outfit it was copied from. One that does not know what that was
-- keeps the built in prefabs in it and the body that is animated, with what those hang under
function outfit.GetCleared(name)
	local definition = prefab.Get(name)
	local base = definition.info.Base

	if base and outfit.Exists(base) and base ~= name then
		local source = prefab.Get(base)
		local entities = prefab.CopyValue(source.entities)
		-- the root stays as it is: what wears the outfit has put what it needs on it
		entities[1] = prefab.CopyValue(definition.entities[1])
		return {inputs = prefab.CopyValue(source.inputs), entities = entities}
	end

	local by_guid, keep = {}, {}

	for _, node in ipairs(definition.entities) do
		by_guid[node.guid] = node
	end

	for _, node in ipairs(definition.entities) do
		local components = node.components or {}
		local nested = components.prefab and components.prefab.Path
		local nested_definition = nested and prefab.definitions[prefab.renamed[nested] or nested]
		local kept = node.guid == "root" or
			components.source_pose ~= nil or
			(
				nested_definition and
				nested_definition.builtin
			)

		while kept and node and not keep[node.guid] do
			keep[node.guid] = true
			node = by_guid[node.parent]
		end
	end

	local entities = {}

	for _, node in ipairs(definition.entities) do
		if keep[node.guid] then entities[#entities + 1] = prefab.CopyValue(node) end
	end

	local inputs = {}

	for _, input in ipairs(definition.inputs) do
		local targets = {}

		for _, target in ipairs(input.Targets or {}) do
			if keep[target.Node] or target.Node == "root" then
				targets[#targets + 1] = prefab.CopyValue(target)
			end
		end

		if targets[1] or not (input.Targets and input.Targets[1]) then
			local copy = prefab.CopyValue(input)
			copy.Targets = input.Targets and targets or nil
			inputs[#inputs + 1] = copy
		end
	end

	return {inputs = inputs, entities = entities}
end

function outfit.Clear(name)
	prefab.Restore(name, outfit.GetCleared(name))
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

	if selected:Get() == name then outfit.Wear(outfit.DefaultName) end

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

	if renamed[selected:Get()] then selected:Set(renamed[selected:Get()]) end
end

return outfit
