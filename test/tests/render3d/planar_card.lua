local T = import("test/environment.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Entity = import("goluwa/entities/entity.lua")
local planar_card = import("goluwa/render3d/vfx/planar_card.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local codec = import("goluwa/codec.lua")
local bc = import("goluwa/codecs/bc.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local STRIPS = 8
local STRIP_WIDTH = 0.04
local SPACING = 0.25
local HEIGHT = 2

local function create_strips()
	local poly = Polygon3D.New()
	local indices = {}

	for i = 0, STRIPS - 1 do
		local x = (i - (STRIPS - 1) / 2) * SPACING
		local first = #poly.Vertices

		for _, corner in ipairs{{-1, 0}, {1, 0}, {1, 1}, {-1, 1}} do
			poly:AddVertex{
				pos = Vec3(x + corner[1] * STRIP_WIDTH / 2, corner[2] * HEIGHT, 0),
				normal = Vec3(0, 0, -1),
				uv = Vec2(corner[1] * 0.5 + 0.5, corner[2]),
			}
		end

		for _, k in ipairs{1, 2, 3, 1, 3, 4} do
			indices[#indices + 1] = first + k
		end
	end

	poly:BuildBoundingBox()
	poly:Upload(indices)
	local entity = Entity.New{Name = "planar_card_test"}
	entity:AddComponent("transform")
	entity:AddComponent("visual")
	local primitive_entity = Entity.New{Name = "planar_card_test_primitive", Parent = entity}
	primitive_entity:AddComponent("transform")
	local primitive = primitive_entity:AddComponent("visual_primitive")
	primitive:SetPolygon3D(poly)
	primitive:SetMaterial(Material.New{ColorMultiplier = Color(1, 0, 0, 0.3), DoubleSided = true})
	entity.visual:BuildAABB()
	return entity
end

T.Test3D("Planar card bake draws a flat lattice into an alpha tested quad per face in its plane", function()
	local entity = create_strips()
	local polygon, material, files

	planar_card.Bake(entity.visual, function(baked_polygon, baked_material, baked_files)
		polygon, material, files = baked_polygon, baked_material, baked_files
	end)

	while not polygon do
		thread_pool.Update()
	end

	T(#polygon.Vertices)["=="](8)

	for _, vertex in ipairs(polygon.Vertices) do
		T(math.abs(vertex.normal.z))[">"](0.99)
		T(math.abs(vertex.pos.z))["<"](1e-6)
	end

	T(polygon.Vertices[1].normal.z * polygon.Vertices[5].normal.z)["<"](0)
	T(polygon.LODLevel)["=="](1)
	T(polygon.LODDistance)[">"](0)
	T(polygon.LODBillboard)["=="](false)
	T(material:GetAlphaTest())["=="](true)
	T(material:GetNormalTexture() ~= nil)["=="](true)
	local info = assert(codec.DecodeData("card.dds", files.albedo))
	local mip = info.mip_info[1]
	local pixels = bc.Decode("bc7", info.data + mip.offset, mip.width, mip.height)
	local width, height = mip.width / 2, mip.height
	T(assert(codec.DecodeData("card.dds", files.normal)).vulkan_format)["=="]("bc5_unorm_block")
	local extent = ((STRIPS - 1) * SPACING + STRIP_WIDTH) * planar_card.PADDING
	local strip_x = math.floor(width / 2 + (SPACING / 2) / extent * width)
	local gap_x = math.floor(width / 2 + SPACING / extent * width)

	for side = 0, 1 do
		local row = math.floor(height / 2) * mip.width
		local strip = (row + side * width + strip_x) * 4
		local gap = (row + side * width + gap_x) * 4
		T(pixels[strip + 3])[">="](250)
		T(pixels[strip])[">"](200)
		T(pixels[gap + 3])["<="](5)
	end

	entity:Remove()
end)
