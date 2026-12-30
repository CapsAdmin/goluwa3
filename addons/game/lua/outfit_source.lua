local prefab = import("goluwa/entities/prefab.lua")
local steam = import("goluwa/steam/steam.lua")
local vfs = import("goluwa/vfs.lua")
local assets = import("goluwa/assets.lua")
local heads = import("lua/body/heads.lua")
local outfit_source = {}
outfit_source.Models = {
	"models/player/zombie_classic.mdl",
	"models/player/combine_soldier.mdl",
	"models/player/kleiner.mdl",
	"models/player/eli.mdl",
	"models/characters/eli/eli.vmdl_c",
	"models/characters/gman/gman.vmdl_c",
	"models/characters/alyx/alyx.vmdl_c",
}
outfit_source.Model = outfit_source.Models[3]
-- made of parts that can be changed, see the component dressed_body: the outfit and the head it is worn with, which can be that of
-- the body itself
outfit_source.Dressed = {
	{Name = "outfits/builtin/breen_dressed", Outfit = "tweed_suit", Head = "breen"},
	{
		Name = "outfits/builtin/kleiner_dressed",
		Outfit = "scientist",
		Head = "kleiner",
	},
	{
		Name = "outfits/builtin/mossman_dressed",
		Outfit = "sweater_jeans",
		Head = "mossman",
	},
	-- the body of makehuman with its own head
	{Name = "outfits/builtin/human", Outfit = "t_shirt", Head = heads.Own},
	{Name = "outfits/builtin/cloud", Outfit = "cloud", Head = heads.Own},
	{Name = "outfits/builtin/aerith", Outfit = "aerith", Head = heads.Own},
}

-- the name of the outfit of a model: outfits/builtin/kleiner, outfits/alyx/eli
function outfit_source.GetName(model)
	local name = model:match("([^/]+)%.[^.]+$"):gsub("[^%w_%-%. ]", "_")
	return (model:find("%.vmdl_c$") and "outfits/alyx/" or "outfits/builtin/") .. name
end

function outfit_source.IsAvailable()
	return steam.IsSourceGameMounted("gmod") == true
end

function outfit_source.IsModelAvailable(model)
	return not model:find("%.vmdl_c$") or vfs.IsFile(model)
end

function outfit_source.GetDefinition(model)
	model = model or outfit_source.Model
	return {
		inputs = {
			{
				Name = "Model",
				Type = "string",
				Default = model,
				Targets = {{Node = "model", Component = "model", Property = "ModelPath"}},
			},
		},
		entities = {
			{guid = "root", components = {}},
			{
				guid = "model",
				parent = "root",
				properties = {Name = "model"},
				components = {
					transform = {},
					model = {ModelPath = model},
					animator = {},
					eyes = {AutoBlink = true},
					face_skin = {},
					source_pose = {Profile = "gmod_player", Mirror = true},
				},
			},
		},
	}
end

-- the model input is left out, as the model comes with the head
local function get_dressed_definition(info)
	local head = heads.List[info.Head]
	-- without one the component makes the whole model
	local definition = outfit_source.GetDefinition(head and head.model or "")
	definition.inputs = {}
	definition.entities[2].components.dressed_body = {Outfit = info.Outfit}
	-- an expression can be made for it
	definition.entities[2].components.flex = {}
	-- its body has a chest where the eye point of the capsule is
	definition.entities[3] = {
		guid = "view",
		parent = "model",
		properties = {Name = "first person view"},
		components = {transform = {Attachment = "eyes"}, first_person_view = {}},
	}
	definition.entities[4] = heads.GetGlasses(info.Head, "model")
	return definition
end

local function register(name, model, definition)
	-- what is worn is a source player model: it is sized with the character and the view can follow its eyes
	definition.info = {Source = true}
	prefab.Register(name, definition).builtin = true
	local listed = assets.virtual_assets[assets.categories.prefabs.get_path(name)]

	-- a model of gmod is drawn once that is mounted: its outfit can be worn before, but is not offered
	if listed and not model:find("%.vmdl_c$") then
		listed.available = outfit_source.IsAvailable
		assets.InvalidateIndex("prefabs")
	end
end

-- one built in outfit for each of the models. Those of gmod are always there, as its files are only mounted later,
-- and the others once their file is, so this is asked again when outfits are listed
function outfit_source.Register()
	for _, model in ipairs(outfit_source.Models) do
		local name = outfit_source.GetName(model)

		if not prefab.definitions[name] and outfit_source.IsModelAvailable(model) then
			register(name, model, outfit_source.GetDefinition(model))
		end
	end

	for _, info in ipairs(outfit_source.Dressed) do
		if not prefab.definitions[info.Name] then
			register(info.Name, "", get_dressed_definition(info))
		end
	end
end

outfit_source.Register()

-- those of the player models and the dressed ones used to be in folders of their own
for _, model in ipairs(outfit_source.Models) do
	local name = outfit_source.GetName(model)

	if name:find("^outfits/builtin/") then
		prefab.Rename((name:gsub("^outfits/builtin/", "outfits/source/")), name)
	end
end

for _, name in ipairs({"breen", "kleiner", "mossman"}) do
	prefab.Rename("outfits/dressed/" .. name, "outfits/builtin/" .. name .. "_dressed")
end

return outfit_source
