local vfs = import("goluwa/vfs.lua")
local bodies = import("lua/body/bodies.lua")
local files = import("lua/body/garment_files.lua")
local garments = import("lua/body/garments.lua")
local fitting = import("lua/body/fitting.lua")
local levels = import("lua/body/levels.lua")
local makehuman = import("lua/body/makehuman.lua")
-- the body of makehuman with an outfit (lua/body/outfits). What takes long is only done once for an outfit, after that
-- any build of the body gets the same meshes with their vertices somewhere else
local dressing = {}
-- the build that the layouts are made with, about as big as the body that clothes are made for
local BASE = {muscle = 0.5, weight = 0.5}
-- how many outfits are remembered
local REMEMBERED = 4
-- how far the skin behind the edges of what is worn is pushed in, so that it does not come through when it bends
local SINK = 0.01
local ORDER = {"suit", "skin", "eyes"}
local MATERIALS = {suit = "suit", skin = "skin", eyes = "eye"}
local source, base, pressed
local outfits, order = {}, {}
local META = {}
META.__index = META

-- the garments of an outfit out of their files
function dressing.Resolve(data)
	local layers = {}

	for i, garment in ipairs(data.layers) do
		layers[i] = files.Garments:Read(garment)
	end

	return {
		body = files.Bodies:Read(data.body or files.DefaultBody),
		skin = data.skin,
		layers = layers,
	}
end

function dressing.IsAvailable()
	return source ~= nil or vfs.IsFile(makehuman.Path)
end

local function load()
	if source then return end

	source = makehuman.Read(assert(vfs.Read(makehuman.Path)))
	base = makehuman.GetShape(source, BASE)
end

-- a quick one is a bit off
local function press(body, is_quick)
	local shape_of = bodies.Compile(body)

	if not pressed or pressed.key ~= shape_of.Key or pressed.is_quick and not is_quick then
		is_quick = is_quick and pressed ~= nil
		pressed = fitting.Press(source, base, shape_of, is_quick and pressed or nil)
		pressed.key, pressed.is_quick = shape_of.Key, is_quick
	end

	return pressed
end

local function get_shape(build)
	local shape = makehuman.GetShape(source, build)
	-- they differ a little between builds, but clothes have to bend with the skin
	shape.skins = base.skins
	return shape
end

-- the skin under the layers of garments.Plan: its layout, and how far its vertices are pushed in. top is where it is cut
-- off for a head with a neck of its own
local function get_skin(places, layers, top)
	local is_visible, is_bare = garments.GetVisible(layers)
	local hidden, sunk, at = {}, {}, places.places

	for _, i in ipairs(places.list) do
		local x, y, z = at[i * 3], at[i * 3 + 1], at[i * 3 + 2]

		if not is_visible(x, y, z) then hidden[i] = true end

		if not is_bare(x, y, z) then sunk[i] = SINK end
	end

	return makehuman.GetLayout(
		source,
		base,
		{
			hidden = hidden,
			is_kept = top and
				function(x, y, z)
					return top - y - (x + 0.05) * 0.46
				end or
				nil,
		}
	),
	sunk
end

-- for the clothes editor: a build of makehuman that wears what was made for a body (the data of one).
-- is_quick is for while that is edited
function dressing.GetWearer(body, build, is_quick)
	load()
	return setmetatable({places = press(body, is_quick), shape = get_shape(build)}, META)
end

function META:Attach(mesh)
	return fitting.Attach(self.places, mesh)
end

function META:Move(attached)
	return fitting.Move(attached, self.shape)
end

-- skin is that of the outfit. Returns the meshes skin and eyes, either can be missing
function META:BuildSkin(layers, skin)
	local layout, sunk = get_skin(self.places, layers, skin.top or garments.SkinTop)
	return makehuman.Build(layout, self.shape, sunk)
end

-- how far a place on the body that the clothes were made for has moved
function META:GetShift(x, y, z)
	return fitting.GetShift(self.places, self.shape, x, y, z)
end

local function get_name(material)
	return material
end

local function make(outfit, options)
	local made = {clothes = {}, plans = {}, skin_material = MATERIALS.skin}

	if not outfit then
		made.layout = makehuman.GetLayout(source, base, {is_suit = options.is_suit})
		return made
	end

	local places = press(outfit.body)
	local worn = {body = outfit.body, layers = outfit.layers}
	local _, _, _, layers = garments.Plan(worn)
	made.skin_material = outfit.skin.material
	made.layout, made.sunk = get_skin(
		places,
		layers,
		not options.has_head and (outfit.skin.top or garments.SkinTop) or nil
	)

	if not outfit.layers[1] then return made end

	local parts, extra = garments.Build(worn, 1, get_name, "makehuman_clothes")
	made.extra = extra

	for i, part in ipairs(parts) do
		made.clothes[i] = {
			material = part.material,
			mesh = part.mesh,
			attached = not part.stiff and fitting.Attach(places, part.mesh) or nil,
		}
	end

	return made
end

-- build is the muscle, weight and so on, see makehuman.GetShape, outfit comes from Resolve, or is nil for a body in its
-- suit. options: is_suit(x, y, z) is above 0 where the suit is, has_head for one with a head whatever the outfit says,
-- finest leaves out the meshes for further away. Returns {mesh, material} for each, with the name of the material and an
-- id, and the bones it needs on top of those of the body
function dressing.Build(build, outfit, options)
	load()
	local key = outfit and
		table.serialize_sorted(outfit) .. (
			options.has_head and
			"\nhead" or
			""
		)
		or
		"suit"
	local made = outfits[key]

	if not made then
		made = make(outfit, options)
		outfits[key] = made
		order[#order + 1] = key

		if #order > REMEMBERED then outfits[table.remove(order, 1)] = nil end
	end

	local shape = get_shape(build)
	local meshes = makehuman.Build(made.layout, shape, made.sunk)
	local parts = {}

	for _, id in ipairs(ORDER) do
		local mesh = meshes[id]

		if mesh then
			local material = id == "skin" and made.skin_material or MATERIALS[id]

			if options.finest then
				parts[#parts + 1] = {id = id, mesh = mesh, material = material}
			else
				made.plans[id] = made.plans[id] or levels.Plan(mesh)

				for _, level in ipairs(levels.Build(mesh, made.plans[id])) do
					parts[#parts + 1] = {id = id, mesh = level, material = material}
				end
			end
		end
	end

	for i, piece in ipairs(made.clothes) do
		if not options.finest or piece.mesh:GetLODLevel() == 0 then
			parts[#parts + 1] = {
				id = "clothes/" .. i,
				mesh = piece.attached and fitting.Move(piece.attached, shape) or piece.mesh,
				material = piece.material,
			}
		end
	end

	return parts, made.extra
end

return dressing
