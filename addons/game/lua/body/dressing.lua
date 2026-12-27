local bodies = import("lua/body/bodies.lua")
local files = import("lua/body/garment_files.lua")
local garments = import("lua/body/garments.lua")
local fitting = import("lua/body/fitting.lua")
local heads = import("lua/body/heads.lua")
local wardrobe = import("lua/body/wardrobe.lua")
local levels = import("lua/body/levels.lua")
local colliders = import("lua/body/colliders.lua")
local makehuman = import("lua/body/makehuman.lua")
local body_skeleton = import("lua/body/skeleton.lua")
-- a build of a body with an outfit (lua/body/outfits). What takes long is only done once for an outfit, after that any build
-- gets the same meshes with their vertices somewhere else
local dressing = {}
-- how many outfits are remembered
local REMEMBERED = 4
-- how far the skin behind the edges of what is worn is pushed in, so that it does not come through when it bends
local SINK = 0.01
-- how far above the edge that something is sewn to it lies on that again, in the size of the model
local SEWN_ROOM = 0.12
local ORDER = {"suit", "skin", "eyes"}
local MATERIALS = {suit = "suit", skin = "skin", eyes = "eye"}
-- what hangs from it, see mesh_cloth.DEFAULTS: heavier in the air than a flag, and softer
local CLOTH = {pressure = 2.2, damping = 3, bend = 1e-2, thickness = 0.006}
local outfits, order = {}, {}
local META = {}
META.__index = META

-- who wears what was made on a body: build is the setting of an outfit, which can name another body, or nil
function dressing.GetBuild(build, body)
	build = table.copy(build or {muscle = 0.5, weight = 0.5})
	build.body = build.body or body
	return build
end

-- the smallest a number of a build can be, the largest is 1
local LOWEST = {muscle = 0, weight = 0}

for _, region in ipairs(makehuman.Regions) do
	LOWEST[region .. "_muscle"], LOWEST[region .. "_weight"] = -1, -1
end

for _, key in ipairs(makehuman.Sliders) do
	LOWEST[key] = key == "torso_lift" and 0 or -1
end

dressing.LowestBuild = LOWEST

-- the changes of Change with only what there is, as they can come from another player
function dressing.Clean(data, changes)
	local build = {}

	for key, value in pairs(type(changes.build) == "table" and changes.build or {}) do
		if LOWEST[key] and type(value) == "number" and value == value then
			build[key] = math.max(math.min(value, 1), LOWEST[key])
		end
	end

	return {
		head = heads.List[changes.head] and changes.head or nil,
		garments = wardrobe.Clean(data.layers, changes.garments),
		build = build,
	}
end

-- the data of an outfit with something else in it: head is a name of heads.List and brings its skin and
-- the build of the outfit it usually wears, garments are those that are worn instead (wardrobe.Change), build has what of the
-- build is different. Each can be left out
function dressing.Change(data, changes)
	changes = dressing.Clean(data, changes)
	data = table.copy(data)
	data.build = dressing.GetBuild(data.build, data.body or bodies.Default)

	if changes.head then
		local info = heads.List[changes.head]
		data.skin = {material = info.skin_material, head = changes.head}
		data.build = dressing.GetBuild(files.Outfits:Read(info.outfit).build, info.body)
	end

	data.layers = wardrobe.Change(data.layers, changes.garments)

	for key, value in pairs(changes.build) do
		data.build[key] = value
	end

	return data
end

-- an outfit with its garments out of their files
function dressing.Resolve(data)
	local layers = {}

	for i, garment in ipairs(data.layers) do
		layers[i] = files.Garments:Read(garment)
	end

	local body = data.body or bodies.Default
	return {
		body = body,
		build = dressing.GetBuild(data.build, body),
		skin = data.skin,
		layers = layers,
	}
end

-- body is the name of the one that its clothes were made on
local function get_shape(build, body)
	local shape = makehuman.GetShape(bodies.GetSource(), build)
	-- they differ a little between builds, but clothes have to bend with the skin
	shape.skins = bodies.Get(body).Base.skins
	return shape
end

-- the skin under the layers of garments.Plan: its layout, how far its vertices are pushed in, and how it is joined to a head that is
-- not its own (a name of heads.List)
local function get_skin(body, layers, head)
	local is_visible, is_bare = garments.GetVisible(layers)
	local places = body.Places
	local hidden, sunk, at = {}, {}, places.places

	for _, i in ipairs(places.list) do
		local x, y, z = at[i * 3], at[i * 3 + 1], at[i * 3 + 2]

		if not is_visible(x, y, z) then hidden[i] = true end

		if not is_bare(x, y, z) then sunk[i] = SINK end
	end

	local layout, joint = makehuman.GetLayout(bodies.GetSource(), body.Base, {hidden = hidden, head = heads.Get(head)})
	return layout, sunk, joint
end

-- for the clothes editor: a build (GetBuild), that wears what was made on a body
function dressing.GetWearer(build, body)
	return setmetatable(
		{
			body = bodies.Get(body),
			wearer = bodies.Get(build.body),
			shape = get_shape(build, body),
		},
		META
	)
end

function META:Attach(mesh)
	return fitting.Attach(self.body.Places, mesh)
end

function META:Move(attached)
	return fitting.Move(attached, self.shape, self.body ~= self.wearer)
end

function META:MoveStiff(mesh)
	if self.body == self.wearer then return mesh end

	return fitting.MoveShoes(mesh, self.body, self.wearer)
end

-- skin is that of the outfit. Returns the meshes skin and eyes, either can be missing
function META:BuildSkin(layers, skin)
	local layout, sunk, joint = get_skin(self.body, layers, skin.head)
	return makehuman.Build(layout, self.shape, sunk, joint)
end

-- what hangs, for a look at it that is not simulated. Its lower end can be far from the body, so Attach is not for that
function META:MoveCloth(mesh, cloth)
	local moved = fitting.MoveCloth(self.body.Places, self.shape, mesh, cloth)
	moved.Skin = mesh.Skin
	return moved
end

-- how far a place on the body that the clothes were made for has moved
function META:GetShift(x, y, z)
	return fitting.GetShift(self.body.Places, self.shape, x, y, z)
end

local function make(name, outfit, options, wait)
	local body = bodies.Get(name)
	local made = {clothes = {}, plans = {}, skin_material = MATERIALS.skin}

	if not outfit then
		made.layout = makehuman.GetLayout(bodies.GetSource(), body.Base, {is_suit = options.is_suit})
		return made
	end

	local worn = {body = name, layers = outfit.layers}
	local _, _, _, layers = garments.Plan(worn)
	made.skin_material = outfit.skin.material
	made.layout, made.sunk, made.joint = get_skin(body, layers, not options.has_head and outfit.skin.head or nil)

	if not outfit.layers[1] then return made end

	local parts, extra = garments.Build(worn, "clothes", wait)
	made.extra = extra

	for i, part in ipairs(parts) do
		made.clothes[i] = {
			material = part.material,
			mesh = part.mesh,
			cloth = part.cloth,
			on_top = part.on_top,
			attached = not part.stiff and
				not part.cloth and
				fitting.Attach(body.Places, part.mesh) or
				nil,
		}

		if wait then wait() end
	end

	-- what is sewn to a cloth of the same material
	for _, piece in ipairs(made.clothes) do
		if piece.cloth and piece.cloth[1].columns then
			for i, other in ipairs(made.clothes) do
				if
					not other.cloth and
					other.material == piece.material and
					other.mesh:GetLODLevel() == 0
				then
					piece.on, piece.near = i, fitting.Sew(piece.mesh, piece.cloth, other.mesh)

					break
				end
			end
		end
	end

	return made
end

-- what is made once for an outfit
local function get_made(body, outfit, options, wait)
	local key = body .. "\n" .. (
			outfit and
			table.serialize_sorted{outfit.skin, outfit.layers} .. (
				options.has_head and
				"\nhead" or
				""
			)
			or
			"suit"
		)
	local made = outfits[key]

	if not made then
		made = make(body, outfit, options, wait)
		outfits[key] = made
		order[#order + 1] = key

		if #order > REMEMBERED then outfits[table.remove(order, 1)] = nil end
	end

	return made
end

-- does what takes long of building an outfit of Resolve, so that it is quick after that. wait is called again and again and can
-- let the game go on
function dressing.Prepare(outfit, wait)
	get_made(outfit.body, outfit, {}, wait)
end

-- build is which body it is and its muscle, weight and so on, see makehuman.GetShape. outfit comes from Resolve, and may be
-- made on the other body, or is nil for a body in its suit. options: is_suit(x, y, z) is above 0 where the suit is, has_head for one with a head whatever the outfit says,
-- finest leaves out the meshes for further away. Returns {mesh, material} for each, with the name of the material and an
-- id, the bones it needs on top of those of the body, and what of it is simulated (mesh_cloth.lua), if anything is
function dressing.Build(build, outfit, options)
	local body = outfit and outfit.body or build.body
	local made = get_made(body, outfit, options)
	local wearer = dressing.GetWearer(build, body)
	local meshes = makehuman.Build(made.layout, wearer.shape, made.sunk, made.joint)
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

	local sheets, pins, on_top, air = {}, {}, {}, {}
	-- those of clothes as they are worn, and from what height on cloth lies on them: not on what it is the lower part of
	local moved, above = {}, {}
	local names = {}

	for i, bone in ipairs(body_skeleton.GetModelBones(body, made.extra)) do
		names[i] = bone[1]
	end

	for i, piece in ipairs(made.clothes) do
		if not piece.cloth and (not options.finest or piece.mesh:GetLODLevel() == 0) then
			moved[i] = piece.attached and wearer:Move(piece.attached) or wearer:MoveStiff(piece.mesh)
		end
	end

	for i, piece in ipairs(made.clothes) do
		if piece.cloth then
			local on = piece.on and
				{
					near = piece.near,
					before = made.clothes[piece.on].mesh,
					after = moved[piece.on],
					names = names,
				}
			local mesh, own = fitting.MoveCloth(wearer.body.Places, wearer.shape, piece.mesh, piece.cloth, on)

			if on then above[on.after] = own[1][2] + SEWN_ROOM end

			parts[#parts + 1] = {id = "clothes/" .. i, mesh = mesh, material = piece.material}
			sheets[#sheets + 1] = #parts
			air[#parts] = piece.cloth[1].air
			table.add(pins, own)
		elseif moved[i] then
			parts[#parts + 1] = {
				id = "clothes/" .. i,
				mesh = moved[i],
				material = piece.material,
			}
			on_top[#parts] = piece.on_top
		end
	end

	if not sheets[1] then return parts, made.extra end

	local solid = {}

	for i, part in ipairs(parts) do
		if part.mesh.Skin and part.mesh:GetLODLevel() == 0 and not on_top[i] then
			solid[#solid + 1] = {mesh = part.mesh, above = above[part.mesh] or -math.huge}
		end
	end

	return parts,
	made.extra,
	{
		sheets = sheets,
		pins = pins,
		air = air,
		capsules = colliders.Get(solid, build.body, made.extra),
		pressure = CLOTH.pressure,
		damping = CLOTH.damping,
		bend = CLOTH.bend,
		thickness = CLOTH.thickness,
	}
end

return dressing
