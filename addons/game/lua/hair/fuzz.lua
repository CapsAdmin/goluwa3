local strands = import("goluwa/render3d/strands/strands.lua")
local min, max, abs, sqrt, floor = math.min, math.max, math.abs, math.sqrt, math.floor
-- the fine pale hairs that cover the skin of a face. They grow out of the triangles of the head itself (strands.lua), so they have no mesh
-- and follow every expression. All heads of makehuman have the same triangles, so the hairs are made once and shared
local fuzz = {}
-- the texture of a head as in head_skin.lua, in pixels: its middle, how large it is and where the skin of the head ends on it
local SIZE, MIDDLE, END = 1372, 685.5, 724
-- models are this large in meters, those of people are scaled up by as much
local MODEL_SCALE = 0.75
-- in real millimeters, and hairs per square centimeter
local LENGTH = 1.5
local RADIUS = 0.007
local DENSITY = 150
-- where the hair of the head begins: {off the middle of the face, down it}
local HAIRLINE = {
	{0, 262},
	{60, 264},
	{100, 284},
	{140, 310},
	{180, 345},
	{205, 378},
	{216, 440},
	{236, 446},
	{246, 402},
	{258, 388},
	{290, 382},
	{330, 392},
	{345, 430},
	{355, 480},
	{700, 485},
}
-- around these there is less of it or none: {off the middle, down, how wide, how high, how long the hairs are there, how many}
local PLACES = {
	-- the eyes with their lids
	{69, 405, 33, 19, 0.3, 0},
	-- the brows
	{75, 372, 48, 12, 0.6, 0.1},
	-- the lips
	{0, 551, 46, 28, 0.6, 0},
	-- the nostrils
	{16.8, 487, 9, 7, 0.3, 0},
	-- the nose is oily and nearly bare
	{0, 465, 30, 45, 0.45, 0.45},
	-- the ears are finely covered
	{288, 425, 48, 48, 0.7, 0.8},
	-- the longest are on the cheeks in front of the ears, along the jaw and on the upper lip
	{170, 480, 75, 90, 1.4, 1.2},
	{100, 610, 70, 45, 1.2, 1.1},
	{0, 515, 40, 14, 0.9, 1.3},
}

local function smoothstep(from, to, x)
	local t = min(max((x - from) / (to - from), 0), 1)
	return t * t * (3 - 2 * t)
end

local function get_hairline(off)
	local k = 1

	while k < #HAIRLINE - 1 and HAIRLINE[k + 1][1] < off do
		k = k + 1
	end

	local a, b = HAIRLINE[k], HAIRLINE[k + 1]
	return a[2] + (b[2] - a[2]) * min(max((off - a[1]) / (b[1] - a[1]), 0), 1)
end

-- how many of the hairs there are at a place, and how long
local function get_growth(off, down)
	if down >= END - 2 then return 0, 0 end

	local many = smoothstep(-22, 6, down - get_hairline(off)) * (
			1 - smoothstep(END - 70, END - 8, down)
		)
	local long = 1

	for _, place in ipairs(PLACES) do
		local x, y = (off - place[1]) / place[3], (down - place[2]) / place[4]
		local share = 1 - smoothstep(0.85, 1.35, sqrt(x * x + y * y))
		many = many * (1 + (place[6] - 1) * share)
		long = long * (1 + (place[5] - 1) * share)
	end

	return many, long
end

-- to the sides on the forehead, down and to the ears below it
local function get_way(off, down)
	local t = smoothstep(350, 460, down)
	local out = 0.9 + (0.45 - 0.9) * t
	return out * min(off / 25, 1), -0.25 + 1.15 * t
end

local function build(polygon)
	local packed = polygon.packed
	local vertices, indices = packed.vertices, packed.indices
	local hairs = strands.New{
		OnSkin = true,
		Roughness = 0.45,
		Specular = 1,
		Strand = 1,
		Scatter = 1,
		Transmission = 0.6,
	}
	local seed = 11

	local function random()
		seed = seed * 16807 % 2147483647
		return seed / 2147483647
	end

	-- of the model, for a real millimeter
	local mm = MODEL_SCALE / 1000
	local per_area = DENSITY / (mm * mm * 100)
	local owed = 0

	for i = 0, packed.index_count - 3, 3 do
		local ia, ib, ic = indices[i], indices[i + 1], indices[i + 2]
		local a, b, c = vertices[ia], vertices[ib], vertices[ic]
		local ua, va, ub, vb, uc, vc = a.uv[0] * SIZE,
		a.uv[1] * SIZE,
		b.uv[0] * SIZE,
		b.uv[1] * SIZE,
		c.uv[0] * SIZE,
		c.uv[1] * SIZE
		local down, side = (ua + ub + uc) / 3, (va + vb + vc) / 3 - MIDDLE
		local many, long = get_growth(abs(side), down)

		if many > 0 then
			local e1x, e1y, e1z = b.position[0] - a.position[0], b.position[1] - a.position[1], b.position[2] - a.position[2]
			local e2x, e2y, e2z = c.position[0] - a.position[0], c.position[1] - a.position[1], c.position[2] - a.position[2]
			local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
			local area = sqrt(nx * nx + ny * ny + nz * nz)
			local turned = (ub - ua) * (vc - va) - (uc - ua) * (vb - va)
			local edge = sqrt(e1x * e1x + e1y * e1y + e1z * e1z)

			if area > 1e-12 and edge > 0 and abs(turned) > 1e-6 then
				nx, ny, nz = nx / area, ny / area, nz / area
				-- the axes the shader has: along the first edge, across it and out. The normal of the triangle may go into the head
				local out = (nx * a.normal[0] + ny * a.normal[1] + nz * a.normal[2]) < 0 and -1 or 1
				local xx, xy, xz = e1x / edge, e1y / edge, e1z / edge
				local yx, yy, yz = ny * xz - nz * xy, nz * xx - nx * xz, nx * xy - ny * xx
				-- the way that the hairs go on the texture, on the triangle
				local way_out, way_down = get_way(abs(side), down)
				local wu, wv = way_down, side < 0 and -way_out or way_out
				local s, t = (wu * (vc - va) - (uc - ua) * wv) / turned,
				((ub - ua) * wv - wu * (vb - va)) / turned
				local wx, wy, wz = e1x * s + e2x * t, e1y * s + e2y * t, e1z * s + e2z * t
				local angle = math.atan2(wx * yx + wy * yy + wz * yz, wx * xx + wy * xy + wz * xz)
				owed = owed + area / 2 * per_area * many

				while owed >= 1 do
					owed = owed - 1
					local p, q = random(), random()

					if p + q > 1 then p, q = 1 - p, 1 - q end

					local turn = angle + (random() + random() - 1) * 0.9
					local reach = LENGTH * long * (0.45 + 0.8 * random() * random() + 0.3 * random()) * mm
					local lift = 0.25 + 0.45 * random()
					local x, y = math.cos(turn) * reach, math.sin(turn) * reach
					local radius = RADIUS * (0.7 + 0.6 * random()) * mm
					local tone = random()
					local z = out * reach * lift
					hairs:AddOnSkin(ia, ib, ic, p, q, 0, 0, 0, radius, 0, tone, false)
					hairs:AddOnSkin(ia, ib, ic, p, q, x * 0.45, y * 0.45, z * 0.75, radius * 0.85, 0.5, tone, false)
					hairs:AddOnSkin(ia, ib, ic, p, q, x * 0.92, y * 0.92, z, radius * 0.25, 1, tone, true)
				end
			end
		end
	end

	return hairs
end

local made = setmetatable({}, {__mode = "v"})

-- the hairs for the head that a polygon is, nil for its coarser meshes
function fuzz.Get(polygon)
	polygon = polygon.SkinSource or polygon

	if polygon:GetLODLevel() ~= 0 or not polygon.packed then return end

	local key = polygon.packed.vertex_count .. " " .. polygon.packed.index_count
	local hairs = made[key]

	if not hairs then
		hairs = build(polygon)
		made[key] = hairs
	end

	return hairs
end

return fuzz
