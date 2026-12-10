local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Texture = import("goluwa/render/texture.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
-- small things on weathered ground: dead leaves, weeds and grass creeping out of joints and cracks
local scatter_litter_mesh = {}
-- a leaf or blade is a strip along its midrib, so its outline is geometry and needs no alpha
local ALONG = 6
local HUES = 8
local materials = {}
-- u picks one of HUES colours, v runs across the leaf from edge to midrib
local SURFACES = {
	dead = {0.85, 0.4, 0.25, Color(1.0, 0.7, 0.35, 1)},
	green = {0.6, 0.4, 0.45, Color(0.8, 1.1, 0.5, 1)},
	stone = {0.85, 0.4, 0, Color(1, 1, 1, 1)},
	trash = {0.35, 0.8, 0, Color(1, 1, 1, 1)},
	clear = {0.22, 1.0, 0, Color(1, 1, 1, 1)},
	bag = {0.28, 0.7, 0.65, Color(1, 1, 1, 1)},
	soft = {0.95, 0.3, 0.35, Color(1, 1, 1, 1)},
}

local function get_material(kind)
	if materials[kind] then return materials[kind] end

	local hues = kind == "bag" and
		[[
		float3(0.74, 0.74, 0.72), float3(0.3, 0.45, 0.66), float3(0.75, 0.45, 0.55), float3(0.6, 0.14, 0.12),
		float3(0.24, 0.42, 0.28), float3(0.035, 0.035, 0.04), float3(0.75, 0.65, 0.25), float3(0.55, 0.57, 0.6)
	]] or
		kind == "soft" and
		[[
		float3(0.84, 0.83, 0.8), float3(0.82, 0.8, 0.76), float3(0.8, 0.78, 0.72), float3(0.7, 0.66, 0.6),
		float3(0.84, 0.83, 0.8), float3(0.82, 0.8, 0.76), float3(0.8, 0.78, 0.72), float3(0.7, 0.66, 0.6)
	]] or
		kind == "clear" and
		[[
		float3(0.45, 0.46, 0.48), float3(0.45, 0.46, 0.48), float3(0.45, 0.46, 0.48), float3(0.45, 0.46, 0.48),
		float3(0.55, 0.56, 0.58), float3(0.45, 0.46, 0.48), float3(0.45, 0.46, 0.48), float3(0.45, 0.46, 0.48)
	]] or
		kind == "trash" and
		[[
		float3(0.08, 0.36, 0.09), float3(0.72, 0.71, 0.67), float3(0.62, 0.36, 0.12), float3(0.42, 0.6, 0.74),
		float3(0.5, 0.52, 0.55), float3(0.58, 0.6, 0.63), float3(0.06, 0.5, 0.36), float3(0.28, 0.26, 0.23)
	]] or
		kind == "stone" and
		[[
		float3(0.3, 0.29, 0.27), float3(0.22, 0.21, 0.2), float3(0.36, 0.33, 0.29), float3(0.16, 0.15, 0.14),
		float3(0.27, 0.24, 0.2), float3(0.4, 0.39, 0.37), float3(0.2, 0.18, 0.16), float3(0.32, 0.3, 0.3)
	]] or
		kind == "dead" and
		[[
		float3(0.12, 0.065, 0.03), float3(0.17, 0.07, 0.025), float3(0.19, 0.12, 0.045), float3(0.06, 0.04, 0.025),
		float3(0.11, 0.09, 0.065), float3(0.08, 0.05, 0.035), float3(0.22, 0.15, 0.06), float3(0.045, 0.035, 0.025)
	]] or
		[[
		float3(0.035, 0.075, 0.015), float3(0.05, 0.09, 0.02), float3(0.03, 0.06, 0.018), float3(0.07, 0.1, 0.03),
		float3(0.045, 0.085, 0.025), float3(0.08, 0.09, 0.035), float3(0.025, 0.05, 0.016), float3(0.06, 0.08, 0.028)
	]]
	local texture = Texture.New{
		width = 64,
		height = 32,
		format = "r8g8b8a8_srgb",
		mip_map_levels = "auto",
		image = {
			usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
		},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			mipmap_mode = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	-- leaves get a pale midrib and a darker rim, stones a speckle
	local detail = (
			kind == "trash" or
			kind == "clear" or
			kind == "bag" or
			kind == "soft"
		)
		and
		"c *= 0.92 + 0.08 * uv.y;" or
		kind == "stone" and
		"c *= 0.8 + 0.4 * frac(sin(dot(floor(uv * float2(64.0, 32.0)), float2(12.9898, 78.233))) * 43758.5453);" or
		[[
			float across = abs(uv.y * 2.0 - 1.0);
			c *= 1.0 + 0.25 * (1.0 - smoothstep(0.0, 0.08, across)) - 0.2 * smoothstep(0.75, 1.0, across);
			c *= 0.9 + 0.1 * sin(uv.y * 40.0 + uv.x * 300.0);
		]]
	texture:Shade(
		(
			[[
		float4 shade(float2 uv, float3 _cube_dir) {
			const float3 hues[%d] = float3[%d](%s);
			float3 c = hues[min(int(uv.x * %d.0), %d)];
			%s
			return float4(c, 1.0);
		}
	]]
		):format(HUES, HUES, hues, HUES, HUES - 1, detail)
	)
	local material = Material.New()
	material:SetAlbedoTexture(texture)
	material:SetDoubleSided(true)
	material:SetMetallicMultiplier(0)
	-- roughness, specular, diffuse transmission and its colour per kind; clear plastic cannot be see through in a scatter
	-- draw, so it is darkish and glossy and reads by its reflections, and a thin bag lets the light through instead
	local surface = SURFACES[kind]
	material:SetRoughnessMultiplier(surface[1])
	material:SetSpecularMultiplier(surface[2])
	material:SetDiffuseTransmission(surface[3])
	material:SetTransmissionScattering(0.5)
	material:SetTransmissionColor(surface[4])
	materials[kind] = material
	return material
end

local function random(seed)
	local state = seed * 2654435761 % 4294967296
	return function()
		state = (state * 1664525 + 1013904223) % 4294967296
		return state / 4294967296
	end
end

-- one leaf from root along heading, rising at pitch (radians) and bending back down toward its tip by droop, with its
-- sides cupped; shape is the width profile exponent (small is a broad leaf, large a narrow blade)
local function add_leaf(
	polygon,
	indices,
	first,
	root,
	heading,
	pitch,
	droop,
	length,
	width,
	cup,
	hue,
	shape
)
	local forward = Vec3(math.cos(heading), 0, math.sin(heading))
	local side = Vec3(-forward.z, 0, forward.x)
	local center = root
	local previous = root

	for row = 0, ALONG do
		local t = row / ALONG
		local angle = pitch - droop * t
		local direction = forward * math.cos(angle) + Vec3(0, math.sin(angle), 0)

		if row > 0 then center = previous + direction * (length / ALONG) end

		previous = center
		local half = width * 0.5 * math.sin(math.pi * math.min(0.08 + t * 0.97, 1)) ^ shape
		local up = side:GetCross(direction):GetNormalized()

		if up.y < 0 then up = up * -1 end

		for across = -1, 1 do
			polygon:AddVertex{
				pos = center + side * (half * across) + up * (cup * across * across),
				normal = (up - side * (across * cup * 2 / math.max(width, 0.0005))):GetNormalized(),
				uv = Vec2(hue, across * 0.5 + 0.5),
			}
		end
	end

	for row = 0, ALONG - 1 do
		for column = 0, 1 do
			local a = first + row * 3 + column + 1
			list.insert(indices, a)
			list.insert(indices, a + 3)
			list.insert(indices, a + 1)
			list.insert(indices, a + 1)
			list.insert(indices, a + 3)
			list.insert(indices, a + 4)
		end
	end

	return first + (ALONG + 1) * 3
end

-- vertices at the same place average the normals of the faces around them that bend less than this, so lumps, wads
-- and tubes shade round while the folds of a carton or a tray stay sharp
local SMOOTH_COS = math.cos(math.rad(60))

local function smooth_normals(polygon)
	local groups = {}
	local vertices = polygon:GetVertices()

	for _, vertex in ipairs(vertices) do
		local p = vertex.pos
		local key = math.floor(p.x * 20000 + 0.5) .. "," .. math.floor(p.y * 20000 + 0.5) .. "," .. math.floor(p.z * 20000 + 0.5)
		groups[key] = groups[key] or {}
		list.insert(groups[key], vertex)
	end

	local smoothed = {}

	for _, group in pairs(groups) do
		for _, vertex in ipairs(group) do
			local sum = Vec3(0, 0, 0)

			for _, other in ipairs(group) do
				if other.normal:GetDot(vertex.normal) > SMOOTH_COS then
					sum = sum + other.normal
				end
			end

			smoothed[vertex] = sum:GetNormalized()
		end
	end

	for vertex, normal in pairs(smoothed) do
		vertex.normal = normal
	end
end

local function finish(polygon, indices, kind)
	smooth_normals(polygon)
	polygon:Upload(indices)
	return {{mesh = polygon, material = get_material(kind)}}
end

-- a few dead leaves lying flat on the ground, curled along and across, overlapping
function scatter_litter_mesh.Build(options)
	local rand = random(options.seed)
	local polygon = Polygon3D.New()
	local indices = {}
	local count = 0

	for leaf = 1, options.leaves do
		local angle = rand() * math.pi * 2
		local distance = math.sqrt(rand()) * options.radius
		local length = math.lerp(rand(), 0.025, 0.06)
		local heading = rand() * math.pi * 2
		local root = Vec3(math.cos(angle) * distance, 0.002 + leaf * 0.0015, math.sin(angle) * distance) - Vec3(math.cos(heading), 0, math.sin(heading)) * (
				length * 0.3
			)
		count = add_leaf(
			polygon,
			indices,
			count,
			root,
			heading,
			math.lerp(rand(), 0.0, 0.2),
			math.lerp(rand(), -0.1, 0.3),
			length,
			length * math.lerp(rand(), 0.35, 0.6),
			math.lerp(rand(), -0.06, 0.14) * length * 0.5,
			(math.floor(rand() * HUES) + 0.5) / HUES,
			0.8
		)
	end

	return finish(polygon, indices, "dead")
end

-- creeping grass out of a joint: thin blades sprawling low in every direction, so neighbouring tufts in a joint join
-- into a run along it
function scatter_litter_mesh.BuildCreeping(options)
	local rand = random(options.seed)
	local polygon = Polygon3D.New()
	local indices = {}
	local count = 0
	local hue = (math.floor(rand() * HUES) + 0.5) / HUES

	for _ = 1, options.blades do
		local length = options.length * math.lerp(rand(), 0.5, 1.0)
		count = add_leaf(
			polygon,
			indices,
			count,
			Vec3((rand() - 0.5) * 0.01, 0, (rand() - 0.5) * 0.01),
			rand() * math.pi * 2,
			math.lerp(rand(), 0.1, 0.5),
			math.lerp(rand(), 0.3, 0.9),
			length,
			math.lerp(rand(), 0.002, 0.0035),
			0.0004,
			rand() < 0.7 and hue or (math.floor(rand() * HUES) + 0.5) / HUES,
			2.5
		)
	end

	return finish(polygon, indices, "green")
end

-- a few pebbles and crumbs of concrete: flattened lumps with jittered corners, half sunk into the dirt
function scatter_litter_mesh.BuildPebbles(options)
	local rand = random(options.seed)
	local polygon = Polygon3D.New()
	local indices = {}
	local count = 0
	-- an octahedron split once: 18 corners on a sphere
	local corners = {}

	for _, axis in ipairs{
		Vec3(1, 0, 0),
		Vec3(-1, 0, 0),
		Vec3(0, 1, 0),
		Vec3(0, -1, 0),
		Vec3(0, 0, 1),
		Vec3(0, 0, -1),
	} do
		corners[#corners + 1] = axis
	end

	local faces = {
		{1, 3, 5},
		{5, 3, 2},
		{2, 3, 6},
		{6, 3, 1},
		{5, 4, 1},
		{2, 4, 5},
		{6, 4, 2},
		{1, 4, 6},
	}

	for _ = 1, options.stones do
		local angle = rand() * math.pi * 2
		local distance = math.sqrt(rand()) * options.radius
		local size = options.size * math.lerp(rand() ^ 2, 0.6, 1.0)
		local center = Vec3(math.cos(angle) * distance, size * 0.25, math.sin(angle) * distance)
		local stretch = Vec3(
			math.lerp(rand(), 0.8, 1.4),
			math.lerp(rand(), 0.35, 0.7),
			math.lerp(rand(), 0.8, 1.3)
		)
		local hue = (math.floor(rand() * HUES) + 0.5) / HUES
		local jitter = {}

		for i, corner in ipairs(corners) do
			jitter[i] = corner * math.lerp(rand(), 0.75, 1.15)
		end

		for _, face in ipairs(faces) do
			local a, b, c = jitter[face[1]], jitter[face[2]], jitter[face[3]]
			-- each face split in four with its midpoints pushed out a little, so the lump is not a diamond
			local ab = (
					(
						a + b
					) * 0.5
				):GetNormalized() * (
					(
						a:GetLength() + b:GetLength()
					) * 0.5 * math.lerp(rand(), 0.95, 1.1)
				)
			local bc = (
					(
						b + c
					) * 0.5
				):GetNormalized() * (
					(
						b:GetLength() + c:GetLength()
					) * 0.5 * math.lerp(rand(), 0.95, 1.1)
				)
			local ca = (
					(
						c + a
					) * 0.5
				):GetNormalized() * (
					(
						c:GetLength() + a:GetLength()
					) * 0.5 * math.lerp(rand(), 0.95, 1.1)
				)

			for _, tri in ipairs{{a, ab, ca}, {ab, b, bc}, {ca, bc, c}, {ab, bc, ca}} do
				local p1 = center + tri[1] * stretch * (size * 0.5)
				local p2 = center + tri[2] * stretch * (size * 0.5)
				local p3 = center + tri[3] * stretch * (size * 0.5)
				local normal = (p2 - p1):GetCross(p3 - p1):GetNormalized()

				if normal:Dot(p1 - center) < 0 then normal = normal * -1 else p2, p3 = p3, p2 end

				for _, p in ipairs{p1, p2, p3} do
					polygon:AddVertex{pos = p, normal = normal, uv = Vec2(hue, 0.5)}
				end

				list.insert(indices, count + 1)
				list.insert(indices, count + 2)
				list.insert(indices, count + 3)
				count = count + 3
			end
		end
	end

	return finish(polygon, indices, "stone")
end

-- a small weed: a rosette of broad leaves close to the ground, or a sprig of paired leaves up a short stem
function scatter_litter_mesh.BuildWeed(options)
	local rand = random(options.seed)
	local polygon = Polygon3D.New()
	local indices = {}
	local count = 0
	local hue = (math.floor(rand() * HUES) + 0.5) / HUES

	if options.sprig then
		local height = options.size
		local stem_heading = rand() * math.pi * 2
		local lean = Vec3(math.cos(stem_heading), 0, math.sin(stem_heading)) * 0.35
		count = add_leaf(
			polygon,
			indices,
			count,
			Vec3(0, 0, 0),
			stem_heading,
			1.2,
			0.2,
			height,
			0.0025,
			0,
			hue,
			3
		)

		for pair = 1, options.leaves do
			local at = Vec3(0, height * pair / (options.leaves + 1), 0) + lean * (
					height * pair / (
						options.leaves + 1
					)
				)
			local heading = rand() * math.pi * 2

			for side = 0, 1 do
				local length = height * math.lerp(rand(), 0.25, 0.4) * (1.2 - pair / (options.leaves + 1) * 0.5)
				count = add_leaf(
					polygon,
					indices,
					count,
					at,
					heading + side * math.pi,
					math.lerp(rand(), 0.2, 0.6),
					0.5,
					length,
					length * 0.6,
					length * 0.06,
					hue,
					0.9
				)
			end
		end
	else
		for i = 1, options.leaves do
			local length = options.size * math.lerp(rand(), 0.6, 1.0)
			count = add_leaf(
				polygon,
				indices,
				count,
				Vec3(0, 0.001 * i, 0),
				(i + rand() * 0.6) / options.leaves * math.pi * 2,
				math.lerp(rand(), 0.1, 0.5),
				math.lerp(rand(), 0.2, 0.6),
				length,
				length * math.lerp(rand(), 0.55, 0.85),
				length * 0.08,
				rand() < 0.8 and hue or (math.floor(rand() * HUES) + 0.5) / HUES,
				0.9
			)
		end
	end

	return finish(polygon, indices, "green")
end

do
	-- trash colours, the row of the trash palette
	local CARTON, PAPER, FILTER, MASK, FILM, CLEAR, STRAW = 0, 1, 2, 3, 4, 5, 6
	-- colours past the trash palette are the bag palette (8 to 15) and the tissue palette (16 to 23)
	local BAG, TISSUE = 8, 16

	local function hue(index)
		return (index + 0.5) / HUES
	end

	-- clear plastic goes to its own glossy material, everything else to the trash palette
	-- the normal faces away from inside, or up for a sheet without one
	local function add_triangle(sinks, a, b, c, color, inside)
		local sink = color >= TISSUE and
			sinks.soft or
			color >= BAG and
			sinks.bag or
			(
				color == FILM or
				color == CLEAR
			)
			and
			sinks.clear or
			sinks.trash
		color = color % 8
		local normal = (b - a):GetCross(c - a):GetNormalized()
		local away = inside and (a + b + c) / 3 - inside or Vec3(0, 1, 0)

		if normal:GetDot(away) < 0 then normal = normal * -1 else b, c = c, b end

		-- a double sided material flips the normal of a back facing triangle, and front faces wind against the cross
		-- product here, so the winding is set from the normal
		for _, p in ipairs{a, b, c} do
			sink.polygon:AddVertex{pos = p, normal = normal, uv = Vec2(hue(color), 0.5)}
		end

		list.insert(sink.indices, sink.count + 1)
		list.insert(sink.indices, sink.count + 2)
		list.insert(sink.indices, sink.count + 3)
		sink.count = sink.count + 3
	end

	local function add_quad(sinks, a, b, c, d, color, inside)
		add_triangle(sinks, a, b, c, color, inside)
		add_triangle(sinks, a, c, d, color, inside)
	end

	-- a box from corners given by place(x, y, z) for y, z in -1 and 1 and x in slices + 1 steps from -1 to 1, so it can be
	-- squashed and bent along its length
	local function add_box(sinks, place, color, slices)
		slices = slices or 1
		local rings = {}
		local center = Vec3(0, 0, 0)

		for i = 0, slices do
			local x = i / slices * 2 - 1
			rings[i] = {place(x, -1, -1), place(x, 1, -1), place(x, 1, 1), place(x, -1, 1)}

			for _, p in ipairs(rings[i]) do
				center = center + p
			end
		end

		center = center / ((slices + 1) * 4)

		for i = 0, slices - 1 do
			local inside = (rings[i][1] + rings[i][3] + rings[i + 1][1] + rings[i + 1][3]) / 4

			for k = 1, 4 do
				local l = k % 4 + 1
				add_quad(sinks, rings[i][k], rings[i + 1][k], rings[i + 1][l], rings[i][l], color, inside)
			end
		end

		for _, i in ipairs{0, slices} do
			add_quad(sinks, rings[i][1], rings[i][2], rings[i][3], rings[i][4], color, center)
		end
	end

	-- a tube from a to b with a radius at each end, open, sides colours per ring segment by color(t)
	local function add_tube(sinks, a, b, ra, rb, sides, color, squash)
		local axis = (b - a):GetNormalized()
		local side = math.abs(axis.y) < 0.9 and
			axis:GetCross(Vec3(0, 1, 0)):GetNormalized() or
			axis:GetCross(Vec3(1, 0, 0)):GetNormalized()
		local up = side:GetCross(axis):GetNormalized()

		for i = 0, sides - 1 do
			local a0, a1 = i / sides * math.pi * 2, (i + 1) / sides * math.pi * 2

			local function ring(center, r, angle)
				return center + side * (
						math.cos(angle) * r
					) + up * (
						math.sin(angle) * r * (
							squash or
							1
						)
					)
			end

			local p0, p1 = ring(a, ra, a0), ring(b, rb, a1)
			add_quad(
				sinks,
				p0,
				ring(b, rb, a0),
				p1,
				ring(a, ra, a1),
				color,
				a + axis * ((p0 + p1) * 0.5 - a):GetDot(axis)
			)
		end
	end

	-- a crumpled sheet: a disc of jittered points folded up and down
	local function add_crumple(sinks, rand, center, size, height, color)
		local rings, around = 3, 8
		local points = {}

		for r = 0, rings do
			points[r] = {}

			for i = 0, around - 1 do
				local angle = (i + (r % 2) * 0.5) / around * math.pi * 2
				local radius = r / rings * size * math.lerp(rand(), 0.7, 1.15)
				points[r][i] = center + Vec3(
						math.cos(angle) * radius,
						height * rand() * (1 - r / rings * 0.6),
						math.sin(angle) * radius * 0.7
					)
			end
		end

		for r = 0, rings - 1 do
			for i = 0, around - 1 do
				local j = (i + 1) % around
				add_quad(sinks, points[r][i], points[r][j], points[r + 1][j], points[r + 1][i], color)
			end
		end
	end

	local BUILDERS = {
		-- a drink carton trodden flat in the middle, its straw still in
		carton = function(sinks, rand)
			local dent = math.lerp(rand(), 0.4, 0.8)

			add_box(
				sinks,
				function(x, y, z)
					local squash = 1 - dent * (1 - math.abs(x)) ^ 2 * 0.6
					return Vec3(x * 0.052, (y + 1) * 0.02 * squash, z * 0.02 * (2 - squash))
				end,
				CARTON,
				6
			)

			add_tube(sinks, Vec3(0.05, 0.035, 0), Vec3(0.11, 0.05, 0.02), 0.003, 0.003, 5, STRAW)
		end,
		-- a cigarette butt: its orange filter and a white stub
		butts = function(sinks, rand)
			local angle = rand() * math.pi * 2
			local at = Vec3(0, 0.004, 0)
			local dir = Vec3(math.cos(angle), 0, math.sin(angle))
			local filter = 0.02
			local stub = math.lerp(rand(), 0.005, 0.02)
			add_tube(sinks, at, at + dir * filter, 0.004, 0.004, 6, FILTER)
			add_tube(sinks, at + dir * filter, at + dir * (filter + stub), 0.004, 0.0038, 6, PAPER)
		end,
		-- a surgical mask lying open: a pleated panel bent over a curve, its ear loops flat on the ground
		mask = function(sinks, rand)
			local yaw = rand() * math.pi
			local rows, columns = 6, 8
			-- how high the panel bends over its middle, and a little sag per column, picked once so the quads share corners
			local bend = 0.01 + rand() * 0.002
			local sag = {}

			for c = 0, columns do
				sag[c] = rand() * 0.002
			end

			local function point(u, v)
				local x, z = (u - 0.5) * 0.17, (v - 0.5) * 0.09
				-- three soft pleats across the panel
				local pleat = 0.0015 * math.sin(v * math.pi * 6)
				return Vec3(
					x * math.cos(yaw) - z * math.sin(yaw),
					0.004 + bend * math.sin(u * math.pi) + sag[math.floor(u * columns + 0.5)] + pleat,
					x * math.sin(yaw) + z * math.cos(yaw)
				)
			end

			for r = 0, rows - 1 do
				for c = 0, columns - 1 do
					add_quad(
						sinks,
						point(c / columns, r / rows),
						point((c + 1) / columns, r / rows),
						point((c + 1) / columns, (r + 1) / rows),
						point(c / columns, (r + 1) / rows),
						MASK
					)
				end
			end

			for _, u in ipairs{0, 1} do
				local a, b = point(u, 0.1), point(u, 0.9)
				local out = (point(u, 0.5) - point(0.5, 0.5)):GetNormalized() * 0.022
				out.y = 0
				add_tube(sinks, a, a + out, 0.0012, 0.0012, 3, PAPER, 0.3)
				add_tube(sinks, a + out, b + out, 0.0012, 0.0012, 3, PAPER, 0.3)
				add_tube(sinks, b + out, b, 0.0012, 0.0012, 3, PAPER, 0.3)
			end
		end,
		-- a plastic bag or wrapper film crumpled into a pale glossy wad
		film = function(sinks, rand)
			add_crumple(
				sinks,
				rand,
				Vec3(0, 0.003, 0),
				math.lerp(rand(), 0.025, 0.06),
				math.lerp(rand(), 0.015, 0.04),
				FILM
			)
		end,
		-- a clear cup crushed on its side
		cup = function(sinks, rand)
			local yaw = rand() * math.pi * 2
			local dir = Vec3(math.cos(yaw), 0, math.sin(yaw))
			add_tube(
				sinks,
				Vec3(0, 0.028, 0) - dir * 0.045,
				Vec3(0, 0.04, 0) + dir * 0.045,
				0.024,
				0.036,
				10,
				CLEAR,
				math.lerp(rand(), 0.35, 0.8)
			)
		end,
		-- a clamshell food box opened flat: two shallow trays hinged together
		clamshell = function(sinks, rand)
			-- two open trays hinged at the middle: a floor, sloped walls and a flat rim around the top
			for _, side in ipairs{-1, 1} do
				local center = Vec3(side * 0.058, 0, 0)

				local function at(x, z, y)
					return center + Vec3(x, y, z)
				end

				local floor = {
					at(-0.04, -0.065, 0.002),
					at(0.04, -0.065, 0.002),
					at(0.04, 0.065, 0.002),
					at(-0.04, 0.065, 0.002),
				}
				local top = {
					at(-0.05, -0.078, 0.028),
					at(0.05, -0.078, 0.028),
					at(0.05, 0.078, 0.028),
					at(-0.05, 0.078, 0.028),
				}
				local rim = {
					at(-0.056, -0.085, 0.028),
					at(0.056, -0.085, 0.028),
					at(0.056, 0.085, 0.028),
					at(-0.056, 0.085, 0.028),
				}
				local inside = center + Vec3(0, 0.06, 0)
				add_quad(sinks, floor[1], floor[2], floor[3], floor[4], CLEAR)

				for k = 1, 4 do
					local l = k % 4 + 1
					add_quad(sinks, floor[k], floor[l], top[l], top[k], CLEAR, inside)
					add_quad(sinks, top[k], top[l], rim[l], rim[k], CLEAR)
				end
			end
		end,
	}

	-- a crumpled sheet wadded into a lump: a squashed ellipsoid with an irregular outline (a few broad lobes), pushed in and
	-- out along many crossing creases with sharp crests, and for a bag folds fanning out from where it is gathered (+x)
	local function add_wad(sinks, rand, size, height, color, folds, sharpness, gathered)
		local rows, columns = gathered and 28 or 20, gathered and 48 or 36
		local lobes, creases = {}, {}

		local function direction()
			local theta, phi = rand() * math.pi * 2, math.acos(rand() * 2 - 1)
			return Vec3(math.sin(phi) * math.cos(theta), math.cos(phi), math.sin(phi) * math.sin(theta))
		end

		for i = 1, 4 do
			lobes[i] = {
				dir = direction(),
				phase = rand() * math.pi * 2,
				depth = math.lerp(rand(), 0.08, 0.2),
			}
		end

		for i = 1, folds do
			creases[i] = {
				dir = direction(),
				frequency = math.lerp(rand(), 6, 18),
				phase = rand() * math.pi * 2,
				depth = math.lerp(rand(), 0.05, 0.11) / math.sqrt(i * 0.5 + 0.5),
			}
		end

		-- crumpled film breaks along straight fold lines: zigzags across the wad in random directions, sharp at each
		-- crest and valley, the finer ones shallower
		local zigzags = {}

		if gathered then
			for i = 1, 7 do
				zigzags[i] = {
					dir = direction(),
					frequency = math.lerp(rand(), 1.2, 2.5) * (1 + i * 0.25),
					phase = rand(),
					depth = math.lerp(rand(), 0.03, 0.06) / (0.6 + i * 0.4),
				}
			end
		end

		local fan = rand() * math.pi * 2
		local grid = {}

		for r = 0, rows do
			grid[r] = {}
			local lat = (r / rows - 0.5) * math.pi

			for c = 0, columns do
				local lon = (c % columns) / columns * math.pi * 2
				-- the poles of the grid lie along x, where the bag is gathered and its bottom, and are kept smooth so the
				-- triangles meeting there do not fan into a star
				local d = Vec3(math.sin(lat), math.cos(lat) * math.cos(lon), math.cos(lat) * math.sin(lon))
				local push = 0

				for _, lobe in ipairs(lobes) do
					push = push + math.cos(d:GetDot(lobe.dir) * 2.2 + lobe.phase) * lobe.depth
				end

				for _, crease in ipairs(creases) do
					local wave = 1 - math.abs(math.sin(d:GetDot(crease.dir) * crease.frequency + crease.phase))
					push = push + (wave ^ sharpness - 0.35) * crease.depth
				end

				for _, zigzag in ipairs(zigzags) do
					local x = d:GetDot(zigzag.dir) * zigzag.frequency + zigzag.phase
					push = push + (math.abs(x - math.floor(x) - 0.5) * 4 - 1) * zigzag.depth
				end

				if gathered then
					-- folds run from the gathered end around the wad, deepest close to it
					local around = math.atan2(d.y, d.z)
					local wave = 1 - math.abs(math.sin(around * 6 + fan + d.x * 3))
					push = push + (wave ^ 2 - 0.4) * 0.12 * ((d.x + 1) * 0.5) ^ 2
				end

				local p = d * (1 + push * math.min(math.cos(lat) * 2.5, 1))
				grid[r][c] = Vec3(p.x * size, math.max(p.y * height + height * 0.85, 0.002), p.z * size * 0.75)
			end
		end

		for r = 0, rows - 1 do
			for c = 0, columns - 1 do
				add_quad(
					sinks,
					grid[r][c],
					grid[r][c + 1],
					grid[r + 1][c + 1],
					grid[r + 1][c],
					color,
					Vec3(0, height, 0)
				)
			end
		end
	end

	-- a thin carrier bag balled up loosely, its two handles lying flat on the ground off one end
	BUILDERS.bag = function(sinks, rand)
		local color = BAG + math.floor(rand() * 8)
		local size = math.lerp(rand(), 0.11, 0.16)
		local height = size * math.lerp(rand(), 0.5, 0.75)
		-- how high the gathered end sits, where the handles leave it
		local height_of_end = height * 0.9
		add_wad(sinks, rand, size, height, color, 8, 4, true)

		-- the handles: two loops of film gathered into strips, each leaving the gathered end and coming back to it, one
		-- lifted and arching, the other fallen flat
		for side = -1, 1, 2 do
			local from = Vec3(size * 0.85, height_of_end, side * size * 0.04)
			local to = Vec3(size * 0.75, height_of_end * 0.7, side * size * math.lerp(rand(), 0.4, 0.6))
			local reach = size * math.lerp(rand(), 0.5, 0.8)
			local lift = side > 0 and size * math.lerp(rand(), 0.2, 0.45) or size * 0.02
			local lean = side * size * math.lerp(rand(), 0.05, 0.25)
			local previous = from

			for i = 1, 12 do
				local t = i / 12
				local arc = math.sin(t * math.pi)
				local point = from + (to - from) * t + Vec3(arc * reach, arc * lift, arc * lean)
				point.y = math.max(point.y, 0.003)
				add_tube(sinks, previous, point, 0.006, 0.006, 5, color, 0.45)
				previous = point
			end
		end
	end
	-- a used paper tissue: a small soft wad with many fine folds
	BUILDERS.tissue = function(sinks, rand)
		local size = math.lerp(rand(), 0.025, 0.045)
		add_wad(sinks, rand, size, size * 0.6, TISSUE + math.floor(rand() * 4), 14, 1.5)
	end

	-- a piece of street litter: carton, butts, mask, film, cup, clamshell, bag or tissue
	function scatter_litter_mesh.BuildTrash(options)
		local sinks = {
			trash = {polygon = Polygon3D.New(), indices = {}, count = 0},
			clear = {polygon = Polygon3D.New(), indices = {}, count = 0},
			bag = {polygon = Polygon3D.New(), indices = {}, count = 0},
			soft = {polygon = Polygon3D.New(), indices = {}, count = 0},
		}
		BUILDERS[options.kind](sinks, random(options.seed))
		local parts = {}

		for kind, sink in pairs(sinks) do
			if sink.count > 0 then
				parts[#parts + 1] = finish(sink.polygon, sink.indices, kind)[1]
			end
		end

		return parts
	end
end

return scatter_litter_mesh
