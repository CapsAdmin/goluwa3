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
	local convert = {
		Parent = "root",
		Model = model.guid,
		PlayerModel = model.components.model.ModelPath,
	}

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
			components = {
				["script:pac_wearer"] = {Source = WEARER_SCRIPT, Values = {Animations = animations}},
			},
		}
	end

	for _, record in ipairs(records) do
		definition.entities[#definition.entities + 1] = record
	end

	return prefab.Register(name, definition), info
end

-- where pac3 outfit files are looked for: pac3 itself saves them in Garry's Mod's data folder, and a mounted addon
-- can have some in its pac3/outfits/
outfit_pac.OutfitDirectory = "pac3/outfits/"
outfit_pac.GmodOutfitDirectory = "garrysmod/data/pac3/"
-- folders of pac3's own that hold copies it made, not outfits
outfit_pac.SkippedFolders = {"^__backup"}

-- the folders outfit files are in, as vfs paths. Garry's Mod's is read from the disk, as the game is only mounted
-- when an outfit is first converted
function outfit_pac.GetOutfitDirectories()
	local directories = {outfit_pac.OutfitDirectory}
	local game = import("goluwa/steam/steam.lua").FindSourceGame("gmod")

	if game and game.game_dir then
		directories[#directories + 1] = "os:" .. game.game_dir .. outfit_pac.GmodOutfitDirectory
	end

	return directories
end

-- the file of an outfit given as its path under one of the outfit folders ("finished/robots/megawoman.txt")
function outfit_pac.FindOutfit(path)
	local vfs = import("goluwa/vfs.lua")

	for _, directory in ipairs(outfit_pac.GetOutfitDirectories()) do
		if vfs.IsFile(directory .. path) then return directory .. path end
	end

	return nil, "no pac3 outfit at " .. path
end

do
	local redirects = {}

	-- an outfit names models, pictures and sounds as web addresses, and those go away. redirect(url) returns the
	-- path of a file to use for an address, or nothing for one it does not know: pac_outfit.CreateResolver makes
	-- one from a folder of saved copies. An addon adds one for the addresses it has the files of
	function outfit_pac.AddRedirect(redirect)
		redirects[#redirects + 1] = redirect
	end

	-- the file to use for a web address, from the first redirect that knows it
	function outfit_pac.ResolveURL(url)
		for _, redirect in ipairs(redirects) do
			local path = redirect(url)

			if path then return path end
		end
	end
end

-- lists every pac3 outfit file under the outfit folders as a prefab asset named outfits/pac3/<folders>/<file>, so it
-- can be placed and worn from the editor's asset browser. One is converted the first time it is asked for. Returns
-- the names
function outfit_pac.Mount()
	local prefab = import("goluwa/entities/prefab.lua")
	local assets = import("goluwa/assets.lua")
	local vfs = import("goluwa/vfs.lua")
	local names = {}

	local function is_skipped(folder)
		for _, pattern in ipairs(outfit_pac.SkippedFolders) do
			if folder:find(pattern) then return true end
		end

		return false
	end

	local function walk(directory, dir)
		for _, file in ipairs(vfs.Find(directory .. dir) or {}) do
			local path = dir .. file

			if vfs.IsDirectory(directory .. path) then
				if not is_skipped(file) then walk(directory, path .. "/") end
			elseif file:lower():ends_with(".txt") then
				-- an outfit among the others, in the folders its file is in
				local name = ("outfits/pac3/" .. path:sub(1, -5)):gsub("[^%w_%-%. /]", "_"):gsub("/%.+", "/_")
				local asset_path = assets.categories.prefabs.get_path(name)

				local function convert()
					import("goluwa/steam/steam.lua").MountSourceGame("gmod")
					local data = pac_outfit.Load(directory .. path)
					return (outfit_pac.Register(name, data, {ResolveURL = outfit_pac.ResolveURL}))
				end

				if not prefab.definitions[name] and not assets.virtual_assets[asset_path] then
					assets.RegisterVirtualAsset(
						asset_path,
						{
							category = "prefabs",
							kind = "prefab",
							-- a picture would convert every outfit that is scrolled past
							preview = false,
							load = function()
								return prefab.definitions[name] or convert()
							end,
							-- the file may have changed since
							reload = convert,
						}
					)
				end

				names[#names + 1] = name
			end
		end
	end

	for _, directory in ipairs(outfit_pac.GetOutfitDirectories()) do
		walk(directory, "")
	end

	assets.InvalidateIndex("prefabs")
	return names
end

return outfit_pac
