local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local assets = import("goluwa/assets.lua")
local Material = import("goluwa/render3d/material/material.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local MeshShape = import("goluwa/physics/shapes/mesh.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local foliage = import("lua/foliage/foliage.lua")
local anchors = import("lua/foliage/anchors.lua")
local scatter_sets = import("lua/foliage/scatter_sets.lua")
local props = import("lua/props/props.lua")
local street = import("lua/props/street.lua")
local house_dressing = import("lua/props/house_dressing.lua")
local shop_signs = import("lua/examples/render3d/street_scene/shop_signs.lua")
import("lua/saved_views.lua").SetScene()
local UP = Vec3(0, 1, 0)
local ROAD = 6
local SIDEWALK = 3
local CURB = 0.26 + 0.27
local WALK_Y = 0.145
local FRONT = ROAD / 2 + CURB + SIDEWALK
local TREE_D = ROAD / 2 + CURB + 0.75
local POLE_D = ROAD / 2 + CURB + 0.3
local BEND = 8
local END = 28
local LOT_DEPTH = (2 * BEND + END - 2 * FRONT) / 2
local LEG = 75
local BUILT_FROM = -45
local PATH = {
	start = {-LEG, -22},
	heading = 0,
	{length = LEG},
	{radius = BEND, angle = 90},
	{length = END},
	{radius = BEND, angle = 90},
	{length = LEG},
}
local path = street.Path(PATH)
local rng = props.Random.New(12)
local sin, cos, rad, max, min = math.sin, math.cos, math.rad, math.max, math.min

if _G.new_quarter then _G.new_quarter:Remove() end

local root = Entity.New{Name = "new_quarter", Parent = Entity.World}
root:AddComponent("transform")
_G.new_quarter = root

local function place(model, x, y, z, yaw, scale, config)
	local ent = Entity.New{Name = model, Parent = root}
	local transform = ent:AddComponent("transform")
	transform:SetPosition(Vec3(x, y, z))
	transform:SetRotation(QuatFromAxis(rad(yaw or 0), UP))

	if scale then transform:SetScale(Vec3(scale, scale, scale)) end

	local visual = ent:AddComponent("visual")
	visual:SetModelConfig(config)
	visual:SetModelPath(model)

	if model:starts_with("models/props/") then
		local body = ent:AddComponent("rigid_body")
		body:SetMotionType("static")
		body:SetShapeModelConfig(config)
		body:SetShapeModelPath(model)
	end

	return ent
end

local function to_world(frame, lx, lz)
	local a = rad(frame.yaw)
	return frame.x + lx * cos(a) + lz * sin(a), frame.z - lx * sin(a) + lz * cos(a)
end

local age_rng = props.Random.New(13)

local function prop(frame, category, preset, lx, lz, yaw, y, config)
	local x, z = to_world(frame, lx, lz)
	local ent = place(
		props.GetModelPath(category, preset),
		x,
		y or WALK_Y,
		z,
		frame.yaw + (yaw or 0),
		nil,
		config
	)
	ent.visual:SetWeathering(age_rng:Range(0.1, 0.7))
	return ent
end

local function plant(frame, category, preset, lx, lz, yaw, y, scale)
	local x, z = to_world(frame, lx, lz)
	return place(
		foliage.GetModelPath(category, preset),
		x,
		y or WALK_Y,
		z,
		frame.yaw + (yaw or 0),
		scale
	)
end

local function mesh_entity(name, mesh, material, collide)
	local ent = Entity.New{Name = name, Parent = root}
	ent:AddComponent("transform")
	ent:AddComponent("visual")
	local child = Entity.New{Name = name .. "_mesh", Parent = ent}
	child:AddComponent("transform")
	child:AddComponent("visual_primitive"):SetPolygon3D(mesh)
	child.visual_primitive:SetMaterial(material)

	if collide then
		child:AddComponent(
			"rigid_body",
			{
				Shape = MeshShape.New(mesh),
				MotionType = "static",
				WorldGeometry = true,
				Friction = 0.8,
			}
		)
	end

	ent.visual:BuildAABB()
	return ent
end

local STREET = {
	seed = 9,
	path = PATH,
	width = ROAD,
	sidewalk = SIDEWALK,
	sidewalk_material = "paving_hex_grey",
	road_material = "concrete_road_dusted",
	road_uv = "path",
	edge_dust = 1.2,
	dust_variation = 0.4,
	age = 0.5,
}
local street_model = props.RegisterModel("models/props/street/new_quarter.lua", "street_strip", STREET)
local road = Entity.New{
	Name = street_model,
	Parent = root,
	transform = {Position = Vec3(0, 0, 0)},
	rigid_body = {ShapeModelPath = street_model, MotionType = "static"},
}
road:AddComponent("visual"):SetModelPath(street_model)

local function soil_material(name, set, density)
	local textures = {}

	for channel, key in pairs{
		albedo = "AlbedoTexture",
		normal = "NormalTexture",
		roughness = "RoughnessTexture",
		albedo2 = "Albedo2Texture",
		normal2 = "Normal2Texture",
		blend = "BlendTexture",
	} do
		if props.materials[name].textures[channel] then
			textures[key] = assets.GetTexture(props.GetTexturePath(name, channel))
		end
	end

	return Material.New(
		table.merge(
			textures,
			{
				MetallicMultiplier = 0,
				SpecularMultiplier = 0.4,
				SurfaceType = "dirt",
				TextureCavity = 1,
				ScatterSet = set,
				ScatterDensity = density,
			}
		)
	)
end

local function dead_patches(mesh)
	for i = 0, mesh:GetVertexCount() - 1 do
		local x, _, z = mesh:GetPosition(i)
		local n = street.Noise(x / 4, z / 4, 31) * 0.7 + street.Noise(x / 1.3, z / 1.3, 37) * 0.3
		mesh:SetVertexTextureBlend(i, math.clamp((n + 0.05) * 2.5, 0, 1))
	end
end

local WEEDS = soil_material("thatch_under", scatter_sets.foliage_wasteland, 1)
local FIELD = soil_material("thatch_under", scatter_sets.foliage_wasteland, 0.6)
local TRIMMED = soil_material("soil_garden", scatter_sets.foliage_wasteland, 0.3)
local DEAD = soil_material("thatch_dead", scatter_sets.foliage_dead_grass, 1)
local BARE = Material.New{
	AlbedoTexture = assets.GetTexture(props.GetTexturePath("soil", "albedo")),
	NormalTexture = assets.GetTexture(props.GetTexturePath("soil", "normal")),
	RoughnessTexture = assets.GetTexture(props.GetTexturePath("soil", "roughness")),
	MetallicMultiplier = 0,
	SpecularMultiplier = 0.4,
	SurfaceType = "dirt",
}

do
	local mesh = MeshBuilder.New()
	local size, cell = 300, 1.5
	local inner, outer = FRONT + LOT_DEPTH + 1, FRONT + 15 - 0.8
	local uv = MeshBuilder.BoxUV(1 / props.paving.thatch_under, 0)

	for i = 0, size / cell - 1 do
		for j = 0, size / cell - 1 do
			local x0, z0 = -size / 2 + i * cell - 20, -size / 2 + j * cell
			local sp, d = path:Project(x0 + cell / 2, z0 + cell / 2)

			if sp < 0 or sp > path.length or (d > 0 and d > inner) or (d <= 0 and -d > outer) then
				mesh:Polygon(
					{
						{x0, -0.02, z0},
						{x0 + cell, -0.02, z0},
						{x0 + cell, -0.02, z0 + cell},
						{x0, -0.02, z0 + cell},
					},
					uv,
					{x0, -1, z0}
				)
			end
		end
	end

	dead_patches(mesh)
	mesh_entity(
		"new_quarter_fields",
		mesh:Build{name = "new_quarter_fields", static = true},
		FIELD,
		true
	)
end

local lots, rows = {}, {}

local function frontage(side, edge, depth)
	local property = path:Offset(side * FRONT)
	local p, q = property[edge], property[edge + 1]
	local dx, dz = q[1] - p[1], q[2] - p[2]
	local length = math.sqrt(dx * dx + dz * dz)
	dx, dz = dx / length, dz / length
	local yaw = -math.deg(math.atan2(dz, dx)) + (side < 0 and 180 or 0)
	local row = {side = side}
	local at = 0

	while length - at > 3 do
		local width = min(rng:Range(4, 5.4), length - at)

		if length - at - width < 3.5 then width = length - at end

		local center = at + width / 2
		local lot = {
			x = p[1] + dx * center,
			z = p[2] + dz * center,
			yaw = yaw,
			width = width,
			depth = depth,
			side = side,
			row = row,
			index = #row + 1,
			number = #lots + 1,
		}
		row[#row + 1] = lot
		lots[#lots + 1] = lot
		at = at + width
	end

	rows[#rows + 1] = row
	return row
end

local block_a = frontage(1, 1, LOT_DEPTH)
local block_b = frontage(1, 3, LOT_DEPTH)
frontage(-1, 1, 15)
local outer_end = frontage(-1, 2, 15)
local outer_b = frontage(-1, 3, 15)

do
	local corner = {}

	for _, z in ipairs{-1, 1} do
		local lot = {
			x = BEND + FRONT + 7.5,
			z = z * (END / 2 + BEND + FRONT),
			yaw = z < 0 and 180 or 0,
			width = 15,
			depth = 15,
			side = -1,
			row = corner,
			index = #corner + 1,
			number = #lots + 1,
		}
		corner[#corner + 1] = lot
		lots[#lots + 1] = lot
	end
end

for _, row in ipairs(rows) do
	local built = rng:Next() < 0.5

	for _, lot in ipairs(row) do
		if built then built = rng:Next() < 0.6 else built = rng:Next() < 0.35 end

		lot.built = built
	end
end

for _, lot in ipairs(lots) do
	if lot.x < BUILT_FROM then lot.built, lot.kit = false, "weeds" end
end

block_a[#block_a].built = true
block_b[1].built = false
block_b[1].kit = "garden"
block_b[2].built = false
block_b[2].kit = "dead"

for i = 4, 6 do
	outer_end[i].built = true
	outer_end[i].business = i - 3
end

outer_end[3].built = false
outer_end[7].built = false
outer_b[#outer_b - 2].built = true
outer_b[#outer_b - 2].overgrown = true

local function neighbours(lot)
	local prev, next_lot = lot.row[lot.index - 1], lot.row[lot.index + 1]

	if lot.side > 0 then return prev, next_lot end

	return next_lot, prev
end

local function lot_ground(name, lot, z0, z1, material, mound, tile)
	local mesh = MeshBuilder.New()
	local w = lot.width
	local seed = lot.number * 7

	mesh:Patch(math.max(2, math.floor((z1 - z0) / 0.4)), math.max(2, math.floor(w / 0.4)), function(s, t)
		local lx, lz = (t - 0.5) * w, z0 + s * (z1 - z0)
		local x, z = to_world(lot, lx, lz)
		local edge = min(1, (w / 2 - math.abs(lx)) / 0.8, (lz - z0) / 0.8, (z1 - lz) / 0.8)
		local y = WALK_Y - 0.03 + mound * edge * (street.Noise(x / 3, z / 3, seed) * 0.5 + 0.5)
		return x, y, z, x / tile, z / tile
	end)

	dead_patches(mesh)
	return mesh_entity(name, mesh:Build{name = name, static = true}, material, true)
end

local CROPS = {
	"crop_mustard",
	"crop_mustard",
	"crop_spinach",
	"crop_herbs",
	"crop_seedlings",
	false,
}
local SIGNS = {
	{
		name = "BÚN RIÊU HOÀNG QUÂN",
		tagline = "Bún riêu cua - Bún ốc - Bún chả",
		services = "Bán sáng 6h - 10h, chiều 16h - 20h",
		style = "flat",
		bg = {0.95, 0.75, 0.12},
		fg = {0.8, 0.08, 0.05},
		accent = {0.8, 0.08, 0.05},
		font = "heavy",
		kind = "food",
	},
	{
		name = "TẠO MẪU - IN MẪU",
		tagline = "In ấn - Quảng cáo - Biển bạt",
		services = "Thiết kế miễn phí - Lấy ngay",
		style = "flat",
		bg = {0.95, 0.94, 0.9},
		fg = {0.1, 0.2, 0.45},
		accent = {0.75, 0.1, 0.08},
		font = "condensed",
		kind = "shop",
	},
	{
		name = "TẠP HÓA MINH ANH",
		tagline = "Bánh kẹo - Nước giải khát - Gạo - Gas",
		services = "Giao hàng tận nhà",
		style = "flat",
		bg = {0.06, 0.32, 0.62},
		fg = {0.97, 0.97, 0.95},
		accent = {0.99, 0.82, 0.12},
		font = "heavy",
		kind = "grocery",
	},
	{
		name = "SỬA XE MÁY TUẤN",
		tagline = "Thay dầu - Vá săm - Rửa xe",
		services = "Nhận sửa xe đạp điện",
		style = "flat",
		bg = {0.75, 0.08, 0.06},
		fg = {0.97, 0.97, 0.95},
		accent = {0.99, 0.82, 0.12},
		font = "condensed",
		kind = "repair",
	},
}
local HOUSE_STYLES = {
	"plain",
	"plain",
	"box",
	"box",
	"glass",
	"tower",
	"neoclassic",
	"iron",
	"french",
}
local FORECOURTS = {
	"paving_fan_red",
	"paving_circle_grey",
	"paving_terracotta",
	"paving_fan_orange",
}
local houses = {}
local pending_signs = {}

local function sign(config, x, y, z, yaw)
	pending_signs[#pending_signs + 1] = {props.GetGeneratorPath("sign"), x, y, z, yaw, config}
end

-- each sign draws its textures with render2d, whose uniform rings only hold so many uploads per frame
event.AddListener("Update", "new_quarter_signs", function()
	if not root:IsValid() then return event.destroy_tag end

	for _ = 1, 4 do
		local entry = table.remove(pending_signs, 1)

		if not entry then return end

		place(entry[1], entry[2], entry[3], entry[4], entry[5], nil, entry[6])
	end
end)

local function forecourt(lot, material, depth)
	local mesh = MeshBuilder.New()
	local tile = props.paving[material] or 0.8
	local first = mesh:Box(0, 0.006, -depth / 2, lot.width - 0.02, 0.012, depth, 0.002, tile)
	local a = rad(lot.yaw)
	mesh:Transform(
		first,
		{cos(a), 0, -sin(a)},
		{0, 1, 0},
		{sin(a), 0, cos(a)},
		{lot.x, WALK_Y, lot.z}
	)
	mesh_entity(
		"new_quarter_forecourt_" .. lot.number,
		mesh:Build{name = "new_quarter_forecourt", static = true},
		assets.GetMaterial(props.GetMaterialPath(material)),
		false
	)
end

local POT_PLANTS = {
	pot_urn_blue = {{"trees", "cycad_b", 0.42}, {"plants", "fern_a", 0.4}},
	pot_urn_celadon = {{"plants", "dong_b", 0.4}, {"plants", "bush_b", 0.3}},
	pot_terracotta = {{"plants", "daisies_a", 1}, {"plants", "fern_a", 0.3}},
	pot_terracotta_large = {{"plants", "bush_a", 0.3}, {"trees", "banana_c", 0.22}},
	pot_plastic_black = {{"plants", "greens_a", 0.8}, {"plants", "daisies_a", 1}},
	planter_square_concrete = {{"plants", "fern_b", 0.45}, {"plants", "bush_b", 0.28}},
}
local POT_NAMES = {}

for name in pairs(POT_PLANTS) do
	POT_NAMES[#POT_NAMES + 1] = name
end

table.sort(POT_NAMES)

local function potted(frame, lx, lz, name, y)
	name = name or rng:Choose(POT_NAMES)
	prop(frame, "garden", name, lx, lz, rng:Range(0, 360), y)
	local entry = props.presets.garden[name]
	local config = props.Resolve(entry.generator, entry.config)
	local choice = rng:Choose(POT_PLANTS[name])
	plant(
		frame,
		choice[1],
		choice[2],
		lx,
		lz,
		rng:Range(0, 360),
		(y or WALK_Y) + config.height - config.soil + 0.005,
		choice[3] * rng:Range(0.85, 1.15)
	)
end

local function foam_planter(frame, lx, lz, y)
	prop(frame, "household", "foam_box_planter", lx, lz, rng:Range(-20, 20), y)
	local config = props.Resolve("foam_box", props.presets.household.foam_box_planter.config)
	plant(
		frame,
		"plants",
		rng:Choose{"greens_a", "greens_b", "fern_a"},
		lx,
		lz,
		rng:Range(0, 360),
		(y or WALK_Y) + config.size[2] - config.soil + 0.005,
		rng:Range(0.6, 0.85)
	)
end

local function creeper(frame, lx, lz, yaw, config)
	local x, z = to_world(frame, lx, lz)
	return place(foliage.GetGeneratorPath("creeper"), x, WALK_Y - 0.02, z, frame.yaw + yaw, nil, config)
end

local sign_rng = props.Random.New(23)
local shops = 0
SIGNS[5] = {
	name = "CẮT TÓC NAM NỮ",
	tagline = "Uốn - Nhuộm - Gội đầu dưỡng sinh",
	services = "Mở cửa 7h - 21h",
	style = "flat",
	bg = {0.1, 0.1, 0.12},
	fg = {0.99, 0.82, 0.12},
	accent = {0.97, 0.97, 0.95},
	font = "display",
	kind = "salon",
}

for _, lot in ipairs(lots) do
	if lot.built then
		local config = {
			seed = lot.number,
			width = lot.width - 0.02,
			depth = lot.depth - rng:Range(1.5, 4),
			style = rng:Choose(HOUSE_STYLES),
			louvers = rng:Range(0, 0.6),
			sign = false,
			frame_material = rng:Choose{"wood_varnished", "aluminium_white", "metal_painted_white"},
			rail_material = rng:Choose{"metal_polished", "metal_polished", "metal_painted_green"},
			floor_material = rng:Choose{"terrazzo_white", "terrazzo_red", "paving_terracotta"},
			age = rng:Choose{0, 0, 0.25, 0.25, 0.5},
		}
		lot.config = config
		place(props.GetGeneratorPath("tube_house"), lot.x, WALK_Y, lot.z, lot.yaw, nil, config)
		local attach = house_dressing.Dress(
			config,
			function(category, preset, lx, y, lz, yaw, prop_config)
				return prop(lot, category, preset, lx, lz, yaw, y and WALK_Y + y, prop_config)
			end,
			rng
		)
		lot.layout = attach.layout
		houses[#houses + 1] = lot

		if lot.business then
			lot.business = SIGNS[lot.business]
		elseif rng:Next() < 0.12 and shops < 2 then
			shops = shops + 1
			lot.business = SIGNS[3 + shops]
		end

		if lot.business then lot.phone = shop_signs.Phone(sign_rng) end

		if rng:Next() < 0.65 or lot.business then
			forecourt(lot, rng:Choose(FORECOURTS), rng:Range(1.6, SIDEWALK - 0.4))
		end

		local half = lot.layout.inner / 2
		local kit = rng:Next()

		if lot.business and lot.business.kind == "food" then
			prop(lot, "furniture", "table_plastic_blue", 0.6, -1.7, rng:Range(-8, 8))

			for k = 1, 4 do
				local angle = (k - 1) / 4 * math.pi * 2 + rng:Range(-0.3, 0.3)
				prop(
					lot,
					"furniture",
					"stool_red_low",
					0.6 + math.sin(angle) * 0.55,
					-1.7 + math.cos(angle) * 0.55,
					rng:Range(0, 360)
				)
			end

			prop(lot, "furniture", "umbrella_white", -1.2, -1.9, rng:Range(0, 360))
		elseif kit < 0.3 then
			prop(lot, "furniture", "stone_table_oval", 0.4, -1.5, 90 + rng:Range(-5, 5))
			prop(lot, "furniture", "stone_bench_square", -0.35, -1.5, 90)
			prop(lot, "furniture", "stone_bench_square", 1.15, -1.5, -90)
		elseif kit < 0.6 then
			for k = 1, rng:Int(2, 4) do
				potted(lot, -half + 0.3 + (k - 1) * 0.55, -0.45)
			end

			foam_planter(lot, half - 0.4, -0.5)
		elseif kit < 0.8 then
			prop(
				lot,
				"household",
				rng:Choose{"bin_wheelie_green", "bin_wheelie_open"},
				half - 0.4,
				-0.6,
				rng:Range(-15, 15) + 180
			)
			potted(lot, -half + 0.35, -0.45)
		end

		local left, right = neighbours(lot)

		for _, side in ipairs{-1, 1} do
			local neighbour = side < 0 and left or right

			if (not neighbour or not neighbour.built) and (lot.overgrown or rng:Next() < 0.25) then
				local top = lot.layout.top + 0.9
				creeper(
					lot,
					side * (lot.width / 2 + 0.005),
					config.depth * rng:Range(0.3, 0.7),
					side > 0 and -90 or 90,
					{
						seed = lot.number * 2 + (side > 0 and 1 or 0),
						width = lot.overgrown and config.depth - 1 or rng:Range(1.2, 3),
						height = lot.overgrown and top or rng:Range(top * 0.5, top),
						stems = lot.overgrown and 7 or rng:Int(2, 3),
						length = lot.overgrown and {12, 18} or {top * 0.9, top * 1.4},
						flowers = lot.overgrown and 0.05 or 0,
						hang = lot.overgrown and 0.4 or 0.2,
					}
				)
			end
		end

		if lot.overgrown then
			for _, x in ipairs{-lot.width / 2 + 0.15, lot.width / 2 - 0.15} do
				creeper(
					lot,
					x,
					-lot.layout.projection - 0.05,
					0,
					{
						seed = lot.number * 3 + (x > 0 and 1 or 0),
						width = 1.2,
						height = lot.layout.top + 0.5,
						stems = 3,
						length = {9, 14},
						climb = 0.6,
						flowers = 0.06,
					}
				)
			end
		end

		lot_ground(
			"new_quarter_under_" .. lot.number,
			lot,
			0,
			config.depth + 0.03,
			BARE,
			0,
			2
		)

		if config.depth < lot.depth - 0.5 then
			lot_ground(
				"new_quarter_yard_" .. lot.number,
				lot,
				config.depth + 0.03,
				lot.depth,
				WEEDS,
				0.12,
				props.paving.thatch_under
			)
		end
	else
		local kit = lot.kit or rng:Choose{"weeds", "weeds", "garden", "bricks", "dump", "dead"}
		lot.kit = kit

		if kit == "garden" then
			local front, back = 1.4, 2.4
			local config = {seed = lot.number, size = {lot.width - 0.1, lot.depth - front - back}}
			lot_ground("new_quarter_lot_" .. lot.number, lot, 0, front, TRIMMED, 0.04, 2)
			lot_ground(
				"new_quarter_lot_back_" .. lot.number,
				lot,
				lot.depth - back,
				lot.depth,
				WEEDS,
				0.12,
				props.paving.thatch_under
			)
			local x, z = to_world(lot, 0, front)
			place(props.GetGeneratorPath("garden_beds"), x, WALK_Y - 0.03, z, lot.yaw, nil, config)

			for _, bed in ipairs(props.Build("garden_beds", config).anchors.beds) do
				local crop = rng:Choose(CROPS)

				if crop then
					local crop_config = table.copy(foliage.presets.plants[crop].config)
					crop_config.seed = lot.number * 10 + bed.x * 7
					crop_config.length = bed.z1 - bed.z0 - 0.3
					crop_config.width = bed.width - 0.2
					local cx, cz = to_world(lot, bed.x, front + bed.z0 + 0.15)
					place(
						foliage.GetGeneratorPath("crop_bed"),
						cx,
						WALK_Y - 0.03 + bed.top,
						cz,
						lot.yaw,
						nil,
						crop_config
					)
				end
			end

			for k = 1, rng:Int(2, 4) do
				plant(
					lot,
					"trees",
					rng:Choose{"banana_a", "banana_b", "banana_c"},
					rng:Range(-lot.width / 2 + 0.8, lot.width / 2 - 0.8),
					lot.depth - rng:Range(0.8, 2.2),
					rng:Range(0, 360),
					WALK_Y - 0.03,
					rng:Range(0.8, 1.1)
				)
			end

			for k = 1, rng:Int(2, 5) do
				if rng:Next() < 0.5 then
					foam_planter(lot, -lot.width / 2 + 0.4 + (k - 1) * 0.65, 0.6, WALK_Y - 0.03)
				else
					potted(lot, -lot.width / 2 + 0.4 + (k - 1) * 0.65, 0.6, nil, WALK_Y - 0.03)
				end
			end
		else
			lot_ground(
				"new_quarter_lot_" .. lot.number,
				lot,
				0,
				lot.depth,
				kit == "dead" and DEAD or WEEDS,
				0.18,
				kit == "dead" and props.paving.thatch_dead or props.paving.thatch_under
			)

			for k = 1, rng:Int(0, 3) do
				plant(
					lot,
					"trees",
					rng:Choose{"banana_a", "banana_b", "banana_c"},
					rng:Range(-lot.width / 2 + 1, lot.width / 2 - 1),
					rng:Range(lot.depth * 0.4, lot.depth - 1),
					rng:Range(0, 360),
					WALK_Y - 0.03,
					rng:Range(0.8, 1.15)
				)
			end

			if kit == "bricks" then
				local stack = rng:Choose{"brick_stack", "brick_stack_long", "brick_stack_low"}
				prop(
					lot,
					"construction",
					stack,
					rng:Range(-0.6, 0.6),
					rng:Range(1.5, 3),
					rng:Range(-6, 6),
					WALK_Y - 0.03
				)

				if rng:Next() < 0.6 then
					prop(
						lot,
						"construction",
						"brick_stack_low",
						rng:Range(-1, 1),
						rng:Range(4, 6),
						rng:Range(-20, 20),
						WALK_Y - 0.03
					)
				end

				if rng:Next() < 0.6 then
					prop(
						lot,
						"construction",
						"tarp_draped",
						rng:Range(-0.5, 0.5),
						rng:Range(6.5, 9),
						rng:Range(-10, 10),
						WALK_Y - 0.03
					)
				end

				for _ = 1, rng:Int(2, 5) do
					prop(
						lot,
						"household",
						"brick",
						rng:Range(-1.5, 1.5),
						rng:Range(0.3, 1.3),
						rng:Range(0, 360),
						WALK_Y - 0.03
					)
				end

				lot.sand = true
			elseif kit == "dump" then
				prop(
					lot,
					"construction",
					"tarp_crumpled",
					rng:Range(-0.5, 0.5),
					rng:Range(2, 4),
					rng:Range(0, 360),
					WALK_Y - 0.03
				)
				prop(
					lot,
					"household",
					rng:Choose{"foam_box_open", "foam_box", "foam_box_taped"},
					rng:Range(-1.4, 1.4),
					rng:Range(0.5, 1.5),
					rng:Range(0, 360),
					WALK_Y - 0.03
				)
				prop(
					lot,
					"household",
					"crate_black",
					rng:Range(-1.4, 1.4),
					rng:Range(1, 2),
					rng:Range(0, 360),
					WALK_Y - 0.03
				)
			end

			if rng:Next() < 0.35 then lot.for_sale = true end
		end
	end
end

local STATIONS = {}
local clear = {}

for i = 4, 6 do
	clear[#clear + 1] = path:Project(outer_end[i].x, outer_end[i].z)
end

for s = 6, path.length - 4, 9.5 do
	for _, side in ipairs{-1, 1} do
		local at = s + (side > 0 and 2.5 or 0) + rng:Range(-0.8, 0.8)
		local blocked = false

		for _, c in ipairs(clear) do
			if side < 0 and math.abs(at - c) < 4 then blocked = true end
		end

		if not blocked then STATIONS[#STATIONS + 1] = {side, at} end
	end
end

local TREES = {
	{"dalbergia", "dalbergia_young", young = true},
	{"dalbergia", "dalbergia_young", young = true},
	{"dalbergia", "dalbergia_a"},
	{"dalbergia", "dalbergia_b"},
	{"barringtonia", "barringtonia_a"},
}

for index, station in ipairs(STATIONS) do
	local side, s = station[1], station[2]
	local x, z, heading = path:Point(s, side * TREE_D)
	local frame = {x = x, z = z, yaw = -math.deg(heading) + (side < 0 and 180 or 0)}
	local pick = TREES[(index * 7 + math.floor(s)) % #TREES + 1]

	if side > 0 and s > LEG - 35 and s < path.length - LEG + 35 then
		pick = TREES[1]
	end

	local entry = foliage.presets.trees[pick[2]]
	local config = table.copy(entry.config)
	config.seed = entry.config.seed * 100 + index
	local yaw = s * 37
	local model = foliage.GetGeneratorPath(entry.generator)

	if pick.young then
		prop(frame, "street", "tree_grate", 0, 0, 0)
		place(model, x, WALK_Y + 0.02, z, yaw, nil, config)
		local tree_anchors = foliage.Build(entry.generator, config).anchors
		local tie = 1.6
		local _, center, radius = anchors.TrunkPoint(tree_anchors.trunk, tie, 1, 0, 0)
		local a = rad(yaw)
		local cx, cz = x + center.x * cos(a) + center.z * sin(a),
		z - center.x * sin(a) + center.z * cos(a)
		place(
			props.GetGeneratorPath("tree_stakes"),
			cx,
			WALK_Y,
			cz,
			rng:Range(0, 360),
			nil,
			{seed = index, tie = tie, trunk = radius, count = rng:Choose{3, 4}, age = 0.5}
		)
	else
		prop(frame, "street", "tree_planter", 0, 0, 0)
		place(model, x, WALK_Y + 0.14, z, yaw, nil, config)

		if rng:Next() < 0.35 then
			prop(
				frame,
				"furniture",
				rng:Choose{"stone_bench_red", "stone_bench_green", "stone_bench_square"},
				1.4,
				0,
				180
			)
		end
	end
end

local function power_line(side, stations)
	local points = {}

	for _, s in ipairs(stations) do
		local x, z = path:Point(s, side * POLE_D)
		points[#points + 1] = {x, 0, z}
	end

	local drops = {}

	for _, house in ipairs(houses) do
		if house.side == side then
			local best, nearest = math.huge, 1

			for index, p in ipairs(points) do
				local d = (p[1] - house.x) ^ 2 + (p[3] - house.z) ^ 2

				if d < best then best, nearest = d, index end
			end

			if best < 18 ^ 2 then
				local x, z = to_world(house, rng:Range(-1, 1), 0)
				drops[#drops + 1] = {nearest, x, house.layout.ground + rng:Range(0.4, 1.4), z}
			end
		end
	end

	place(
		props.GetGeneratorPath("power_line"),
		0,
		WALK_Y,
		0,
		nil,
		nil,
		{
			seed = side > 0 and 5 or 6,
			points = points,
			drops = drops,
			face = side,
			cables = side > 0 and 12 or 24,
			meters = {1, 5},
			boxes = {0, 1},
			bundle = {10, 26},
			lamp = 0.5,
			flyers = {0, 3},
			coils = {1, 2},
			drop_cables = {2, 4},
			age = 0.4,
		}
	)
end

power_line(-1, {3, 24, 45, 66, 82, 101, 120, 137, 158, 179, 200})
power_line(1, {16, 37, 58, 145, 166, 187})

do
	local corner = block_b[1]
	local x, z = path:Point(path.length - LEG - 1.5, TREE_D + 0.4)
	local frame = {x = x, z = z, yaw = corner.yaw}
	prop(frame, "street", "utility_cabinet", 0, 0, 0)
	prop(frame, "household", "bin_wheelie_green", 1.2, 0.2, 170)
end

do
	local lot = outer_b[3]
	local x, z = path:Point(path.length - LEG + 22, -(ROAD / 2 + CURB + 0.6))
	local frame = {x = x, z = z, yaw = lot.yaw}

	for k = 0, 3 do
		prop(
			frame,
			"construction",
			"brick_stack_long",
			-4 + k * 2.5,
			0.4,
			rng:Range(-2, 2),
			WALK_Y,
			{seed = 40 + k, taken = rng:Range(0, 0.3)}
		)
	end

	prop(frame, "construction", "tarp_draped_orange", 7, 1.2, 5)
	prop(frame, "street", "stall_tra_chanh", -7.5, 0.6, 180 + rng:Range(-4, 4))
	prop(frame, "furniture", "umbrella_white", -6.4, 0.6, 30)
	prop(frame, "furniture", "stool_red_tall", -7, 1.3, 20)
	prop(frame, "furniture", "stone_table_round", -9.5, 1.4, 0)
	prop(frame, "furniture", "stone_bench_red", -9.5, 0.75, 0)
	prop(frame, "furniture", "stone_bench_red", -9.5, 2.05, 180)
end

do
	local x, z = path:Point(LEG - 25, -(ROAD / 2 + 0.25))
	prop({x = x, z = z, yaw = 0}, "construction", "tarp_crumpled", 0, 0, 15, 0.01)
end

local function ground_decal(name, x, z, sx, sz, yaw, decal)
	decal.Projection = "objects"
	Entity.New{
		Name = name,
		Parent = root,
		transform = {
			Position = Vec3(x, WALK_Y, z),
			Rotation = QuatFromAxis(rad(yaw), UP) * QuatFromAxis(rad(-90), Vec3(1, 0, 0)),
			Scale = Vec3(sx, sz, 0.3),
		},
		decal = decal,
	}
end

for _, lot in ipairs(lots) do
	if lot.sand then
		local x, z = to_world(lot, rng:Range(-1, 1), rng:Range(0.2, 0.8))
		ground_decal(
			"new_quarter_sand_" .. lot.number,
			x,
			z,
			rng:Range(0.6, 1),
			rng:Range(0.5, 0.8),
			rng:Range(0, 360),
			{
				Material = props.GetMaterialPath("sand_patch"),
				Settle = 0.02,
				PileHeight = 0.03,
				PileFalloff = 0.2,
			}
		)
	end
end

shop_signs.LoadFonts(function(F)
	if not root:IsValid() then return end

	local RED, BLUE, BLACK = {0.82, 0.07, 0.07}, {0.06, 0.25, 0.62}, {0.06, 0.06, 0.07}

	for _, lot in ipairs(houses) do
		local b = lot.business

		if b then
			local resolved = props.Resolve("tube_house", lot.config)
			local y0, y1 = resolved.opening + 0.06, resolved.ground - 0.1
			local x, z = to_world(lot, 0, -0.01)
			sign(
				shop_signs.Design(
					b,
					F,
					resolved.width - 0.12,
					y1 - y0 - 0.04,
					{
						age = lot.config.age,
						phone = lot.phone,
						address = ("Lô %d, KĐT Đông Ngàn"):format(lot.number),
					}
				),
				x,
				WALK_Y + (y0 + y1) / 2,
				z,
				lot.yaw + 180
			)
		end
	end

	for _, lot in ipairs(lots) do
		if lot.for_sale then
			local x, z = to_world(lot, rng:Range(-0.8, 0.8), 0.6)
			sign(
				{
					size = {0.9, 0.55},
					thickness = 0.004,
					color = {0.97, 0.97, 0.95},
					roughness = 0.6,
					age = 0.5,
					fade = 0.2,
					post = 1.3,
					post_radius = 0.025,
					post_material = "wood_weathered",
					layers = {
						{
							text = "BÁN ĐẤT",
							size = 0.13,
							x = 0,
							y = 0.11,
							color = RED,
							font = F.heavy,
							fit = 0.8,
							outline = {width = 0.005, color = RED},
						},
						{
							text = "Chính chủ - Sổ đỏ - " .. math.floor(lot.width * lot.depth) .. " m²",
							size = 0.04,
							x = 0,
							y = -0.04,
							color = BLUE,
							font = F.body,
							fit = 0.8,
						},
						{
							text = "LH: " .. shop_signs.Phone(sign_rng),
							size = 0.06,
							x = 0,
							y = -0.16,
							color = BLACK,
							font = F.heavy,
							fit = 0.8,
							outline = {width = 0.002, color = BLACK},
						},
					},
				},
				x,
				WALK_Y - 0.03,
				z,
				lot.yaw + 180 + rng:Range(-10, 10)
			)
		end
	end
end)

weather.SetSunDirection(Vec3(-0.5, 0.72, 0.45):GetNormalized())
weather.SetWind(Vec3(1.5, 0, 0.8))
weather.SetGroundDust(0.5)
local cam = render3d.GetCamera()
cam:SetPosition(Vec3(13, 1.6, -27))
cam:SetAngles(Deg3(6, 142, 0))
local rig = Entity.World:GetKeyed("player_camera_rig")

if rig and rig:IsValid() then
	rig.character_movement:SetEyePosition(cam:GetPosition())
	rig.player_input:SyncFromCamera(cam)
end

return root
