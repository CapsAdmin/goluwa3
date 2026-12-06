local ffi = require("ffi")
local render2d = import("goluwa/render2d/render2d.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local decal_receivers = import("goluwa/render3d/surfaces/decal_receivers.lua")
local decal_piles = {}
local READ_SIZE = 256
local SPACING = 0.015
local SINK = 0.002
local MIN_FACING = 0.2
local PILE_START = 0.9
local MIN_PILE = 0.0005
local BRIDGE = 0.03
-- the pile follows the decal outline smoothed over this many meters, so the loose fringe does not make islands
local OUTLINE_BLUR = 0.025
local FloatArray = ffi.typeof("float[?]")
local ByteArray = ffi.typeof("uint8_t[?]")

do
	local cache = setmetatable({}, {__mode = "k"})

	function decal_piles.IsReady(material)
		local height = material:GetHeightTexture()
		return material:GetAlbedoTexture():IsReady() and (not height or height:IsReady())
	end

	function decal_piles.ReadChannel(texture, channel)
		local values = cache[texture] and cache[texture][channel]

		if values then return values end

		local target = render2d.DrawToTexture(READ_SIZE, READ_SIZE, function()
			render2d.PushBlendPreset("none")
			render2d.SetTexture(texture)
			render2d.SetColor(1, 1, 1, 1)
			render2d.DrawRect(0, 0, READ_SIZE, READ_SIZE)
			render2d.PopBlendMode()
		end)
		local pixels = target:Download():ToRGBA8()
		target:Remove()
		values = ByteArray(READ_SIZE * READ_SIZE)

		-- the render2d target comes back with its rows in the opposite order to the texture's v
		for y = 0, READ_SIZE - 1 do
			for x = 0, READ_SIZE - 1 do
				values[y * READ_SIZE + x] = pixels[((READ_SIZE - 1 - y) * READ_SIZE + x) * 4 + channel]
			end
		end

		cache[texture] = cache[texture] or {}
		cache[texture][channel] = values
		return values
	end
end

do
	local built = {}
	local next_order = 0

	function decal_piles.GetOrder(decal)
		if not decal.pile_order then
			next_order = next_order + 1
			decal.pile_order = next_order
		end

		return decal.pile_order
	end

	function decal_piles.GetBounds(decal)
		local m = decal.Owner.transform:GetWorldMatrix()
		local extent_x = math.abs(m.m00) + math.abs(m.m10) + math.abs(m.m20)
		local extent_z = math.abs(m.m02) + math.abs(m.m12) + math.abs(m.m22)
		return {
			min_x = m.m30 - extent_x,
			min_z = m.m32 - extent_z,
			max_x = m.m30 + extent_x,
			max_z = m.m32 + extent_z,
		}
	end

	local function overlaps(a, b)
		return a.max_x >= b.min_x and
			a.min_x <= b.max_x and
			a.max_z >= b.min_z and
			a.min_z <= b.max_z
	end

	function decal_piles.GetBelow(decal, bounds)
		local order = decal_piles.GetOrder(decal)
		local out = {}

		for other, entry in pairs(built) do
			if entry.order < order and overlaps(entry.bounds, bounds) then
				out[#out + 1] = entry.entity.visual
			end
		end

		return out
	end

	-- the piles built on top of what lay inside bounds, which have to be rebuilt when it changes
	function decal_piles.GetAbove(decal, bounds)
		local order = decal_piles.GetOrder(decal)
		local out = {}

		for other, entry in pairs(built) do
			if entry.order > order and overlaps(entry.bounds, bounds) then
				out[#out + 1] = other
			end
		end

		return out
	end

	function decal_piles.Register(decal, entity, bounds)
		built[decal] = {entity = entity, bounds = bounds, order = decal_piles.GetOrder(decal)}
	end

	function decal_piles.Remove(decal)
		local entry = built[decal]

		if not entry then return end

		built[decal] = nil
		entry.entity:Remove()
		return entry.bounds
	end
end

local function sample_shape(values, u, v)
	local x = (u - math.floor(u)) * READ_SIZE - 0.5
	local y = (v - math.floor(v)) * READ_SIZE - 0.5
	local x0, y0 = math.floor(x), math.floor(y)
	local fx, fy = x - x0, y - y0
	local x1, y1 = (x0 + 1) % READ_SIZE, (y0 + 1) % READ_SIZE
	x0, y0 = x0 % READ_SIZE, y0 % READ_SIZE
	local a = values[y0 * READ_SIZE + x0] + (
			values[y0 * READ_SIZE + x1] - values[y0 * READ_SIZE + x0]
		) * fx
	local b = values[y1 * READ_SIZE + x0] + (
			values[y1 * READ_SIZE + x1] - values[y1 * READ_SIZE + x0]
		) * fx
	return (a + (b - a) * fy) / 255
end

local function local_point(f, x, y, z)
	local o, r, u, k = f.origin, f.right, f.up, f.back
	x, y, z = x - o.x, y - o.y, z - o.z
	return x * r.x + y * r.y + z * r.z,
	x * u.x + y * u.y + z * u.z,
	x * k.x + y * k.y + z * k.z
end

local function rasterize(context, ax, ay, az, bx, by, bz, cx, cy, cz, nx, ny, nz)
	local f = context.frame

	if nx * f.back.x + ny * f.back.y + nz * f.back.z < MIN_FACING then return end

	local x1, y1, z1 = local_point(f, ax, ay, az)
	local x2, y2, z2 = local_point(f, bx, by, bz)
	local x3, y3, z3 = local_point(f, cx, cy, cz)
	local area = (x2 - x1) * (y3 - y1) - (x3 - x1) * (y2 - y1)

	if math.abs(area) < 1e-12 then return end

	local columns, rows, ground = context.columns, context.rows, context.ground
	local step_x, step_y = 2 * f.half_x / columns, 2 * f.half_y / rows
	local i0 = math.max(math.ceil((math.min(x1, x2, x3) + f.half_x) / step_x), 0)
	local i1 = math.min(math.floor((math.max(x1, x2, x3) + f.half_x) / step_x), columns)
	local j0 = math.max(math.ceil((math.min(y1, y2, y3) + f.half_y) / step_y), 0)
	local j1 = math.min(math.floor((math.max(y1, y2, y3) + f.half_y) / step_y), rows)

	for j = j0, j1 do
		local py = j * step_y - f.half_y

		for i = i0, i1 do
			local px = i * step_x - f.half_x
			local w1 = ((x2 - px) * (y3 - py) - (x3 - px) * (y2 - py)) / area
			local w2 = ((x3 - px) * (y1 - py) - (x1 - px) * (y3 - py)) / area
			local w3 = 1 - w1 - w2

			if w1 >= -1e-6 and w2 >= -1e-6 and w3 >= -1e-6 then
				local z = w1 * z1 + w2 * z2 + w3 * z3
				local index = j * (columns + 1) + i

				if z <= f.half_z and z >= -f.half_z and z > ground[index] then
					ground[index] = z
				end
			end
		end
	end
end

local function box_blur(from, scratch, to, columns, rows, radius)
	for pass = 1, 2 do
		local source, target = pass == 1 and from or scratch, pass == 1 and scratch or to

		for j = 0, rows do
			for i = 0, columns do
				local sum = 0

				for step = -radius, radius do
					local ni, nj = pass == 1 and i + step or i, pass == 2 and j + step or j

					if ni >= 0 and ni <= columns and nj >= 0 and nj <= rows then
						sum = sum + source[nj * (columns + 1) + ni]
					end
				end

				target[j * (columns + 1) + i] = sum / (2 * radius + 1)
			end
		end
	end
end

function decal_piles.Build(decal, material)
	local matrix = decal.Owner.transform:GetWorldMatrix()
	local right = Vec3(matrix.m00, matrix.m01, matrix.m02)
	local up = Vec3(matrix.m10, matrix.m11, matrix.m12)
	local back = Vec3(matrix.m20, matrix.m21, matrix.m22)
	local frame = {
		origin = Vec3(matrix.m30, matrix.m31, matrix.m32),
		half_x = right:GetLength(),
		half_y = up:GetLength(),
		half_z = back:GetLength(),
	}
	frame.right, frame.up, frame.back = right / frame.half_x, up / frame.half_y, back / frame.half_z
	local columns = math.max(math.ceil(2 * frame.half_x / SPACING), 1)
	local rows = math.max(math.ceil(2 * frame.half_y / SPACING), 1)
	local count = (columns + 1) * (rows + 1)
	local ground = FloatArray(count)

	for i = 0, count - 1 do
		ground[i] = -math.huge
	end

	local extent = Vec3(0, 0, 0)

	for _, axis in ipairs{right, up, back} do
		extent = extent + Vec3(math.abs(axis.x), math.abs(axis.y), math.abs(axis.z))
	end

	local min, max = frame.origin - extent, frame.origin + extent
	local bounds = decal_piles.GetBounds(decal)
	decal_receivers.New(decal_piles.GetBelow(decal, bounds)):ForEachTriangle(
		min.x,
		min.y,
		min.z,
		max.x,
		max.y,
		max.z,
		rasterize,
		{frame = frame, columns = columns, rows = rows, ground = ground}
	)
	local reach = math.max(math.floor(BRIDGE / SPACING + 0.5), 1)
	-- a closing (max then min) fills joints and gaps narrower than the reach without lifting slopes
	local dilated, bed = FloatArray(count), FloatArray(count)

	for pass = 1, 2 do
		local from, to = pass == 1 and ground or dilated, pass == 1 and dilated or bed

		for j = 0, rows do
			for i = 0, columns do
				local value = pass == 1 and -math.huge or math.huge

				for dj = math.max(j - reach, 0), math.min(j + reach, rows) do
					for di = math.max(i - reach, 0), math.min(i + reach, columns) do
						local other = from[dj * (columns + 1) + di]
						value = pass == 1 and math.max(value, other) or math.min(value, other)
					end
				end

				to[j * (columns + 1) + i] = value
			end
		end
	end

	local alpha = decal_piles.ReadChannel(material:GetAlbedoTexture(), 3)
	local height_map = material:GetHeightTexture()
	local relief = height_map and decal_piles.ReadChannel(height_map, 0)
	local u_range, v_range = decal.URange, decal.VRange
	local height = FloatArray(count)
	local uvs = FloatArray(count * 2)
	local raised = ByteArray(count)
	local any = false
	local coverage, scratch = FloatArray(count), FloatArray(count)
	local inside, depth = FloatArray(count), FloatArray(count)

	for j = 0, rows do
		for i = 0, columns do
			local index = j * (columns + 1) + i
			local u = u_range.x + (u_range.y - u_range.x) * i / columns
			local v = v_range.x + (v_range.y - v_range.x) * j / rows
			uvs[index * 2], uvs[index * 2 + 1] = u, v
			coverage[index] = sample_shape(alpha, u, v)
		end
	end

	box_blur(
		coverage,
		scratch,
		coverage,
		columns,
		rows,
		math.max(math.floor(OUTLINE_BLUR / SPACING + 0.5), 1)
	)

	for index = 0, count - 1 do
		inside[index] = coverage[index] >= PILE_START and 1 or 0
	end

	box_blur(
		inside,
		scratch,
		depth,
		columns,
		rows,
		math.max(math.floor(decal.PileFalloff / SPACING + 0.5), 1)
	)

	for j = 0, rows do
		for i = 0, columns do
			local index = j * (columns + 1) + i
			local taper = inside[index] * math.smoothstep(0.5, 1, depth[index])
			local pile = decal.PileHeight * taper * (
					relief and
					sample_shape(relief, uvs[index * 2], uvs[index * 2 + 1]) or
					1
				)
			local base = math.max(bed[index], ground[index])

			if pile > MIN_PILE and ground[index] > -math.huge then
				height[index] = base + pile
				raised[index] = 1
				any = true
			else
				height[index] = base - SINK
			end
		end
	end

	if not any then return end

	local builder = MeshBuilder.New()
	local vertex_of = {}
	local o, r, u, k = frame.origin, frame.right, frame.up, frame.back

	local function vertex(i, j)
		local index = j * (columns + 1) + i
		local existing = vertex_of[index]

		if existing then return existing end

		local lx, ly, lz = i / columns * 2 * frame.half_x - frame.half_x,
		j / rows * 2 * frame.half_y - frame.half_y,
		height[index]
		existing = builder:Vertex(
			r.x * lx + u.x * ly + k.x * lz,
			r.y * lx + u.y * ly + k.y * lz,
			r.z * lx + u.z * ly + k.z * lz,
			k.x,
			k.y,
			k.z,
			uvs[index * 2],
			uvs[index * 2 + 1]
		)
		vertex_of[index] = existing
		return existing
	end

	for j = 0, rows - 1 do
		for i = 0, columns - 1 do
			local a, b, c, d = j * (columns + 1) + i,
			j * (columns + 1) + i + 1,
			(j + 1) * (columns + 1) + i + 1,
			(j + 1) * (columns + 1) + i

			if
				ground[a] > -math.huge and
				ground[b] > -math.huge and
				ground[c] > -math.huge and
				ground[d] > -math.huge and
				raised[a] + raised[b] + raised[c] + raised[d] > 0
			then
				builder:Quad(vertex(i, j), vertex(i + 1, j), vertex(i + 1, j + 1), vertex(i, j + 1))
			end
		end
	end

	builder:BuildNormals()
	local ent = Entity.New{
		Name = decal.Owner:GetName() .. "_pile",
		Parent = Entity.World,
		Transient = true,
	}
	ent:AddComponent("transform"):SetPosition(frame.origin)
	local visual = ent:AddComponent("visual")
	visual:SetReceivesDecals(false)
	local primitive = Entity.New{Name = ent:GetName() .. "_primitive", Parent = ent, Transient = true}
	primitive:AddComponent("transform")
	local visual_primitive = primitive:AddComponent("visual_primitive")
	visual_primitive:SetPolygon3D(builder:Build{name = ent:GetName(), static = true})
	visual_primitive:SetMaterial(material)
	visual:BuildAABB()
	decal_piles.Register(decal, ent, bounds)
end

return decal_piles
