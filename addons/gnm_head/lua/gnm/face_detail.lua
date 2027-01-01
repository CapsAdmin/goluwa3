local ffi = require("ffi")
local Color = import("goluwa/structs/color.lua")
local assets = import("goluwa/assets.lua")
local source_version = import("goluwa/source_version.lua")
local face_map = import("goluwa/render3d/animation/face_map.lua")
local skin_detail = import("goluwa/render3d/material/skin_detail.lua")
local surface_programs = import("goluwa/render3d/material/surface_programs.lua")
local face_flexes = import("lua/gnm/face_flexes.lua")
local body_model = import("lua/gnm/body_model.lua")
local part_cache = import("lua/body/part_cache.lua")
-- pores, fine lines, uneven shine and creases on the skin of a head (render3d/material/skin_detail.lua). For the characters of the game
-- components/face_skin.lua does this, which knows a face by its flexes. Here it is known by its points, which are at the same places for everybody,
-- and face_skin only says what the expression is
local face_detail = {}
-- the shader has millimeters of heads that are as large as those of the game
local GAME_SCALE = 0.75
-- how high the brows are, in distances between the eyes. The hair is at 0.2, and the muscles that move them pull at 0.35
local BROW = 0.27
-- where skin_lips.dds is on the texture of the head, printed by models/gnm/source/gnm_fine.py of goluwa-assets
local LIPS_PLACE = Color(0.35777, 0.45428, 0.0827, 0.09249)
local NOT_FILTERED = {
	min_filter = "nearest",
	mag_filter = "nearest",
	mipmap_mode = "nearest",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
}
local META = {}
META.__index = META
local maps = {}
-- the map of a body is kept on disk, so that somebody whose meshes are there as well needs nothing of body_model.lua, which takes long to load
local SOURCES = {
	keep = 4,
	sources = {
		"lua/gnm/face_detail.lua",
		"lua/gnm/body_model.lua",
		"goluwa/render3d/animation/face_map.lua",
	},
}

local function get_texture(name, sampler)
	return assets.GetTexture("textures/gnm/" .. name, {config = {srgb = false, sampler = sampler}})
end

local function build(model, lips)
	local mean, corners, uvs = model.mean, model.corners, model.skin_uvs

	-- x forward, y up and z to their right
	local function get_place(point)
		return {mean[point * 3 + 2], mean[point * 3 + 1], -mean[point * 3]}
	end

	local a, b = get_place(model.left_eye), get_place(model.right_eye)
	local size = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
	local middle = {(a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2}
	local normals = ffi.new("float[?]", model.point_count * 3)
	model:GetNormals(mean, normals)
	local vertices, index_count = {}, model.head_index_count or model.index_count

	for i = 0, index_count - 1 do
		local vertex = model.indices[i]

		if not vertices[vertex] then
			local n, place = corners[vertex] * 3, get_place(corners[vertex])
			vertices[vertex] = {
				position = {[0] = place[1], place[2], place[3]},
				normal = {[0] = normals[n + 2], normals[n + 1], -normals[n]},
				uv = {[0] = uvs[vertex * 2], uvs[vertex * 2 + 1]},
			}
		end
	end

	local map = {
		size = size * GAME_SCALE,
		brow = BROW,
		pulls = face_map.GetPulls(face_flexes.GetFlex().DescNames),
	}
	map.pixels = face_map.GetPixels(
		{vertices = vertices, indices = model.indices, index_count = index_count},
		middle,
		size
	)
	local nearest, front = math.huge, -math.huge

	for _, vertex in pairs(vertices) do
		local distance = (vertex.uv[0] - lips[1]) ^ 2 + (vertex.uv[1] - lips[2]) ^ 2

		if distance < nearest then
			nearest, map.mouth = distance, (vertex.position[1] - middle[2]) / size
		end
	end

	for _, vertex in pairs(vertices) do
		local p = vertex.position
		local height = (p[1] - middle[2]) / size

		if
			height < 0 and
			height > map.mouth and
			math.abs(p[2] - middle[3]) < size * 0.12 and
			p[0] > front
		then
			map.nose, front = height, p[0]
		end
	end

	-- the upper lid: how far to the side its inner and outer corners are, how high those are and how high its middle is
	local inner, outer, inner_height, outer_height, top = math.huge, -math.huge, 0, 0, -math.huge

	for _, lids in ipairs(model.lids) do
		for _, point in ipairs(lids.edge) do
			local p = get_place(point)
			local side, height = math.abs(p[3] - middle[3]) / size, (p[2] - middle[2]) / size

			if side < inner then inner, inner_height = side, height end

			if side > outer then outer, outer_height = side, height end

			top = math.max(top, height)
		end
	end

	map.lid = {inner, outer, (inner_height + outer_height) / 2, top}
	return map
end

local function get_map(body, lips)
	local key = table.concat({body, lips[1], lips[2], source_version.GetOfAssets{body_model.Path}}, " ")
	local map = part_cache.Get(
		"face_maps",
		key,
		SOURCES,
		function()
			return build(body_model.Get(body), lips)
		end
	)
	map.texture, map.pixels = face_map.MakeTexture(map.pixels), nil
	return map
end

-- body is "male" or "female", material is from skin.lua, lips is where on the texture they meet
function face_detail.New(body, material, lips)
	maps[body] = maps[body] or get_map(body, lips)
	local self = setmetatable(
		{
			map = maps[body],
			wrinkles = 1,
			pores = 1,
			shine = 1,
			scratch = {},
			seed = math.random() * 10,
		},
		META
	)
	local empty = {}

	for i = 1, skin_detail.PARAM_COUNT do
		empty[i] = {}
	end

	local low, high
	self.buffer, low, high = surface_programs.CreateParams(empty)
	self.floats = ffi.cast("float *", self.buffer:Map())
	material:SetSkinFaceMap(self.map.texture)
	material:SetSkinPoresTexture(get_texture("skin_pored.dds"))
	material:SetSkinLinesTexture(get_texture("skin_net.dds"))
	material:SetSkinWaysTexture(get_texture("skin_ways.png", NOT_FILTERED))
	material:SetSkinLipsTexture(get_texture("skin_lips.dds"))
	material:SetSkinLipsPlace(LIPS_PLACE)
	material:SetSkinFaceParamsLow(low)
	material:SetSkinFaceParamsHigh(high)
	return self
end

function META:Write(material)
	face_map.WriteFace(self.floats, self.map, material, self.wrinkles, self.pores, self.shine, self.seed)
end

-- the creases where the expression of a rig folds the skin, and how wet the lids are and how red
function META:WriteExpression(rig, lids, red)
	face_map.WritePulls(self.map, rig, self.floats, self.scratch)
	self.floats[54], self.floats[55] = lids, red
end

return face_detail
