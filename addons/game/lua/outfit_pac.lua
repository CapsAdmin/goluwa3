local prefab = import("goluwa/entities/prefab.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local outfit_source = import("lua/outfit_source.lua")
local pac_outfit = import("addons/source_loader/lua/source_loader/pac_outfit.lua")
-- a pac3 outfit as an outfit prefab: the Source player model of outfit_source with the outfit's parts on its bones
local outfit_pac = {}
-- pac3's names for the ways a player holds a weapon that are not what the sequences are named after
local STANCES = {smg = "smg1", duel = "dual", meleeangry = "melee_angry", normal = "all"}
-- holds whoever wears the outfit in a sequence or a stance (the states of animations/forced.lua)
local WEARER_SCRIPT = [=[
local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("pac_wearer")
META:StartStorable()
-- what the wearer can be held in, in the order of the outfit: {Sequence = the arg of the "sequence" state} or
-- {Stance = the arg of the "stance" state}, each with the Events that hide it if any (pac_event.lua). The last
-- of each kind that is shown is the one the wearer is in
META:GetSet(
	"Animations",
	nil,
	{
		type = "table",
		shape = {
			list = {
				fields = {
					{key = "Sequence", type = "string", optional = true},
					{key = "Stance", type = "string", optional = true},
					-- pac3 proxies that set where in the sequence the wearer is (pac_proxy.lua)
					{key = "Proxies", type = "table", optional = true},
				},
			},
		},
	}
)
META:EndStorable()

function META:Initialize()
	self:AddGlobalEvent("Update")
end

local function find_pose(entity)
	local node = entity

	while node and node:IsValid() do
		if node.character_pose then return node.character_pose end

		node = node:GetParent()
	end
end

function META:Apply(sequence, stance)
	local pose = self.pose or find_pose(self.Owner)
	self.pose = pose

	if not pose or not pose:IsValid() then return end

	pose:SetState("sequence", sequence)
	pose:SetState("stance", stance)
end

function META:OnUpdate()
	local pose = self.pose or find_pose(self.Owner)
	self.pose = pose

	if not pose then return end

	local pac_event = import("lua/source_loader/pac_event.lua")
	local state = pac_event.GetState(pose.Owner)
	self.memories = self.memories or {}
	local sequence, stance, proxies

	for i, animation in ipairs(self.Animations or {}) do
		self.memories[i] = self.memories[i] or {}

		if not animation.Events or not pac_event.IsHidden(animation.Events, state, self.memories[i]) then
			if animation.Sequence then
				sequence = animation.Sequence
				proxies = animation.Proxies
			end

			stance = animation.Stance or stance
		end
	end

	-- a proxy on the animation's offset moves the wearer along its sequence
	local offset

	if proxies then
		self.proxy = self.proxy or import("lua/source_loader/pac_proxy.lua").New(pose.Owner, pose.Owner)
		self.compiled = self.compiled or {}
		self.compiled[proxies] = self.compiled[proxies] or self.proxy:Compile(proxies)
		self.proxy:Track(import("goluwa/system.lua").GetFrameTime())
		local value = self.proxy:Run(self.compiled[proxies]).anim_offset
		offset = value and value[1]
	end

	for _, inst in ipairs(pose.anims or {}) do
		if inst.def.Name == "sequence" then inst.live_offset = offset end
	end

	if sequence == self.applied_sequence and stance == self.applied_stance and self.applied then return end

	self.applied, self.applied_sequence, self.applied_stance = true, sequence, stance
	self:Apply(sequence, stance)
end

function META:OnRemove()
	self:Apply(nil, nil)
end

return META:Register()
]=]

-- registers the prefab name from a pac3 part tree (pac_outfit.Load). options are those of pac_outfit.ToRecords;
-- options.PlayerModel is the model the outfit is worn on when it names none itself. Returns the definition and what ToRecords says of it
function outfit_pac.Register(name, data, options)
	options = options or {}
	local definition = outfit_source.GetDefinition()
	local model = definition.entities[2]

	if options.PlayerModel then
		definition.inputs[1].Default = options.PlayerModel
		model.components.model.ModelPath = options.PlayerModel
	end

	local convert = {Parent = "root", Model = model.guid}

	for key, value in pairs(options) do
		convert[key] = value
	end

	local records, info = pac_outfit.ToRecords(data, convert)

	-- the outfit's entity part says which player model it is made for and how large the player is
	if info.OwnerModel then
		definition.inputs[1].Default = info.OwnerModel
		model.components.model.ModelPath = info.OwnerModel
	end

	if info.OwnerSize ~= 1 then
		model.components.transform.Scale = Vec3(info.OwnerSize, info.OwnerSize, info.OwnerSize)
	end

	-- an outfit that hides the player keeps the model for its bones and does not draw it
	if info.HideOwner then model.components.model.Visible = false end

	-- its bone parts that are not under a model size, move and turn the player's bones
	if next(info.OwnerBoneScales) or next(info.OwnerBoneTransforms) then
		model.components.bone_pose = {BoneScales = info.OwnerBoneScales, BoneTransforms = info.OwnerBoneTransforms}
	end

	-- and the ones under an event do while they are shown
	if info.OwnerBones then
		model.components.bone_pose = model.components.bone_pose or {}
		model.components.script = {Source = pac_outfit.PartScript, Values = {Bones = info.OwnerBones}}
	end

	-- an animation part that is not under a model holds the wearer in a sequence, or in the stance of a weapon
	if info.OwnerAnimations[1] then
		local animations = {}

		for i, animation in ipairs(info.OwnerAnimations) do
			if animation.Sequence then
				animations[i] = {
					Sequence = table.concat(
						{
							animation.Sequence,
							animation.Rate,
							animation.Offset,
							animation.Min,
							animation.Max,
							(
								animation.PingPong and
								"p" or
								""
							) .. (
								animation.Loop and
								"" or
								"o"
							) .. (
								animation.Invert and
								"i" or
								""
							),
						},
						"|"
					),
					Events = animation.Events,
					Proxies = animation.Proxies,
				}
			else
				animations[i] = {
					Stance = STANCES[animation.HoldType] or animation.HoldType,
					Events = animation.Events,
				}
			end
		end

		definition.entities[#definition.entities + 1] = {
			guid = "pac_wearer",
			parent = convert.Parent,
			properties = {},
			components = {script = {Source = WEARER_SCRIPT, Values = {Animations = animations}}},
		}
	end

	for _, record in ipairs(records) do
		definition.entities[#definition.entities + 1] = record
	end

	return prefab.Register(name, definition), info
end

-- where pac3 outfit files and the files they have as web addresses are looked for, in any mounted addon
outfit_pac.OutfitDirectory = "pac3/outfits/"
outfit_pac.AssetDirectory = "pac3/assets/"

-- lists every pac3 outfit file under OutfitDirectory as a prefab asset named "pac <folders> <file>", so it can be
-- placed and worn from the editor's asset browser. One is converted the first time it is asked for. Returns the
-- names
function outfit_pac.Mount()
	local prefab = import("goluwa/entities/prefab.lua")
	local assets = import("goluwa/assets.lua")
	local vfs = import("goluwa/vfs.lua")
	local names = {}
	local resolve

	local function walk(dir)
		for _, file in ipairs(vfs.Find(outfit_pac.OutfitDirectory .. dir) or {}) do
			local path = dir .. file

			if vfs.IsDirectory(outfit_pac.OutfitDirectory .. path) then
				walk(path .. "/")
			elseif file:lower():ends_with(".txt") then
				local name = ("pac " .. path:sub(1, -5)):gsub("/", " "):gsub("[^%w_%-%. ]", "_")
				local asset_path = assets.categories.prefabs.get_path(name)

				if not prefab.definitions[name] and not assets.virtual_assets[asset_path] then
					assets.RegisterVirtualAsset(
						asset_path,
						{
							category = "prefabs",
							kind = "prefab",
							-- a picture would convert every outfit that is scrolled past
							preview = false,
							load = function()
								if prefab.definitions[name] then return prefab.definitions[name] end

								import("goluwa/steam/steam.lua").MountSourceGame("gmod")
								resolve = resolve or pac_outfit.CreateResolver(outfit_pac.AssetDirectory)
								local data = pac_outfit.Load(outfit_pac.OutfitDirectory .. path)
								return (outfit_pac.Register(name, data, {ResolveURL = resolve}))
							end,
						}
					)
				end

				names[#names + 1] = name
			end
		end
	end

	walk("")
	assets.InvalidateIndex("prefabs")
	return names
end

return outfit_pac
