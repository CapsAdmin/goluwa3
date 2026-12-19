-- every procedural natural material on a neutral shape, grouped by how it is made:
-- foliage texture kinds (bark on trunks, rock on boulders, cutouts on cards), props ground and wood,
-- the example shader materials and the terrain layer textures
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local assets = import("goluwa/assets.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local textures = import("goluwa/render3d/procedural/textures.lua")
local layer_textures = import("goluwa/terrain/layer_textures.lua")
local foliage = import("lua/foliage/foliage.lua")
local props = import("lua/props/props.lua")
import("lua/saved_views.lua").SetScene()
local COLUMNS = 6
local ROW_DEPTH = 9
local LABEL_DISTANCE = 14
local BARK_TILE = 0.8
local EXAMPLES = {
	"grass",
	"soil",
	"sand",
	"gravel",
	"snow",
	"rock",
	"mossy_rock",
	"wood_oak",
	"leather",
}
local PROPS_KINDS = {soil = "patch", thatch = "patch", wood = "plank"}
local ROUND = {bark = true, banana_sheath = true, root_fuzz = true, mushroom = true}

if _G.natural_materials then _G.natural_materials:Remove() end

local root = Entity.New{Name = "natural_materials", Parent = Entity.World}
root:AddComponent("transform")
root:AddComponent("visual")
_G.natural_materials = root
local grey = Material.FromConfig{
	ColorMultiplier = Color(0.18, 0.18, 0.18, 1),
	RoughnessMultiplier = 0.9,
	MetallicMultiplier = 0,
}
local backdrop = Material.FromConfig{
	ColorMultiplier = Color(0.1, 0.1, 0.1, 1),
	RoughnessMultiplier = 1,
	MetallicMultiplier = 0,
}
local labels = {}
local rows = {}
local count = 0

local function primitive(name, mesh, material, position)
	local ent = Entity.New{Name = "natural_materials_" .. name, Parent = root}
	ent:AddComponent("transform"):SetPosition(position)
	local visual = ent:AddComponent("visual_primitive")
	visual:SetPolygon3D(mesh:Build{name = "natural_materials_" .. name, static = true})
	visual:SetMaterial(material)
	return ent
end

local SHAPES = {
	-- a trunk 0.5 m across, mapped like trees map theirs
	trunk = {
		spacing = 1.3,
		build = function(name, material, position)
			local mesh = MeshBuilder.New()
			local points = {}

			for i = 0, 8 do
				points[#points + 1] = {0, i / 8 * 1.9, 0, 0.25}
			end

			mesh:Tube(points, {sides = 32, u_repeat = 2, v_length = BARK_TILE, cap = true})
			primitive(name, mesh, material, position)
		end,
	},
	-- one texture on an upright square card, so cutouts show their whole sheet
	card = {
		spacing = 1.3,
		build = function(name, material, position)
			local mesh = MeshBuilder.New()
			mesh:Card(0, 0.75, 0, 0.55, 0, 0, 0, 0.55, 0, 0, 0, 1, {0, 1, 1, 0})
			primitive(name, mesh, material, position)
		end,
	},
	-- a 2 m patch of ground, seen from above
	patch = {
		spacing = 2.3,
		flat = true,
		build = function(name, material, position, tile, clamped)
			local mesh = MeshBuilder.New()
			mesh:Box(0, 0.02, 0, 2, 0.04, 2, 0, tile or 1)

			-- box uvs are centred on the box; a texture that clamps at its edge needs 0 to 1
			if clamped then mesh:OffsetUV(0, 0.5, 0.5) end

			primitive(name, mesh, material, position)
		end,
	},
	-- planks, grain along their length
	plank = {
		spacing = 2.3,
		flat = true,
		build = function(name, material, position)
			local mesh = MeshBuilder.New()

			for i = -2, 2 do
				local first = mesh:GetVertexCount()
				mesh:Box(0, 0.03, i * 0.4, 2, 0.06, 0.36, 0.004, 1)
				-- each plank is its own piece of the texture
				mesh:OffsetUV(first, i * 0.37, i * 0.23)
			end

			primitive(name, mesh, material, position)
		end,
	},
	-- rocks use a cube face atlas, so they only fit the rock generator's meshes
	boulder = {
		spacing = 2,
		build = function(name, material, position)
			local ent = Entity.New{Name = "natural_materials_" .. name, Parent = root}
			ent:AddComponent("transform"):SetPosition(position)
			ent:AddComponent("visual"):SetModelPath(
				foliage.RegisterModel(
					("models/foliage/natural_materials/%s.lua"):format(name),
					"boulder",
					{material = name, seed = 3}
				)
			)
		end,
	},
}

local function section(title, shape_name, items)
	if #items == 0 then return end

	local shape = SHAPES[shape_name]

	for first = 1, #items, COLUMNS do
		local z = -#rows * ROW_DEPTH
		local last = math.min(first + COLUMNS - 1, #items)
		local shown = last - first + 1
		local width = COLUMNS * shape.spacing
		local span = math.max(shown, 1.6) * shape.spacing
		local names = {}

		for i = first, last do
			local item = items[i]
			local x = (i - first - (shown - 1) / 2) * shape.spacing
			count = count + 1
			shape.build(item.name, item.material, Vec3(x, 0, z), item.tile, item.clamped)
			names[#names + 1] = item.name
			labels[#labels + 1] = {title = item.name, position = Vec3(x, shape.flat and 0.3 or 2.1, z + 0.6)}
		end

		if not shape.flat then
			local mesh = MeshBuilder.New()
			mesh:Box(0, 1.3, 0, width + 6, 2.6, 0.1, 0, 1)
			primitive("wall_" .. #rows, mesh, backdrop, Vec3(0, 0, z - 1.2))
		end

		labels[#labels + 1] = {title = title, position = Vec3(-width / 2 - 0.8, 1.2, z)}
		rows[#rows + 1] = {
			title = title,
			names = names,
			view = shape.flat and
				{
					Position = Vec3(0, span * 0.62, z + span * 0.25),
					Rotation = QuatDeg3(-68, 0, 0),
					FOV = math.rad(50),
				} or
				{
					Position = Vec3(0, 1.05, z + math.max(span * 0.66, 2.4)),
					Rotation = QuatDeg3(-2, 0, 0),
					FOV = math.rad(50),
				},
		}
	end
end

do
	local by_kind = {}
	local kinds = {}

	for name, definition in pairs(foliage.materials) do
		local albedo = definition.textures.albedo
		local variant = name:find("_whitewash$") or name:find("_back$") or name:find("_age%d+$")

		if albedo and not variant then
			local kind = albedo[1]

			if not by_kind[kind] then
				by_kind[kind] = {}
				kinds[#kinds + 1] = kind
			end

			table.insert(by_kind[kind], {name = name, material = foliage.GetMaterial(name)})
		end
	end

	table.sort(kinds)

	local function take(kind)
		local items = by_kind[kind] or {}
		by_kind[kind] = nil

		table.sort(items, function(a, b)
			return a.name < b.name
		end)

		return items
	end

	section("foliage bark", "trunk", take("bark"))
	section("foliage rock", "boulder", take("rock"))

	for _, kind in ipairs(kinds) do
		if by_kind[kind] then
			local cutout = textures.kinds[kind].cutout
			section("foliage " .. kind, (cutout or not ROUND[kind]) and "card" or "trunk", take(kind))
		end
	end
end

do
	local by_kind = {}

	for name, definition in pairs(props.materials) do
		local albedo = definition.textures.albedo
		local kind = albedo and albedo[1]

		if PROPS_KINDS[kind] and not name:find("_age%d+$") and not name:find("_corrugated$") then
			by_kind[kind] = by_kind[kind] or {}
			table.insert(
				by_kind[kind],
				{name = name, material = props.GetMaterial(name), tile = props.paving[name]}
			)
		end
	end

	for _, kind in ipairs{"soil", "thatch", "wood"} do
		local items = by_kind[kind] or {}

		table.sort(items, function(a, b)
			return a.name < b.name
		end)

		section("props " .. kind, PROPS_KINDS[kind], items)
	end
end

do
	local items = {}

	for _, name in ipairs(EXAMPLES) do
		local material = assets.Load("materials/examples/" .. name .. ".lua")

		if material then
			items[#items + 1] = {name = "example_" .. name, material = material, tile = 2, clamped = true}
		end
	end

	section("example materials", "patch", items)
end

do
	local items = {}

	for _, name in ipairs(layer_textures.GetNames()) do
		local maps = layer_textures.Get(name)
		items[#items + 1] = {
			name = "terrain_" .. name,
			material = Material.FromConfig{
				AlbedoTexture = maps.albedo,
				NormalTexture = maps.normal,
				RoughnessMultiplier = 0.9,
				MetallicMultiplier = 0,
			},
			tile = 2,
		}
	end

	section("terrain layers", "patch", items)
end

root.visual:BuildAABB()
local depth = #rows * ROW_DEPTH
shapes.Box{
	Name = "natural_materials_ground",
	Parent = root,
	Position = Vec3(0, -0.5, -depth / 2 + ROW_DEPTH),
	Size = Vec3(40, 1, depth + ROW_DEPTH * 3),
	Material = grey,
	RigidBody = {MotionType = "static", Friction = 0.8, Restitution = 0},
}
-- still air, and the sun behind the viewer's shoulder so nothing in a row shades its neighbour
weather.SetWind(Vec3(0, 0, 0))
weather.SetSunDirection(Vec3(0.35, 0.75, 0.56):GetNormalized())
root.rows = rows

event.AddListener("Update", "natural_materials", function()
	if render2d.IsHudHidden() then return end

	local position = render3d.GetCamera():GetPosition()

	for _, label in ipairs(labels) do
		if (label.position - position):GetLength() < LABEL_DISTANCE then
			debug_draw.DrawText{
				id = "natural_materials_" .. label.title .. label.position.z,
				position = label.position,
				lines = {label.title},
				time = 0.2,
				padding = 6,
				background_alpha = 0.66,
				title_color = Color(0.8, 1, 0.7, 1),
			}
		end
	end
end)

root:CallOnRemove(function()
	event.RemoveListener("Update", "natural_materials")
end)

local cam = render3d.GetCamera()
cam:SetPosition(Vec3(0, 1.7, 6))
cam:SetAngles(Deg3(-5, 0, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())
	rig.player_input:SyncFromCamera(cam)
end

return root
