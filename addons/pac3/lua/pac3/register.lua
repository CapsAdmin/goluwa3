local prefab = import("goluwa/entities/prefab.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local outfit_source = import("lua/outfit_source.lua")
local pac_outfit = import("addons/pac3/lua/pac3/outfit.lua")
-- a pac3 outfit as an outfit prefab: the Source player model of outfit_source with the outfit's parts on its bones
local outfit_pac = {}
-- pac3's names for the ways a player holds a weapon that are not what the sequences are named after
local STANCES = {smg = "smg1", duel = "dual", meleeangry = "melee_angry", normal = "all"}
local WEARER_SCRIPT = import("lua/pac3/wearer_script.lua")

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

	-- the model the outfit is worn on says where its bones are, which a bone part that moves one needs
	local convert = {Parent = "root", Model = model.guid, PlayerModel = model.components.model.ModelPath}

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

	-- the entity part's material and colour are the player's
	for key, value in pairs(info.OwnerVisual or {}) do
		model.components.model[key] = value
	end

	if info.MuteFootsteps then model.components.footsteps = {Mute = true} end

	-- an outfit that hides the player keeps the model for its bones and does not draw it
	if info.HideOwner then model.components.model.Visible = false end

	-- its bone parts that are not under a model size, move and turn the player's bones
	if info.OwnerBones then
		model.components.bone_pose = {BoneScales = info.OwnerBoneScales, BoneTransforms = info.OwnerBoneTransforms}
	elseif next(info.OwnerBoneScales) or next(info.OwnerBoneTransforms) then
		local entries, others = import("lua/pac3/outfit.lua").ToBoneEntries(info.OwnerBoneScales, info.OwnerBoneTransforms, info.OwnerBoneNamed)

		if entries[1] or next(others) then
			model.components.bone_pose = {
				Bones = entries[1] and entries or nil,
				BoneScales = next(others) and others or nil,
			}
		end
	end

	-- and the ones under an event do while they are shown
	if info.OwnerBones then
		model.components.bone_pose = model.components.bone_pose or {}
		local pac_scripts = import("lua/pac3/scripts.lua")
		model.components.script = {Source = pac_scripts.Pending, Values = {Bones = info.OwnerBones}}
		pac_scripts.Assemble(model.components)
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
			elseif animation.Acts then
				animations[i] = {Acts = animation.Acts, Events = animation.Events}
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
			components = {["script:pac_wearer"] = {Source = WEARER_SCRIPT, Values = {Animations = animations}}},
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
				-- an outfit among the others, in the folders its file is in
				local name = ("outfits/pac3/" .. path:sub(1, -5)):gsub("[^%w_%-%. /]", "_"):gsub("/%.+", "/_")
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
