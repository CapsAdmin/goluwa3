local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local bodies = import("lua/body/bodies.lua")
local files = import("lua/body/garment_files.lua")
local garments = import("lua/body/garments.lua")
local fitting = import("lua/body/fitting.lua")
local shoes = import("lua/body/shoes.lua")
local heads = import("lua/body/heads.lua")
local body_shape = import("lua/body/shape.lua")
local wardrobe = import("lua/body/wardrobe.lua")
local garment_check = import("lua/body/garment_check.lua")
local levels = import("lua/body/levels.lua")
local colliders = import("lua/body/colliders.lua")
local part_cache = import("lua/body/part_cache.lua")
local figure = import("lua/gnm/figure.lua")
local person_mesh = import("lua/gnm/person_mesh.lua")
local face_flexes = import("lua/gnm/face_flexes.lua")
local looks = import("lua/gnm/looks.lua")
local skin = import("lua/gnm/skin.lua")
local eyes = import("lua/gnm/eyes.lua")
local mouth = import("lua/gnm/mouth.lua")
local hair_colors = import("lua/hair/colors.lua")
local hair_styles = import("lua/hair/styles.lua")
-- by its path as it stands, as that is how the cache of the models knows that it was changed (source_version.lua)
local beard = import("lua/hair/beard.lua")
local body_skeleton = import("lua/body/skeleton.lua")
-- a build of a body with an outfit (lua/body/outfits). What takes long is only done once for an outfit, after that any build
-- gets the same meshes with their vertices somewhere else
local dressing = {}
-- how many outfits are remembered
local REMEMBERED = 4
-- how far the skin behind the edges of what is worn is pushed in, so that it does not come through when it bends
local SINK = 0.01
dressing.Sink = SINK
-- how far above the edge that something is sewn to it lies on that again, in the size of the model
local SEWN_ROOM = 0.12
-- that of an outfit without the head of another model, which goes by the build
local OWN_SKIN = "skin"
-- a plain suit with a grid instead of the skin of a body that wears nothing, for now
local COVERED_SKIN = "body_suit"
-- what hangs from it, see mesh_cloth.DEFAULTS: heavier in the air than a flag, and softer
local CLOTH = {pressure = 2.2, damping = 3, bend = 1e-2, thickness = 0.006}
local outfits, order = {}, {}
local META = {}
META.__index = META

-- who wears what was made on a body: build is the setting of an outfit, which can name another body, or nil
function dressing.GetBuild(build, body)
	build = table.copy(build or {})
	build.muscle, build.weight = build.muscle or 0.5, build.weight or 0.5
	build.body = build.body or body
	return build
end

-- the smallest a number of a build can be, the largest is 1 but for looks.Seed
local LOWEST = {muscle = 0, weight = 0}

for _, info in ipairs(looks.Sliders) do
	LOWEST[info.key] = info.lowest
end

LOWEST[looks.Seed] = 0
dressing.LowestBuild = LOWEST
-- the settings of a build that are one of some names. The first of hair and beard is none, and without the setting
-- there is the hair of DEFAULT_HAIR
dressing.None = "none"
dressing.BuildChoices = {
	body = body_shape.Bodies,
	hair = {dressing.None},
	beard = {dressing.None, "moustache", "goatee", "short", "full"},
	-- which ones is up to the body
	eyebrows = {"natural", dressing.None},
	eyelashes = {"natural", dressing.None},
}
local DEFAULT_HAIR = {male = "short", female = "bun"}
-- by name
dressing.HairStyles = {}

for _, style in ipairs(hair_styles) do
	table.insert(dressing.BuildChoices.hair, style.name)
	dressing.HairStyles[style.name] = style
end

-- a build without its sliders and its shape: all with the same one have the same meshes, with their vertices somewhere else
function dressing.RemoveSliders(build)
	local out = {}

	for key, value in pairs(build) do
		if not LOWEST[key] and key ~= figure.Shape then out[key] = value end
	end

	return out
end

-- a build with only what there is, as it can come from another player
function dressing.CleanBuild(from)
	local build = {}

	for key, value in pairs(type(from) == "table" and from or {}) do
		if LOWEST[key] and type(value) == "number" and value == value then
			build[key] = math.max(math.min(value, key == looks.Seed and looks.MostSeed or 1), LOWEST[key])
		elseif
			key == figure.Shape and
			figure.IsShape(value) or
			dressing.BuildChoices[key] and
			table.has_value(dressing.BuildChoices[key], value)
		then
			build[key] = value
		end
	end

	return build
end

-- the same for the changes of Change
function dressing.Clean(data, changes)
	return {
		head = (heads.List[changes.head] or changes.head == heads.Own) and changes.head or nil,
		garments = wardrobe.Clean(data.layers, changes.garments),
		build = dressing.CleanBuild(changes.build),
	}
end

-- the data of an outfit with something else in it: head is a name of heads.List and brings its skin and
-- the build of the outfit it usually wears, or heads.Own for that of the body, garments are those that are worn instead (wardrobe.Change), build has what of the
-- build is different. Each can be left out
function dressing.Change(data, changes)
	changes = dressing.Clean(data, changes)
	data = table.copy(data)
	data.build = dressing.GetBuild(data.build, data.body or bodies.Default)
	local info = heads.List[changes.head]

	if changes.head == heads.Own then
		data.skin = {material = OWN_SKIN}
	elseif info then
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
	local body = data.body or bodies.Default
	local layers, has_own = {}, false

	for i, garment in ipairs(wardrobe.Sort(data.layers)) do
		if type(garment) == "table" then
			layers[i], has_own = garment_check.GetUsable(garment, body), true
		else
			layers[i] = files.Garments:Read(garment)
		end
	end

	return {
		body = body,
		build = dressing.GetBuild(data.build, body),
		skin = data.skin,
		layers = layers,
		-- one that somebody is still changing
		has_own = has_own,
	}
end

-- what there is of one of BuildChoices when a build does not say it
function dressing.GetDefault(build, key)
	if key == "eyebrows" or key == "eyelashes" then return "natural" end

	return key == "hair" and DEFAULT_HAIR[build.body] or dressing.None
end

-- the hair of a build with a head of its own (lua/hair/generators/fitted.lua), as the path of a model, its config and how it is turned on
-- heads.Bone. nil for none
function dressing.GetHair(build)
	local style = build.hair or dressing.GetDefault(build, "hair")

	if style == dressing.None then return end

	-- it lies on the shape, and does not mind the rest
	local head = {
		body = build.body,
		[looks.Seed] = build[looks.Seed],
		[figure.Shape] = build[figure.Shape],
	}

	for _, name in ipairs(figure.Settings) do
		head[name] = build[name]
	end

	local bones = body_skeleton.GetModelBones(build.body)
	return {
		model = "models/hair/generators/fitted.lua",
		config = {style = style, build = head},
		rotation = dressing.HairStyles[style].is_grown and
			heads.GetBone(bones).rotation:GetConjugated() or
			heads.GetUpright(bones),
	}
end

-- body is the one that clothes were made on
local function get_shape(build, body)
	local shape = figure.New(build)
	-- clothes have to bend with the skin
	shape.skins = body.Base.skins
	return shape
end

-- the skin under the layers of garments.Plan: its layout, how far its vertices are pushed in. head is another one
-- than its own (a name of heads.List). margin is how far under the edges of the clothes there still is some
local function get_skin(body, layers, head, margin)
	local is_visible, get_pressed = garments.GetVisible(layers, margin)
	local places = body.Places
	local hidden, sunk, at = {}, {}, places.places
	local has_shoes = false

	for _, layer in ipairs(layers) do
		has_shoes = has_shoes or layer.garment.stiff == true
	end

	for _, i in ipairs(places.list) do
		local x, y, z = at[i * 3], at[i * 3 + 1], at[i * 3 + 2]

		if not is_visible(x, y, z) or has_shoes and shoes.IsInside(body, x, y, z) then
			hidden[i] = true
		end

		local pressed = get_pressed(x, y, z)

		if pressed > 0 then sunk[i] = SINK * pressed end
	end

	return person_mesh.GetLayout(body.Figure, {hidden = hidden, head = heads.Get(head)}),
	sunk
end

-- for the construction of clothes in the character editor: a build (GetBuild), that wears what was made on a body. is_still is without the flexes of its face
function dressing.GetWearer(build, body)
	body = bodies.Get(body)
	return setmetatable(
		{body = body, wearer = bodies.Get(build.body), shape = get_shape(build, body)},
		META
	)
end

function META:Attach(mesh)
	return fitting.Attach(self.body.Places, mesh)
end

function META:Move(attached)
	return fitting.Move(attached, self.shape, self.body ~= self.wearer)
end

-- shoes
function META:MoveStiff(mesh)
	return shoes.Move(mesh, self.body, self.shape.positions, self.shape.person.model.skin_count)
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

-- extra, and the eyes and flexes of a face that is its own. origin is that of person_mesh.Build
local function add_face(extra, shape, origin)
	local out = {unpack(extra or {})}

	for _, info in ipairs(person_mesh.GetEyes(shape, origin)) do
		out[#out + 1] = info
	end

	out.flex = face_flexes.GetFlexOf(shape.person)
	return out
end

-- the clothes of an outfit are kept on disk, by what they are made of and the body they are made on. That is known by its vertices, so that
-- they are still there when only what makes the rest of a person was changed
local CLOTHES = {
	-- one is up to 70 mb
	keep = 5,
	sources = {
		"lua/body/garments.lua",
		"lua/body/fitting.lua",
		"lua/body/part_cache.lua",
		"goluwa/render3d/model/mesh_builder.lua",
		"goluwa/render3d/model/iso_surface.lua",
		"goluwa/render3d/model/polygon_3d.lua",
		"goluwa/render3d/gbuffer/vertex_layout.lua",
		"goluwa/render3d/gbuffer/vertex_math.lua",
		"goluwa/render3d/animation/weight_slopes.lua",
		"goluwa/render/lua_program.lua",
		"goluwa/render/lua_compute.lua",
	},
	ignored = {
		"lua/gnm/figure.lua",
		"lua/gnm/body_model.lua",
		"lua/gnm/shape_model.lua",
		"lua/gnm/face.lua",
		"lua/gnm/looks.lua",
		"lua/gnm/eyes.lua",
		"lua/gnm/build_ways.lua",
	},
}
-- which triangles the meshes for further away have, by the vertices of the mesh
local PLANS = {
	keep = 60,
	sources = {
		"lua/body/levels.lua",
		"lua/body/part_cache.lua",
		"goluwa/render3d/model/cluster_lod/build.lua",
		"goluwa/render3d/model/cluster_lod/hierarchy.lua",
		"goluwa/render3d/model/cluster_lod/format.lua",
	},
}
-- the hole of a neck or a sleeve is closed by a lid that is in the body. What is this far from the surface that a shell has without its holes is that
local LID = 0.004

-- otherwise the lid is pushed out of the skin with the rest of the cloth
local function free_lid(part, attached, layers)
	local at, vertices, scale = 1, part.mesh.packed.vertices, body_shape.Scale

	for i = 0, part.mesh.packed.vertex_count - 1 do
		while part.layers[at + 1] and part.layers[at + 1][1] <= i do
			at = at + 1
		end

		if attached.same[i] == i and attached.gaps[i] < 0 then
			local p, is_lid = vertices[i].position, true

			for _, shell in ipairs(layers[part.layers[at][2]].shells) do
				if math.abs(shell.Solid(p[0] / scale, p[1] / scale, p[2] / scale)) < LID then
					is_lid = false
				end
			end

			if is_lid then attached.wanted[i] = -math.huge end
		end
	end
end

local function make_clothes(body, worn, wait, options)
	local parts, extra = garments.Build(worn, "clothes", wait, options)
	local _, _, _, shells = garments.Plan(worn)
	local clothes = {}

	for i, part in ipairs(parts) do
		-- a part whose pieces are the same as the last time is the same one
		if not part.attached and not part.stiff and not part.cloth then
			part.attached = fitting.Attach(body.Places, part.mesh)
			free_lid(part, part.attached, shells)
		end

		clothes[i] = {
			material = part.material,
			mesh = part.mesh,
			cloth = part.cloth,
			on_top = part.on_top,
			layers = part.layers,
			attached = part.attached,
		}

		if wait then wait() end
	end

	-- what is sewn to a cloth of the same material
	for _, piece in ipairs(clothes) do
		if piece.cloth and piece.cloth[1].columns then
			for i, other in ipairs(clothes) do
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

	return {clothes = clothes, extra = extra}
end

local ROUGH_MARGIN = 0.25

-- a coat that is open in front and was made wider stands off there. What hangs under it would lie on that, as only the size of the trunk
-- with all that is worn on it is known to what is simulated
local function is_wide_open(piece, layers)
	if piece.cloth then return false end

	for _, layer in ipairs(piece.layers or {}) do
		local is_wide = false

		for _, shell in ipairs(layers[layer[2]].shells) do
			is_wide = is_wide or shell.Halves and shell.sewn and next(shell.sewn.wider) ~= nil
		end

		if not is_wide then return false end
	end

	return piece.layers ~= nil and piece.layers[1] ~= nil
end

local function make(name, outfit, options, wait)
	local body = bodies.Get(name)
	local made = {clothes = {}, plans = {}, skin_material = OWN_SKIN}

	if not outfit then
		made.layout = person_mesh.GetLayout(body.Figure, {is_head = options.is_head})
		return made
	end

	local worn = {body = name, layers = outfit.layers}
	made.skin_material = outfit.layers[1] and outfit.skin.material or COVERED_SKIN

	local function finish()
		local _, _, _, layers = garments.Plan(worn)
		made.layout, made.sunk = get_skin(
			body,
			layers,
			not options.has_head and outfit.skin.head or nil,
			-- a hem can be dragged up from where it is there, see clothes_warp.lua
			options.is_rough and ROUGH_MARGIN or nil
		)

		if options.is_rough then made.layout.head = nil end

		for _, piece in ipairs(made.clothes) do
			piece.on_top = piece.on_top or is_wide_open(piece, layers)
		end

		return made
	end

	if not outfit.layers[1] then return finish() end

	if outfit.has_own then
		local own = make_clothes(body, worn, wait, {IsDraft = true, IsRough = options.is_rough})
		made.clothes, made.extra = own.clothes, own.extra
		return finish()
	end

	local under = body.Places
	local kept = part_cache.Get(
		"clothes",
		name .. "\n" .. table.serialize_sorted(outfit.layers) .. "\n" .. part_cache.GetHash(under.places, under.normals, under.bones, under.bone_shares),
		{
			sources = CLOTHES.sources,
			ignored = CLOTHES.ignored,
			keep = CLOTHES.keep,
			outside = {under = under},
		},
		function()
			return make_clothes(body, worn, wait)
		end
	)
	made.clothes, made.extra = kept.clothes, kept.extra
	return finish()
end

-- what is made once for an outfit
local function get_made(body, outfit, options, wait)
	local key = body .. "\n" .. (
			outfit and
			table.serialize_sorted{outfit.skin, outfit.layers} .. (
				options.has_head and
				"\nhead" or
				""
			) .. (
				options.is_rough and
				"\nrough" or
				""
			)
			or
			options.is_head and
			"head" or
			"bare"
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

-- what a material of a model with a head of its own is on a build, by the recipe of the one it has ({kind, data}, see MakeMaterial
-- of render3d/procedural/library.lua), or nil if it is the same on all
function dressing.GetMaterial(recipe, build)
	if recipe.kind == skin.HeadKind or recipe.kind == skin.BodyKind then
		return {kind = recipe.kind, data = skin.GetData(build)}
	end

	if recipe.kind == mouth.Kind then
		return {kind = mouth.Kind, data = mouth.GetData(build)}
	end

	if recipe.kind == eyes.Kind then
		return {kind = eyes.Kind, data = eyes.GetData(build)}
	end

	if recipe.kind == "colored_hair" then
		return hair_colors.GetMaterial(recipe.data.base, build)
	end
end

local KINDS = {
	head = {kind = skin.HeadKind},
	skin = {kind = skin.BodyKind},
	eyes = {kind = eyes.Kind},
	mouth = {kind = mouth.Kind},
}

-- the head of a build as it is bound, in the size of the model: its mesh, the place between its eyes, and that of the bone it is on, and its
-- shape (figure.lua)
function dressing.GetHead(build)
	build = dressing.GetBuild(build)
	local shape = figure.New(build)
	local places = person_mesh.GetEyes(shape)
	local a, b = places[1].position, places[2].position
	local mesh

	for _, part in ipairs(
		person_mesh.Build(person_mesh.GetLayout(build.body, {is_head = true}), shape, {is_still = true, eye_bone = 1})
	) do
		if part.id == "head" then mesh = part.polygon end
	end

	return {
		mesh = mesh,
		shape = shape,
		eyes = {(a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2},
		origin = heads.GetBone(body_skeleton.GetModelBones(build.body)).position,
	}
end

-- faces are looked at the most
local EXACTNESS = {head = 2, mouth = 2}

-- the plan of levels.lua for a mesh. It is always that of the body as it is without a build, whoever is made first, which get_base(id) returns
local function get_plan(id, body, mesh, get_base)
	local packed = mesh.packed
	local uvs = ffi.new("float[?]", packed.vertex_count * 2)

	for i = 0, packed.vertex_count - 1 do
		local uv = packed.vertices[i].uv
		uvs[i * 2], uvs[i * 2 + 1] = uv[0], uv[1]
	end

	return part_cache.Get(
		"levels",
		id .. " " .. body .. " " .. packed.vertex_count .. " " .. part_cache.GetHash(uvs),
		PLANS,
		function()
			return levels.Plan(get_base(id), EXACTNESS[id])
		end
	)
end

-- where what the numbers of garments are measured from is on somebody who wears them, in the meters of shape.lua: both ends of the limbs,
-- how much higher each height is, in steps of dressing.HeightStep from the ground, and the middle of the neck. For clothes_warp.lua
local function get_figure(wearer)
	local body = wearer.body
	local out = {body = body.Name, limbs = {}, heights = {}}

	local function move(x, y, z)
		local dx, dy, dz = wearer:GetShift(x, y, z)
		return {x + dx, y + dy, z + dz}
	end

	for name, info in pairs(body.Limbs) do
		local from, to = info[2], info[3]
		out.limbs[name] = {
			from = move(from[1], from[2], from[3]),
			to = move(to[1], to[2], to[3]),
			length = math.sqrt((to[1] - from[1]) ^ 2 + (to[2] - from[2]) ^ 2 + (to[3] - from[3]) ^ 2),
		}
	end

	for i = 0, math.floor(1.7 / dressing.HeightStep) do
		local y = i * dressing.HeightStep
		local _, dy = wearer:GetShift(0, y, y < 0.85 and 0.1 or 0.05)
		out.heights[i + 1] = dy
	end

	out.neck = move(body.NeckMiddle[1], body.NeckMiddle[2], 0)
	return out
end

dressing.HeightStep = 0.1

-- where the bone of the head is in a body
function dressing.GetHeadOrigin(body)
	return Vec3(unpack(heads.GetBone(body_skeleton.GetModelBones(body)).position))
end

-- moves the coarser meshes of levels.lua along with the first
local function move_levels(meshes, orders)
	local from = meshes[1].packed.vertices

	for i, order in pairs(orders) do
		local to = meshes[i].packed.vertices

		for k, vertex in ipairs(order) do
			to[k - 1].position, to[k - 1].normal = from[vertex].position, from[vertex].normal
		end
	end
end

-- returns a function that moves what is held by places of a mesh along with that, held is {{vertex, share}, ...} for each vertex
local function get_follower(mesh, held, on)
	local vertices, from, count = mesh.packed.vertices, on.packed.vertices, #held
	local ids, shares = ffi.new("int32_t[?]", count * 3), ffi.new("float[?]", count * 3)
	local offsets = ffi.new("float[?]", count * 3)

	local function get_middle(i)
		local x, y, z = 0, 0, 0

		for k = i * 3, i * 3 + 2 do
			local p, share = from[ids[k]].position, shares[k]
			x, y, z = x + p[0] * share, y + p[1] * share, z + p[2] * share
		end

		return x, y, z
	end

	for i = 0, count - 1 do
		for k, by in ipairs(held[i + 1]) do
			ids[i * 3 + k - 1], shares[i * 3 + k - 1] = by[1], by[2]
		end

		local x, y, z = get_middle(i)
		local p = vertices[i].position
		offsets[i * 3], offsets[i * 3 + 1], offsets[i * 3 + 2] = p[0] - x, p[1] - y, p[2] - z
	end

	return function()
		for i = 0, count - 1 do
			local x, y, z = get_middle(i)
			local p = vertices[i].position
			p[0], p[1], p[2] = x + offsets[i * 3], y + offsets[i * 3 + 1], z + offsets[i * 3 + 2]
		end
	end
end

-- puts what is worn into parts, on_top has true for those that nothing lies on. Returns what of it is simulated, or nil
local function add_clothes(parts, on_top, made, wearer, finest, build, extra)
	local body = wearer.body.Name
	local sheets, pins, air = {}, {}, {}
	-- those of clothes as they are worn, and from what height on cloth lies on them: not on what it is the lower part of
	local moved, above = {}, {}
	local names = {}

	for i, bone in ipairs(body_skeleton.GetModelBones(body, extra)) do
		names[i] = bone[1]
	end

	for i, piece in ipairs(made.clothes) do
		if not piece.cloth and (not finest or piece.mesh:GetLODLevel() == 0) then
			moved[i] = piece.attached and
				wearer:Move(piece.attached) or
				wearer:MoveStiff(piece.mesh)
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

			parts[#parts + 1] = {
				id = "clothes/" .. i,
				mesh = mesh,
				material = piece.material,
				layers = piece.layers,
			}
			sheets[#sheets + 1] = #parts
			air[#parts] = piece.cloth[1].air
			table.add(pins, own)
		elseif moved[i] then
			parts[#parts + 1] = {
				id = "clothes/" .. i,
				mesh = moved[i],
				material = piece.material,
				layers = piece.layers,
				attached = piece.attached,
			}
			on_top[#parts] = piece.on_top
		end
	end

	if not sheets[1] then return end

	local solid = {}

	for i, part in ipairs(parts) do
		if part.mesh.Skin and part.mesh:GetLODLevel() == 0 and not on_top[i] then
			solid[#solid + 1] = {mesh = part.mesh, above = above[part.mesh] or -math.huge}
		end
	end

	return {
		sheets = sheets,
		pins = pins,
		air = air,
		capsules = colliders.Get(solid, build.body, extra),
		pressure = CLOTH.pressure,
		damping = CLOTH.damping,
		bend = CLOTH.bend,
		thickness = CLOTH.thickness,
	}
end

-- build is which body it is and its muscle, weight and so on, see figure.lua. outfit comes from Resolve, and may be
-- made on the other body, or is nil for a body that wears nothing. options: has_head for one with a head whatever the outfit says,
-- finest leaves out the meshes for further away, is_still also what the face can do, is_head is only the head, on the skeleton of body_skeleton.NewHead, is_rough
-- is only the clothes and the skin around them, for a look at them while they are changed (live_clothes.lua). With is_still they can be moved, see parts.Move below. Returns {mesh, material} for each, with the name of the
-- material and an id, the bones it needs on top of those of the body, and what of it is simulated (mesh_cloth.lua), if anything is
function dressing.Build(build, outfit, options)
	local body = outfit and outfit.body or build.body
	local made = get_made(body, outfit, options)
	local wearer = dressing.GetWearer(build, body)
	local extra, eye_bone = made.extra, nil
	local finest = options.finest or options.is_rough
	local has_face = made.layout.head ~= nil
	local origin = options.is_head and dressing.GetHeadOrigin(build.body) or nil

	if has_face then
		eye_bone = options.is_head and 1 or body_skeleton.Count + #(extra or {})
		extra = add_face(extra, wearer.shape, origin)
	end

	local found = person_mesh.Build(
		made.layout,
		wearer.shape,
		{
			sunk = made.sunk,
			eye_bone = eye_bone,
			build = build,
			is_still = options.is_still,
			origin = origin,
		}
	)
	local parts, on_top, base, head = {}, {}, nil, nil
	-- for is_still, what moves the meshes to another shape
	local movers = {}
	local scale = body_shape.Scale

	local function get_base(id)
		base = base or
			person_mesh.Build(
				made.layout,
				bodies.Get(body).Base,
				{sunk = made.sunk, eye_bone = eye_bone, is_still = true}
			)

		for _, part in ipairs(base) do
			if part.id == id then return part.polygon end
		end
	end

	for _, part in ipairs(found) do
		local id, mesh, material = part.id, part.polygon, part.material
		local meshes, orders = {mesh}, {}

		if id == "head" then head = mesh end

		if id == "skin" and made.skin_material ~= OWN_SKIN then
			material = made.skin_material

			-- most of the skin has no place on a texture. This way the lines are level and as far from each other everywhere
			if material == COVERED_SKIN then
				for i = 0, mesh.packed.vertex_count - 1 do
					local vertex = mesh.packed.vertices[i]
					vertex.uv[0], vertex.uv[1] = vertex.position[0] / scale, vertex.position[1] / scale
				end
			end
		elseif not material then
			material = dressing.GetMaterial(KINDS[id], build)
		end

		if finest or part.is_hair or id == "eyes" then
			-- hairs are too thin to be seen from further away, but not what is painted below them
			mesh:SetLODKeep(id == "eyes" or id == "eyebrow_paint")
			parts[#parts + 1] = {id = id, mesh = mesh, material = material}
			on_top[#parts] = part.is_hair
		else
			made.plans[id] = made.plans[id] or get_plan(id, body, mesh, get_base)
			meshes, orders = levels.Build(mesh, made.plans[id])

			for _, level in ipairs(meshes) do
				parts[#parts + 1] = {id = id, mesh = level, material = material}
			end
		end

		if options.is_still and (part.fill or part.move) then
			movers[#movers + 1] = function()
				person_mesh.Move(part, scale, origin)
				move_levels(meshes, orders)
			end
		end
	end

	if head and beard.Styles[build.beard] then
		local function get_found(mesh)
			return {skin = mesh.Skin, geometry = mesh.packed}
		end

		local mesh, held = beard.BuildOn(get_found(head), build.beard, get_found(get_base("head")))
		mesh:SetLODKeep(true)

		if options.is_still then
			movers[#movers + 1] = get_follower(mesh, held, head)
		end

		parts[#parts + 1] = {
			id = "beard",
			mesh = mesh,
			material = hair_colors.GetMaterial(beard.Styles[build.beard].material, build),
		}
		on_top[#parts] = true
	end

	local own_count, cloth = #parts, nil

	if not options.is_head then
		cloth = add_clothes(parts, on_top, made, wearer, finest, build, extra)
		parts.figure = get_figure(wearer)
	end

	if options.is_still then
		local under = wearer.body.Places
		-- where the skin was when the clothes were fitted to it, and what moves each of them from there
		local fitted, followers = fitting.GetPlaces(under, wearer.shape), {}

		-- the same for another build with the same hair, brows and lashes, without its clothes
		function parts.Move(build)
			figure.Update(wearer.shape, build)

			for _, mover in ipairs(movers) do
				mover()
			end
		end

		-- after that: the clothes about where they will be, by how the skin below them moved
		function parts.FollowClothes()
			local places = fitting.GetPlaces(under, wearer.shape)

			for i = own_count + 1, #parts do
				if parts[i].attached then
					followers[i] = followers[i] or fitting.Follow(parts[i].attached, parts[i].mesh, fitted)
					followers[i](places)
				end
			end
		end

		-- the same as they really are, which takes longer. Returns what of them is simulated
		function parts.MoveClothes(build)
			fitted, followers = fitting.GetPlaces(under, wearer.shape), {}

			for i = #parts, own_count + 1, -1 do
				parts[i], on_top[i] = nil, nil
			end

			return add_clothes(parts, on_top, made, wearer, finest, build, extra)
		end

		parts.own_count, parts.shape = own_count, wearer.shape
	end

	return parts, extra, cloth
end

return dressing
