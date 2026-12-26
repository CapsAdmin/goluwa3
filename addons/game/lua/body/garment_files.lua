local vfs = import("goluwa/vfs.lua")
local data_files = import("goluwa/data_files.lua")
-- the files of garments and of the outfits made of them. They are read again whenever they are asked for, as the editor
-- writes them. A comment in one is lost then, what is worth saying about a garment, a piece or a step goes in its note
local garment_files = {}
local ORDER = {
	"body",
	"build",
	"muscle",
	"weight",
	"joins",
	"kind",
	"name",
	"note",
	"off",
	"skin",
	"layers",
	"limb",
	"part",
	"material",
	"tile",
	"weave",
	"follow",
	"stiff",
	"cell",
	"smoothing",
	"hold",
	"grip",
	"armhole",
	"outline",
	"trunk",
	"neck",
	"arm",
	"hand",
	"leg",
	"foot",
	"head",
	"steps",
	"pieces",
	"at",
	"y",
	"z",
	"finger",
	"behind",
	"from",
	"to",
	"radius",
	"inner",
	"outer",
	"width",
	"depth",
	"size",
	"gap",
	"blend",
	"stations",
}
garment_files.Garments = data_files.New("lua/body/garments/", ORDER)
garment_files.Bodies = data_files.New("lua/body/bodies/", ORDER)
garment_files.Outfits = data_files.New("lua/body/outfits/", ORDER)
-- that of an outfit that names none
garment_files.DefaultBody = "male"

function garment_files.GetNames(files)
	local names = {}

	for i, file in ipairs(vfs.Find(files.Directory .. "%.lua$")) do
		names[i] = file:match("([^/]+)%.lua$")
	end

	return names
end

function garment_files.Write(files, name, data)
	files:Remember(name, data)
	return files:Save(name)
end

-- the outfits that have a body
function garment_files.GetUsers(body)
	local names = {}

	for _, name in ipairs(garment_files.GetNames(garment_files.Outfits)) do
		if (garment_files.Outfits:Read(name).body or garment_files.DefaultBody) == body then
			names[#names + 1] = name
		end
	end

	return names
end

-- the outfits that have a garment
function garment_files.GetWearers(garment)
	local names = {}

	for _, name in ipairs(garment_files.GetNames(garment_files.Outfits)) do
		for _, other in ipairs(garment_files.Outfits:Read(name).layers) do
			if other == garment then
				names[#names + 1] = name

				break
			end
		end
	end

	return names
end

-- what a name that someone typed becomes, nil if nothing is left of it
function garment_files.ToName(text)
	return text:lower():gsub("[^%w]+", "_"):match("^_*(%a.-)_*$")
end

return garment_files
