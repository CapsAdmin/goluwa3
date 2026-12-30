local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local bodies = import("lua/body/bodies.lua")
local files = import("lua/body/garment_files.lua")
local garments = import("lua/body/garments.lua")
local fitting = import("lua/body/fitting.lua")
local heads = import("lua/body/heads.lua")
local face = import("lua/body/face.lua")
local engine_face = import("goluwa/render3d/animation/face.lua")
local body_shape = import("lua/body/shape.lua")
local wardrobe = import("lua/body/wardrobe.lua")
local garment_check = import("lua/body/garment_check.lua")
local levels = import("lua/body/levels.lua")
local colliders = import("lua/body/colliders.lua")
local part_cache = import("lua/body/part_cache.lua")
local makehuman = import("lua/body/makehuman.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local head_forms = import("lua/body/head_forms.lua")
local head_skin = import("lua/body/head_skin.lua")
local teeth = import("lua/body/teeth.lua")
local eyes = import("lua/body/eyes.lua")
local eye_shader = import("goluwa/render3d/material/eye.lua")
local hair_colors = import("lua/hair/colors.lua")
local hair_styles = import("lua/hair/styles.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local eye_edge = import("lua/body/eye_edge.lua")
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
local ORDER = {"suit", "skin", "head", "eyes", "teeth", "tongue"}
local MATERIALS = {suit = "suit", skin = "skin", tongue = "tongue"}
-- what makes the hair on a face, each by its path as it stands, as that is how the cache of the models knows that they were changed (source_version.lua)
local FACE_HAIR_MAKERS = {
	eyelashes = import("lua/hair/eyelashes.lua"),
	eyebrows = import("lua/hair/eyebrows.lua"),
	beard = import("lua/hair/beard.lua"),
}
-- the hair on the face of a body with a head of its own. A beard is a setting of the build
local FACE_HAIR = {
	male = {eyelashes = "short", eyebrows = "man"},
	female = {eyelashes = "woman", eyebrows = "woman"},
}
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

-- the smallest a number of a build can be, the largest is 1 but for face_shapes.Seed
local LOWEST = {muscle = 0, weight = 0}

for _, region in ipairs(makehuman.Regions) do
	LOWEST[region .. "_muscle"], LOWEST[region .. "_weight"] = -1, -1
end

for _, key in ipairs(makehuman.Sliders) do
	LOWEST[key] = key == "torso_lift" and 0 or -1
end

for _, info in ipairs(face_shapes.Sliders) do
	LOWEST[info.key] = info.lowest
end

LOWEST[face_shapes.Seed] = 0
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

for _, style in ipairs(hair_styles) do
	table.insert(dressing.BuildChoices.hair, style.name)
end

-- a build without its sliders: all with the same one have the same meshes, with their vertices somewhere else
function dressing.RemoveSliders(build)
	local out = {}

	for key, value in pairs(face_shapes.Remove(build)) do
		if not LOWEST[key] then out[key] = value end
	end

	return out
end

-- a build with only what there is, as it can come from another player
function dressing.CleanBuild(from)
	local build = {}

	for key, value in pairs(type(from) == "table" and from or {}) do
		if LOWEST[key] and type(value) == "number" and value == value then
			build[key] = math.max(math.min(value, key == face_shapes.Seed and face_shapes.MostSeed or 1), LOWEST[key])
		elseif dressing.BuildChoices[key] and table.has_value(dressing.BuildChoices[key], value) then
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
		data.skin = {material = MATERIALS.skin}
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

	local head = {
		body = build.body,
		muscle = build.muscle,
		weight = build.weight,
		torso_neck = build.torso_neck,
		[face_shapes.Seed] = build[face_shapes.Seed],
	}

	for _, info in ipairs(face_shapes.Sliders) do
		-- the hair on the head does not mind the brows
		if not (info.is_skin or info.is_hair) then
			head[info.key] = build[info.key]
		end
	end

	return {
		model = "models/hair/generators/fitted.lua",
		config = {style = style, build = head},
		rotation = heads.GetUpright(body_skeleton.GetModelBones(build.body)),
	}
end

-- body is the name of the one that its clothes were made on
local function get_shape(build, body, is_still)
	local shape = makehuman.GetShape(bodies.GetSource(), build, is_still)
	-- they differ a little between builds, but clothes have to bend with the skin
	shape.skins = bodies.Get(body).Base.skins
	return shape
end

-- the skin under the layers of garments.Plan: its layout, how far its vertices are pushed in, and how it is joined to a head that is
-- not its own (a name of heads.List). margin is how far under the edges of the clothes there still is some
local function get_skin(body, layers, head, margin)
	local is_visible, is_bare = garments.GetVisible(layers, margin)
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

-- for the construction of clothes in the character editor: a build (GetBuild), that wears what was made on a body. is_still is without the flexes of its face
function dressing.GetWearer(build, body, is_still)
	return setmetatable(
		{
			body = bodies.Get(body),
			wearer = bodies.Get(build.body),
			shape = get_shape(build, body, is_still),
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

-- the last skin of BuildSkin, which is the same on everybody who wears it
local last_skin = {}

-- skin is that of the outfit, and key says what is worn over it. is_coarse is a head with fewer triangles. Returns the meshes skin,
-- head and eyes, each can be missing
function META:BuildSkin(layers, skin, key, is_coarse)
	if
		last_skin.key ~= key or
		last_skin.body ~= self.body or
		last_skin.head ~= skin.head
	then
		local layout, sunk, joint = get_skin(self.body, layers, skin.head)
		last_skin = {
			key = key,
			body = self.body,
			head = skin.head,
			layout = layout,
			sunk = sunk,
			joint = joint,
		}
	end

	if self.skin ~= last_skin or self.has_coarse_skin ~= is_coarse then
		self.skin, self.has_coarse_skin = last_skin, is_coarse
		self.skin_meshes = makehuman.Build(last_skin.layout, self.shape, last_skin.sunk, last_skin.joint, nil, is_coarse)
	end

	return self.skin_meshes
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

-- the radius of an eyeball as it is drawn
local function get_ball(info)
	return face.GetBall(info) * body_shape.Scale
end

-- extra, and the eyes and flexes of a face that is its own, if it has one
local function add_face(extra, shape)
	local out = {unpack(extra or {})}
	local scale, origin = body_shape.Scale, shape.origin or Vec3(0, 0, 0)

	for i, eye in ipairs(shape.eyes) do
		local p = eye.position * scale - origin
		local edges = {}

		for _, name in ipairs{"inner", "edge"} do
			edges[name] = {}

			for k, vertex in ipairs(eye.lids[name].points) do
				local at = shape.positions[vertex] * scale - origin
				edges[name][k] = {at.x, at.y, at.z}
			end
		end

		local lids = face.AddLids({}, i == 1 and "L" or "R")
		-- ours look straight ahead, so the lids go along from where those of makehuman look
		lids.lid_rest = -eye.looks_up
		local reach, height = eye_shader.GetCorneaSize(eye.iris)
		out[#out + 1] = {
			"eye_" .. i,
			heads.Bone,
			position = {p.x, p.y, p.z},
			radius = eye.radius * scale,
			ball = get_ball(eye),
			cornea = {reach = reach, height = height},
			rim = head_forms.Rim * scale,
			-- the left one is the first
			lids = lids,
			edges = edges,
		}
	end

	out.flex = face.GetFlex()
	return out
end

-- the clothes of an outfit are kept on disk, by what they are made of and the body they are made on. That is known by its vertices, so that
-- they are still there when only the makehuman files that do something else were changed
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
		"lua/body/makehuman.lua",
		"lua/body/face.lua",
		"lua/body/face_shapes.lua",
		"lua/body/head_forms.lua",
		"lua/body/head_reshape.lua",
		"lua/body/teeth.lua",
		"lua/body/eyes.lua",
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

local function make_clothes(body, worn, wait, options)
	local parts, extra = garments.Build(worn, "clothes", wait, options)
	local clothes = {}

	for i, part in ipairs(parts) do
		clothes[i] = {
			material = part.material,
			mesh = part.mesh,
			cloth = part.cloth,
			on_top = part.on_top,
			layers = part.layers,
			attached = not part.stiff and
				not part.cloth and
				fitting.Attach(body.Places, part.mesh) or
				nil,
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

local function make(name, outfit, options, wait)
	local body = bodies.Get(name)
	local made = {clothes = {}, plans = {}, skin_material = MATERIALS.skin}

	if options.is_head then
		made.layout = makehuman.GetLayout(bodies.GetSource(), body.Base, {})
		made.layout.skin = nil
		return made
	end

	if not outfit then
		made.layout = makehuman.GetLayout(bodies.GetSource(), body.Base, {is_suit = options.is_suit})
		return made
	end

	local worn = {body = name, layers = outfit.layers}
	local _, _, _, layers = garments.Plan(worn)
	made.skin_material = outfit.skin.material
	made.layout, made.sunk, made.joint = get_skin(
		body,
		layers,
		not options.has_head and outfit.skin.head or nil,
		-- a hem can be dragged up from where it is there, see clothes_warp.lua
		options.is_rough and ROUGH_MARGIN or nil
	)

	if not outfit.layers[1] then return made end

	if outfit.has_own then
		local own = make_clothes(body, worn, wait, {IsDraft = true, IsRough = options.is_rough})
		made.clothes, made.extra = own.clothes, own.extra
		return made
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
			) .. (
				options.is_rough and
				"\nrough" or
				""
			)
			or
			options.is_head and
			"head" or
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
-- finest leaves out the meshes for further away, is_head is only the head, on the skeleton of body_skeleton.NewHead, is_rough
-- is only the clothes and the skin around them, for a look at them while they are changed (live_clothes.lua). Returns {mesh, material} for each, with the name of the material and an
-- id, the bones it needs on top of those of the body, and what of it is simulated (mesh_cloth.lua), if anything is
-- that of a head for one of the skin of a body: the same without the texture, as the head has another
function dressing.GetHeadMaterial(skin_material, build)
	if skin_material == MATERIALS.skin then
		return head_skin.GetHeadMaterial(build)
	end

	return (skin_material:gsub("^skin", "face"))
end

-- the one of an outfit, or that of a build when it is not from the head of another model
function dressing.GetSkinMaterial(skin_material, build)
	return skin_material == MATERIALS.skin and
		head_skin.GetBodyMaterial(build) or
		skin_material
end

-- what a material of a model with a head of its own is on a build, by the recipe of the one it has ({kind, data}, see MakeMaterial
-- of render3d/procedural/library.lua), or nil if it is the same on all
function dressing.GetMaterial(recipe, build)
	if recipe.kind == "head_skin" then return head_skin.GetHeadMaterial(build) end

	if recipe.kind == "body_skin" then return head_skin.GetBodyMaterial(build) end

	if recipe.kind == teeth.Kind then return teeth.GetMaterial(build) end

	if recipe.kind == eyes.Kind then return eyes.GetMaterial(build) end

	if recipe.kind == "colored_hair" then
		return hair_colors.GetMaterial(recipe.data.base, build)
	end
end

-- the head as it is without a build, which the styles of the brows are made for, as face.Find returns it
local function get_reference(made, name, body)
	made.references = made.references or {}

	if not made.references[name] then
		local base = bodies.Get(name).Base
		local head = makehuman.Build({head = made.layout.head}, base).head
		made.references[name] = engine_face.FindIn({head}, body_skeleton.New(body, add_face(nil, base)), true)
	end

	return made.references[name]
end

local head_layouts = {}

local function get_head_layout(body)
	if not head_layouts[body] then
		head_layouts[body] = {
			head = makehuman.GetLayout(bodies.GetSource(), bodies.Get(body).Base, {}).head,
		}
	end

	return head_layouts[body]
end

local references = {}

-- what holds the vertices of the brows of a build, for eyebrows.Place: those of the hairs and of the sheet below them, by the names of
-- their meshes. nil if there are none
function dressing.GetBrowPlaces(build)
	local name = build.body
	references[name] = references[name] or {layout = get_head_layout(name)}
	local reference = get_reference(references[name], name, name)

	if not reference then return end

	local maker, style = FACE_HAIR_MAKERS.eyebrows, FACE_HAIR[name].eyebrows
	local form = maker.GetForm(build)
	return {
		eyebrows = maker.GetPlaces(reference, style, form),
		eyebrow_paint = maker.GetPlaces(reference, style, form, true),
	}
end

-- what the sliders do to each of the lashes of a build, see eyelashes.GetLashes
function dressing.GetLashes(build)
	local maker = FACE_HAIR_MAKERS.eyelashes
	return maker.GetLashes(FACE_HAIR[build.body].eyelashes, maker.GetForm(build))
end

-- the head of a build of makehuman as it is bound, in the size of the model: its mesh, the place between its eyes, and that of
-- the bone it is on
function dressing.GetHead(build)
	local body = build.body
	local shape = get_shape(dressing.GetBuild(build), body)
	local a, b, scale = shape.eyes[1].position, shape.eyes[2].position, body_shape.Scale / 2
	return {
		mesh = makehuman.Build(get_head_layout(body), shape).head,
		eyes = {(a.x + b.x) * scale, (a.y + b.y) * scale, (a.z + b.z) * scale},
		origin = heads.GetBone(body_skeleton.GetModelBones(body)).position,
	}
end

-- the lashes, the brows and the beard of a head
local function get_face_hair(head, shape, skeleton, reference, build)
	local found = engine_face.FindIn({head}, skeleton)
	local parts = {}

	if not found then return parts end

	for _, kind in ipairs{"eyelashes", "eyebrows", "beard"} do
		local style = build[kind] ~= dressing.None and FACE_HAIR[shape.body][kind] or build[kind]

		if style and style ~= dressing.None then
			local maker = FACE_HAIR_MAKERS[kind]
			local material = maker.Styles[style].material
			local form = maker.GetForm and maker.GetForm(build)

			if kind == "eyebrows" and maker.Styles[style].paint then
				parts[#parts + 1] = {
					id = "eyebrow_paint",
					mesh = maker.BuildPaintOn(found, style, reference, form),
					material = hair_colors.GetMaterial(maker.Styles[style].paint, build),
				}
			end

			parts[#parts + 1] = {
				id = kind,
				mesh = maker.BuildOn(found, style, reference, form),
				material = hair_colors.GetMaterial(material, build),
			}
		end
	end

	local balls = {}

	for i, info in ipairs(shape.eyes) do
		balls[i] = get_ball(info)
	end

	parts[#parts + 1] = {
		id = "eye_edge",
		mesh = eye_edge.BuildOn(found, balls),
		material = eye_edge.Material,
	}
	return parts
end

-- for a look at an outfit on other builds while the sliders are moved: how many parts of clothes it has, which are the last ones of Build, and
-- a function that returns the meshes of them for a build and its shape (makehuman.GetShape), by their number. What hangs is missing, the second
-- value is {pins, capsules} for it as Build has them, nil if there is nothing. skins are the finest meshes of the skin on that build
function dressing.GetClothesMover(outfit)
	local made = get_made(outfit.body, outfit, {})
	local clothes, names = made.clothes, {}

	for i, bone in ipairs(body_skeleton.GetModelBones(outfit.body, made.extra)) do
		names[i] = bone[1]
	end

	return #clothes,
	function(build, shape, skins)
		local wearer = setmetatable(
			{
				body = bodies.Get(outfit.body),
				wearer = bodies.Get(build.body),
				shape = shape,
			},
			META
		)
		local out = {}

		for i, piece in ipairs(clothes) do
			if not piece.cloth then
				out[i] = piece.attached and wearer:Move(piece.attached) or wearer:MoveStiff(piece.mesh)
			end
		end

		local pins, above = nil, {}

		for _, piece in ipairs(clothes) do
			if piece.cloth then
				pins = pins or {}
				local _, own = fitting.MoveCloth(
					wearer.body.Places,
					shape,
					piece.mesh,
					piece.cloth,
					piece.on and
						{
							near = piece.near,
							before = clothes[piece.on].mesh,
							after = out[piece.on],
							names = names,
						}
				)

				for _, pin in ipairs(own) do
					pins[#pins + 1] = {pin[1], pin[2], pin[3]}
				end

				if piece.on then above[piece.on] = own[1][2] + SEWN_ROOM end
			end
		end

		if not pins then return out end

		local solid = {}

		for _, mesh in ipairs(skins) do
			solid[#solid + 1] = {mesh = mesh, above = -math.huge}
		end

		for i, mesh in pairs(out) do
			if mesh.Skin and mesh:GetLODLevel() == 0 and not clothes[i].on_top then
				solid[#solid + 1] = {mesh = mesh, above = above[i] or -math.huge}
			end
		end

		return out,
		{pins = pins, capsules = colliders.Get(solid, build.body, made.extra)}
	end
end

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
			return levels.Plan(get_base(id))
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

-- where on a body the origin of its head without it is, which is the head bone
function dressing.GetHeadOrigin(body)
	return Vec3(unpack(heads.GetBone(body_skeleton.GetModelBones(body)).position))
end

-- the bones of every vertex of a head without a body (body_skeleton.NewHead)
local HEAD_BONE = {{0, 1}}
local ON_HEAD = setmetatable({}, {
	__index = function()
		return HEAD_BONE
	end,
})

function dressing.Build(build, outfit, options)
	local body = outfit and outfit.body or build.body
	local made = get_made(body, outfit, options)

	-- that of another model has a neck that goes with it
	if made.joint then build = face_shapes.Remove(build) end

	local wearer = dressing.GetWearer(build, body, options.is_rough)
	local extra, eye_bone = made.extra, nil
	local layout, finest = made.layout, options.finest or options.is_rough

	if options.is_head then
		wearer.shape.skins = ON_HEAD
		wearer.shape.origin = dressing.GetHeadOrigin(body)
		eye_bone = 1
		extra = add_face(nil, wearer.shape)
	elseif options.is_rough then
		layout = {skin = made.layout.skin}
	elseif wearer.shape.eyes and not made.joint then
		eye_bone = body_skeleton.Count + #(extra or {})
		extra = add_face(extra, wearer.shape)
	end

	local meshes = makehuman.Build(layout, wearer.shape, made.sunk, made.joint, eye_bone)
	local parts, base = {}, nil

	local function get_base(id)
		base = base or
			makehuman.Build(made.layout, bodies.Get(body).Base, made.sunk, made.joint, eye_bone)
		return base[id]
	end

	for _, id in ipairs(ORDER) do
		local mesh = meshes[id]

		if mesh then
			local material = MATERIALS[id]

			if id == "skin" then
				material = dressing.GetSkinMaterial(made.skin_material, build)
			elseif id == "head" then
				material = dressing.GetHeadMaterial(made.skin_material, build)
			elseif id == "teeth" then
				material = teeth.GetMaterial(build)
			elseif id == "eyes" then
				material = eyes.GetMaterial(build)
			end

			if finest then
				parts[#parts + 1] = {id = id, mesh = mesh, material = material}
			else
				made.plans[id] = made.plans[id] or get_plan(id, body, mesh, get_base)

				for _, level in ipairs(levels.Build(mesh, made.plans[id])) do
					parts[#parts + 1] = {id = id, mesh = level, material = material}
				end
			end
		end
	end

	local sheets, pins, on_top, air = {}, {}, {}, {}

	if eye_bone and meshes.head then
		for _, part in ipairs(
			get_face_hair(
				meshes.head,
				wearer.shape,
				options.is_head and
					body_skeleton.NewHead(body, extra) or
					body_skeleton.New(body, extra),
				get_reference(made, build.body, body),
				build
			)
		) do
			parts[#parts + 1] = part
			on_top[#parts] = true
		end
	end

	if options.is_head then return parts, extra end

	-- those of clothes as they are worn, and from what height on cloth lies on them: not on what it is the lower part of
	local moved, above = {}, {}
	local names = {}

	for i, bone in ipairs(body_skeleton.GetModelBones(body, extra)) do
		names[i] = bone[1]
	end

	for i, piece in ipairs(made.clothes) do
		if not piece.cloth and (not finest or piece.mesh:GetLODLevel() == 0) then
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
			}
			on_top[#parts] = piece.on_top
		end
	end

	parts.figure = get_figure(wearer)

	if not sheets[1] then return parts, extra end

	local solid = {}

	for i, part in ipairs(parts) do
		if part.mesh.Skin and part.mesh:GetLODLevel() == 0 and not on_top[i] then
			solid[#solid + 1] = {mesh = part.mesh, above = above[part.mesh] or -math.huge}
		end
	end

	return parts,
	extra,
	{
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

return dressing
