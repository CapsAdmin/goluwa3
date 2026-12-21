local prefab = import("goluwa/entities/prefab.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local outfit_source = import("lua/outfit_source.lua")
local pac_outfit = import("addons/source_loader/lua/source_loader/pac_outfit.lua")
-- a pac3 outfit as an outfit prefab: the Source player model of outfit_source with the outfit's parts on its bones
local outfit_pac = {}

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

	for _, record in ipairs(records) do
		definition.entities[#definition.entities + 1] = record
	end

	return prefab.Register(name, definition), info
end

return outfit_pac
