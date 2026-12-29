local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Material = import("goluwa/render3d/material/material.lua")
local families = import("goluwa/render3d/material/families.lua")
local face_shapes = import("lua/body/face_shapes.lua")
-- the teeth and gums of the heads of makehuman, which itself has no more than a smooth band for the upper and one for the lower ones.
-- They are where those are, and go along with them. The sizes of the teeth and the colors of the enamel are those of nobody (MIT, Ediz Ege Mercan, https://github.com/EddizEge/nobody)
local teeth = {}
teeth.Kind = "teeth"
-- all in millimeters, the teeth from the middle to the back. width, length up to the gums and by how much its edge is shorter. front and
-- back are how far it stands out on both sides of the line on which the teeth touch, at HEIGHTS of its length. neck is the share
-- of the width that is left at the gums, touch where it is widest, square how square it is at its edge and at the gums, lean by how many
-- degrees it leans out
local HEIGHTS = {0, 0.3, 0.6, 0.85, 1, 1.4}

local function molar(depth, data)
	data.front, data.back = {}, {}

	for i, share in ipairs{0.74, 0.92, 1, 0.97, 0.9, 0.74} do
		data.front[i] = share * depth / 2
	end

	for i, share in ipairs{0.7, 0.95, 1, 0.95, 0.88, 0.72} do
		data.back[i] = share * depth / 2
	end

	return data
end

local UPPER = {
	{
		width = 8.9,
		length = 9.6,
		short = 0,
		front = {0.8, 1.85, 2.6, 2.95, 2.8, 2.2},
		back = {0.8, 1.25, 2.2, 3.7, 3.8, 3.3},
		neck = 0.79,
		touch = 0.28,
		square = {4.6, 2.9},
		lean = 11,
		corner = 0.8,
	},
	{
		width = 6.8,
		length = 8.5,
		short = 0.62,
		front = {0.7, 1.65, 2.3, 2.6, 2.45, 1.9},
		back = {0.7, 1.15, 2, 3.3, 3.4, 2.9},
		neck = 0.77,
		touch = 0.34,
		square = {3.9, 2.5},
		lean = 9,
		corner = 1.15,
	},
	{
		width = 8,
		length = 9.7,
		short = 0.12,
		front = {0.9, 2.1, 2.85, 3.15, 3, 2.5},
		back = {1.1, 2, 3.2, 4.2, 4.2, 3.7},
		neck = 0.77,
		touch = 0.38,
		square = {2.5, 2.15},
		lean = 2,
		tip = 1.7,
	},
	molar(
		8.4,
		{
			width = 7.1,
			length = 7.6,
			short = 0.35,
			neck = 0.72,
			touch = 0.32,
			square = {2.2, 2.2},
			lean = -5,
			tip = 1.5,
		}
	),
	molar(
		8.6,
		{
			width = 6.8,
			length = 7.3,
			short = 0.45,
			neck = 0.74,
			touch = 0.32,
			square = {2.2, 2.2},
			lean = -6,
			tip = 1.3,
		}
	),
	molar(
		11.2,
		{
			width = 10.2,
			length = 7.1,
			short = 0.4,
			neck = 0.8,
			touch = 0.32,
			square = {2.9, 2.5},
			lean = -8,
			tips = 0.9,
		}
	),
	molar(
		11,
		{
			width = 9.4,
			length = 7.2,
			short = 0.4,
			neck = 0.8,
			touch = 0.32,
			square = {2.7, 2.4},
			lean = -9,
			tips = 0.9,
		}
	),
}
local LOWER = {
	{
		width = 5.1,
		length = 8,
		short = 0,
		front = {0.52, 1.3, 1.85, 2.3, 2.35, 2},
		back = {0.58, 1.2, 1.8, 2.8, 3, 2.7},
		neck = 0.77,
		touch = 0.19,
		square = {4.2, 2.5},
		lean = 3,
		corner = 0.5,
	},
	{
		width = 5.5,
		length = 8.2,
		short = 0.05,
		front = {0.55, 1.4, 1.95, 2.4, 2.45, 2.1},
		back = {0.6, 1.25, 1.9, 2.95, 3.15, 2.8},
		neck = 0.77,
		touch = 0.21,
		square = {4, 2.4},
		lean = 2,
		corner = 0.65,
	},
	{
		width = 7.2,
		length = 9.9,
		short = -0.12,
		front = {1.05, 2.2, 3, 3.55, 3.5, 2.9},
		back = {1.05, 1.8, 2.8, 3.8, 3.9, 3.5},
		neck = 0.79,
		touch = 0.31,
		square = {2.5, 2.1},
		lean = -2,
		tip = 1.6,
	},
	molar(
		7.8,
		{
			width = 7,
			length = 7.8,
			short = 0.1,
			neck = 0.72,
			touch = 0.31,
			square = {2.2, 2.1},
			lean = -8,
			tip = 1.4,
		}
	),
	molar(
		8.4,
		{
			width = 7.1,
			length = 7.5,
			short = 0.1,
			neck = 0.76,
			touch = 0.31,
			square = {2.3, 2.2},
			lean = -12,
			tip = 1.2,
		}
	),
	molar(
		10.4,
		{
			width = 11,
			length = 7.6,
			short = 0,
			neck = 0.82,
			touch = 0.31,
			square = {3, 2.6},
			lean = -16,
			tips = 0.9,
		}
	),
	molar(
		10.2,
		{
			width = 10.4,
			length = 7,
			short = 0,
			neck = 0.82,
			touch = 0.31,
			square = {3, 2.6},
			lean = -18,
			tips = 0.9,
		}
	),
}
-- the line on which the teeth touch from above: |side / half|^power + |forward / depth|^power = 1
local ARCH_POWER = 2.05
local UPPER_ARCH = {half = 22.8, depth = 40}
local LOWER_ARCH = {half = 20.6, depth = 37.4}
-- how much larger the mouths of makehuman are than that, whose bands are this far apart at the back, in meters
local SIZE, BAND = 0.99, 0.0714
-- how far in front of the bands the line is on which they touch, in meters
local FORWARD = 0.0036
-- the upper teeth are in front of the lower ones and go over their edges, less so at the back
local BEFORE, OVER, OVER_BACK = 2.3, 2, 0.4
-- the rings of a tooth and the corners of those, in shares of its length and in degrees. 0 to 180 is what one sees
local RINGS = {0, 0.045, 0.13, 0.32, 0.6, 0.86, 1.12}
local CORNERS = {0, 18, 42, 66, 90, 114, 138, 162, 180, 225, 270, 315}
-- those of the ones in front
local FRONT_CORNERS = {0, 7, 16, 26, 38, 52, 70, 90, 110, 128, 142, 154, 164, 173, 180, 225, 270, 315}
-- the gums from between the teeth and their edge upwards: how far up from that, and how much of the way to the root it is
local GUM_ROWS = {{0.2, -1}, {0, 0}, {0.8, 0.45}, {2.8, 0.8}, {6.5, 1}, {11, 1}}
-- how far back those of the lower jaw go in each of the rows. The skin below the lip is stretched over them when the mouth is wide open
local GUM_BACK = {0, 0, 0, 0.6, 3.6, 7.5}
-- how high over the edges of the teeth the upper ones end, in one line that does not go up and down with the teeth
local GUM_TOP = 20.5
local GUM_COLUMNS = 8
-- u of the gums, that of a tooth is below
local GUMS = 30

local function get_between(list, at)
	for i = 2, #HEIGHTS do
		if at <= HEIGHTS[i] or i == #HEIGHTS then
			local t = math.clamp((at - HEIGHTS[i - 1]) / (HEIGHTS[i] - HEIGHTS[i - 1]), 0, 1)
			t = t * t * (3 - 2 * t) * 0.35 + t * 0.65
			return list[i - 1] + (list[i] - list[i - 1]) * t
		end
	end
end

-- returns what gives the side and the forward of a place on an arch, by how far along it from the middle that is
local function get_arch(arch)
	local steps, side, forward, far = {{0, 0, 0}}, 0, 0, 0

	for i = 1, 400 do
		local angle = i / 400 * math.pi / 2
		local x = arch.half * math.sin(angle) ^ (2 / ARCH_POWER)
		local y = arch.depth * (math.max(math.cos(angle), 0) ^ (2 / ARCH_POWER) - 1)
		far = far + math.sqrt((x - side) ^ 2 + (y - forward) ^ 2)
		side, forward = x, y
		steps[#steps + 1] = {far, x, y}
	end

	return function(at)
		for i = 2, #steps do
			local a, b = steps[i - 1], steps[i]

			if at <= b[1] then
				local t = (at - a[1]) / (b[1] - a[1])
				return a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
			end
		end

		return side, forward - (at - far)
	end
end

-- how far across a ring one of its corners is, -1 to 1, and how far out, -1 to 1
local function get_corner(angle, square)
	local c, s = math.cos(math.rad(angle)), math.sin(math.rad(angle))
	return (c < 0 and -1 or 1) * math.abs(c) ^ (2 / square),
	(s < 0 and -1 or 1) * math.abs(s) ^ (2 / square)
end

-- the share of its width that a tooth has at a height
local function get_width(info, at)
	if at < info.touch then
		return 1 - 0.06 * ((info.touch - at) / info.touch) ^ 2
	end

	return 1 - (1 - info.neck) * 0.75 * ((at - info.touch) / (1 - info.touch)) ^ 1.6
end

local function get_square(info, at)
	return info.square[1] + (info.square[2] - info.square[1]) * math.min(at, 1)
end

-- how much higher than its lowest place the edge is
local function get_edge(info, across)
	across = math.abs(across)

	if info.tip then return info.tip * across ^ 1.4 end

	if info.tips then
		return info.tips * (0.5 + 0.5 * math.cos(across * math.pi / 0.48))
	end

	return info.corner * math.max((across - 0.5) / 0.5, 0) ^ 2.4
end

-- four points of a band which are not on a plane: the middle of its edge, its ends at the back, and what is above the first in the gums
local function get_anchors(band, up)
	local seen, list, back, width = {}, {}, math.huge, 0

	for _, corners in ipairs(band) do
		for _, vertex in ipairs(corners) do
			if not seen[vertex] then
				seen[vertex] = true
				list[#list + 1] = vertex
				back = math.min(back, vertex.position.x)
				width = math.max(width, math.abs(vertex.position.z) * 2)
			end
		end
	end

	local function find(is_there, sign)
		local best

		for _, vertex in ipairs(list) do
			if
				is_there(vertex.position) and
				(
					not best or
					vertex.position.y * sign > best.position.y * sign
				)
			then
				best = vertex
			end
		end

		assert(best, "a band of teeth has no middle or no ends")
		return best
	end

	local function is_middle(p)
		return math.abs(p.z) < width * 0.007
	end

	return {
		find(is_middle, -up),
		find(function(p)
			return p.x < back + width * 0.02 and p.z < 0
		end, -up),
		find(function(p)
			return p.x < back + width * 0.02 and p.z > 0
		end, -up),
		find(is_middle, up),
	}
end

-- returns what gives the shares of the anchors that a place is made of. All of them together are 1, some can be below 0
local function get_solver(anchors)
	local origin = anchors[1].position
	local a, b, c = anchors[2].position - origin, anchors[3].position - origin, anchors[4].position - origin
	local bc, ca, ab = b:GetCross(c), c:GetCross(a), a:GetCross(b)
	local volume = a:GetDot(bc)
	return function(p)
		local d = p - origin
		local x, y, z = d:GetDot(bc) / volume, d:GetDot(ca) / volume, d:GetDot(ab) / volume
		return {1 - x - y - z, x, y, z}
	end
end

-- adds the teeth and gums of one jaw to faces. place gives where side, forward and up are on the head
local function add_jaw(faces, kinds, arch, anchors, place)
	local get_along, solve = get_arch(arch), get_solver(anchors)

	local function new_vertex(side, forward, high, u, v)
		local p = place(side, forward, high)
		return {
			a = anchors[1].a,
			mix = anchors,
			shares = solve(p),
			position = p,
			normal = Vec3(0, 0, 0),
			u = u,
			v = v,
		}
	end

	-- a face that looks the way of out
	local function add(out, ...)
		local corners = {...}
		local a, b, c, d = corners[1].position,
		corners[2].position,
		corners[3].position,
		(corners[4] or corners[1]).position
		local n = (c - a):GetCross(d - b)

		if not corners[4] then n = (b - a):GetCross(c - a) end

		if n:GetDot(out) < 0 then
			n = n * -1
			local other = {}

			for i = #corners, 1, -1 do
				other[#other + 1] = corners[i]
			end

			corners = other
		end

		for _, vertex in ipairs(corners) do
			vertex.normal = vertex.normal + n
		end

		faces[#faces + 1] = corners
	end

	local first = #faces + 1

	for _, hand in ipairs{1, -1} do
		local from = 0
		local column_before

		for index, info in ipairs(kinds) do
			local side_a, forward_a = get_along(from)
			local side_b, forward_b = get_along(from + info.width)
			from = from + info.width
			local middle_side, middle_forward = (side_a + side_b) / 2, (forward_a + forward_b) / 2
			local along_side, along_forward = side_b - side_a, forward_b - forward_a
			local length = math.sqrt(along_side ^ 2 + along_forward ^ 2)
			along_side, along_forward = along_side / length, along_forward / length
			local lean = math.tan(math.rad(info.lean))

			-- across is along the arch, out to the lips and high up from the edge
			local function get(across, out, high)
				out = out - high * lean
				return (middle_side + along_side * across - along_forward * out) * hand,
				middle_forward + along_forward * across + along_side * out,
				high + info.short
			end

			local half = length / 2

			local function new(across, out, high, u, v)
				local side, forward, h = get(across, out, high)
				return new_vertex(side, forward, h, u * hand, v)
			end

			local rings = {}
			local angles = index <= 3 and FRONT_CORNERS or CORNERS

			for r, at in ipairs(RINGS) do
				rings[r] = {}
				local wide, square = get_width(info, at) * half * 0.995, get_square(info, at)
				local front, back = get_between(info.front, at), get_between(info.back, at)

				for k, angle in ipairs(angles) do
					local across, out = get_corner(angle, square)
					local high = at * info.length + get_edge(info, across) * (1 - math.min(at, 1)) ^ 2
					rings[r][k] = new(
						across * wide,
						out * (out > 0 and front or back),
						high,
						(index - 1) * 3 + 1.5 + across,
						high / info.length
					)
				end
			end

			local function get_place(across, out, high)
				return place(get(across, out, high))
			end

			for r = 1, #RINGS - 1 do
				for k = 1, #angles do
					local next_k = k % #angles + 1
					local a, b, c, d = rings[r][k], rings[r][next_k], rings[r + 1][next_k], rings[r + 1][k]
					local middle = (a.position + b.position + c.position + d.position) / 4
					add(middle - get_place(0, 0, (RINGS[r] + RINGS[r + 1]) / 2 * info.length), a, b, c, d)
				end
			end

			local deep = info.tips and 1.6 or info.tip and index > 3 and 1.8 or 0
			local top = new(0, 0, deep, (index - 1) * 3 + 1.5, deep / info.length)
			local down = get_place(0, 0, -1) - get_place(0, 0, 0)

			for k = 1, #angles do
				add(down, rings[1][k], rings[1][k % #angles + 1], top)
			end

			-- they go down between the teeth
			local drop = info.length * (index <= 3 and 0.42 or 0.32)

			for k = 0, GUM_COLUMNS do
				local across = k / GUM_COLUMNS * 2 - 1
				local column = {}
				local edge = info.length - drop * math.abs(across) ^ 3.4
				local at = edge / info.length
				local inside = math.min(math.abs(across) / get_width(info, at), 1)
				local square = get_square(info, at)
				local on_tooth = get_between(info.front, at) * (1 - inside ^ square) ^ (1 / square)
				local root = info.front[5] + 0.5 - 1.1 * math.abs(across) ^ 2

				for r, row in ipairs(GUM_ROWS) do
					local high, share = edge + row[1], row[2]
					local out = on_tooth + 0.22

					if share < 0 then
						out = out - 1.2
					else
						out = out + (root - out) * share + math.sin(math.min(row[1] / 2.8, 1) * math.pi) * 0.3
					end

					if kinds == LOWER then
						out = out - GUM_BACK[r]
					elseif r == #GUM_ROWS then
						high = GUM_TOP - info.short
					end

					column[r] = new(across * half, out, high, GUMS + across, row[1])
				end

				if k == 0 and column_before then
					-- both teeth have the one between them
					for r, vertex in ipairs(column) do
						local other = column_before[r]
						other.position = (other.position + vertex.position) / 2
						other.shares = solve(other.position)
					end

					column = column_before
				elseif column_before then
					for r = 1, #GUM_ROWS - 1 do
						add(
							get_place(0, 1, 0) - get_place(0, 0, 0),
							column_before[r],
							column[r],
							column[r + 1],
							column_before[r + 1]
						)
					end
				end

				column_before = column
			end
		end
	end

	for i = first, #faces do
		for _, vertex in ipairs(faces[i]) do
			vertex.normal = vertex.normal:GetNormalized()
		end
	end
end

-- the faces of the teeth and gums in place of the bands of makehuman, which are lists of quads. Their vertices are each made of the same
-- four of a band: mix has those, and shares how much of each
function teeth.Build(upper, lower)
	local above, below = get_anchors(upper, 1), get_anchors(lower, -1)
	local scale = BAND / math.abs(above[2].position.z - above[3].position.z)

	for _, anchors in ipairs{above, below} do
		for _, vertex in ipairs(anchors) do
			vertex.position = vertex.position * scale
		end
	end

	local middle, left = above[1].position, above[2].position
	local size = SIZE / 1000
	-- the edges go up towards the back
	local rise = (left.y - middle.y) / (middle.x - left.x)
	local faces = {}

	add_jaw(
		faces,
		UPPER,
		UPPER_ARCH,
		above,
		function(side, forward, high)
			return Vec3(
				middle.x + FORWARD + forward * size,
				middle.y - 0.0003 - forward * size * rise + high * size,
				side * size
			)
		end
	)

	add_jaw(
		faces,
		LOWER,
		LOWER_ARCH,
		below,
		function(side, forward, high)
			local over = OVER + (OVER_BACK - OVER) * math.min(-forward / 20, 1)
			return Vec3(
				middle.x + FORWARD + (forward - BEFORE) * size,
				middle.y - 0.0003 - forward * size * rise + (over - high) * size,
				side * size
			)
		end
	)

	return faces
end

-- where a vertex of those is on a build, by the positions of that
function teeth.GetPlace(vertex, positions)
	local p = Vec3(0, 0, 0)

	for i, anchor in ipairs(vertex.mix) do
		p = p + positions[anchor.a] * vertex.shares[i]
	end

	return p, vertex.normal
end

-- u has which tooth it is and how far across it, below 0 for those of the right side, and v how far up from its edge in shares of its length.
-- For the gums v is how far they are from their edge in millimeters
local SOURCE = [[
float teeth_hash(float n) {
	return fract(sin(n * 12.9898 + 4.1) * 43758.5453);
}

void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {
	float place = abs(uv.x);

	if (place > ]] .. GUMS - 5 .. [[.0) {
		float3 flesh = lerp(float3(0.52, 0.25, 0.22), float3(0.36, 0.12, 0.11), smoothstep(0.5, 6.0, uv.y));
		r.albedo = flesh / max(color_model.ColorMultiplier.rgb, float3(0.1));
		r.roughness = 0.34;
		r.occlusion = lerp(0.15, 0.6, smoothstep(1.0, 7.0, uv.y));
		return;
	}

	float index = floor(place / 3.0);
	float across = place - index * 3.0 - 1.5;
	float seed = index + (uv.x < 0.0 ? 17.0 : 0.0);
	float is_front = index < 2.5 ? 1.0 : 0.0;
	// yellow at the gums, see-through and a little blue at the edge
	float3 color = lerp(float3(0.74, 0.69, 0.605), float3(0.67, 0.585, 0.465), smoothstep(0.45, 1.05, uv.y));
	color = lerp(color, float3(0.55, 0.535, 0.49), (1.0 - smoothstep(0.02, 0.2, uv.y)) * 0.5 * is_front);
	color *= index == 2.0 ? float3(0.97, 0.94, 0.88) : float3(1.0);
	color *= 1.0 + (teeth_hash(seed + 7.0) - 0.5) * 0.07;
	// light that goes in between them comes back orange
	float between = smoothstep(0.8, 1.0, abs(across));
	color *= lerp(float3(1.0), float3(0.75, 0.6, 0.47), between);
	r.albedo = color;
	r.roughness = 0.3;
	// little light gets in behind the lips, and less the further back in the mouth it is
	r.occlusion = max(lerp(0.08, 0.88, smoothstep(11.0, 19.0, place)), between * 0.55);
}
]]
local PROGRAM

-- they get yellow with the years
function teeth.Update(material, data)
	local old = data.age
	material:SetColorMultiplier(Color(1 - old * 0.1, 1 - old * 0.2, 1 - old * 0.32, 1))
end

function teeth.New(data)
	local material = Material.New{
		RoughnessMultiplier = 1,
		MetallicMultiplier = 0,
		SpecularMultiplier = 0.7,
		-- light goes a few millimeters into enamel and gums
		Subsurface = families.SKIN.Subsurface,
		SubsurfaceRadius = families.SKIN.SubsurfaceRadius,
		SubsurfaceColor = Color(0.9, 0.7, 0.5, 1),
	}
	material:SetName("body/teeth")
	teeth.Update(material, data)

	if RENDER_3D then
		PROGRAM = PROGRAM or
			import("goluwa/render3d/material/surface_programs.lua").Register("teeth", SOURCE, "teeth", true)
		material:SetSurfaceProgram(PROGRAM)
	end

	return material
end

-- in steps, so that people share them
function teeth.GetMaterial(build)
	return {
		kind = teeth.Kind,
		data = {age = math.round(math.clamp(face_shapes.Get(build, "age"), 0, 1) * 8) / 8},
	}
end

return teeth
