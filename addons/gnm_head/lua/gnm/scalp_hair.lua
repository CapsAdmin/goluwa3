local ffi = require("ffi")
local Color = import("goluwa/structs/color.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local guides = import("goluwa/render3d/strands/guides.lua")
local hair = import("lua/gnm/hair/library.lua")
local colors = import("lua/hair/colors.lua")
local groom = import("lua/gnm/hair/scalp_groom.lua")
local min, max, sqrt = math.min, math.max, math.sqrt
-- the hair on the head of a person (face.lua) as single hairs (render3d/strands), with cards along its locks that cast its shadow. It is where the
-- model has it, from the joint of the head
local scalp_hair = {}
scalp_hair.Styles, scalp_hair.Names = {}, {}

for i, style in ipairs(import("lua/gnm/hair/styles.lua")) do
	scalp_hair.Styles[style.name], scalp_hair.Names[i] = style, style.name
end

-- there are at most so many cards, and so many chains that long hair moves with
local CARDS, CHAINS, CHAIN_POINTS = 1600, 150, 12
-- how much deeper than the hairs the cards are, and how much of its length is lighter
local DEEPER = 0.0012
-- the skull for what swings around it, from the middle of the groom
local SKULL = 0.07
hair.AddMaterial(
	"locks",
	{
		textures = {
			albedo = {"gnm_hair_strands", {}},
			normal = {"gnm_hair_strands", {}},
			roughness = {"gnm_hair_strands", {}},
		},
		material = {
			MetallicMultiplier = 0,
			-- with more of it brown hair is gray in front of a large lamp
			SpecularMultiplier = 0.2,
			AlphaTest = true,
			AlphaCoverage = true,
			DoubleSided = true,
			BentNormals = true,
			LightOpacity = 0.6,
			VertexTint = true,
			Strand = 1,
			StrandScatter = 1,
			DiffuseTransmission = 0.6,
			TransmissionScattering = 0.5,
			TransmissionColor = Color(1, 1, 1, 1),
		},
	}
)

function scalp_hair.GetMaterial(build)
	return hair.GetMaterial(colors.GetMaterial("locks", build))
end

-- tells the vertices of the skin how much of it is dark from the hair, in the blue that the skin has no use for (skin_layers.lua). corners has
-- the points that they are at
function scalp_hair.PaintSkin(name, model, vertices, count, corners)
	local style = scalp_hair.Styles[name]

	for i = 0, count - 1 do
		vertices[i].vertex_color[2] = 1 - groom.GetCover(style, model, corners[i])
	end
end

-- makes a capsule smaller until no guide that moves is in it. x, y, z is where the guides are
local function fit(own, capsule, x, y, z)
	local ax, ay, az = capsule[1] - x, capsule[2] - y, capsule[3] - z
	local dx, dy, dz = capsule[4] - capsule[1], capsule[5] - capsule[2], capsule[6] - capsule[3]
	local size = max(dx * dx + dy * dy + dz * dz, 1e-12)
	local too_much = 0

	for i = 0, #own.inv_mass - 1 do
		if own.inv_mass[i + 1] > 0 then
			local px, py, pz = own.rest[i * 3 + 1] - ax, own.rest[i * 3 + 2] - ay, own.rest[i * 3 + 3] - az
			local t = min(max((px * dx + py * dy + pz * dz) / size, 0), 1)
			local far = sqrt((px - dx * t) ^ 2 + (py - dy * t) ^ 2 + (pz - dz * t) ^ 2)
			too_much = max(too_much, capsule[7] + (capsule[8] - capsule[7]) * t + 0.002 - far)
		end
	end

	capsule[7], capsule[8] = max(capsule[7] - too_much, 0), max(capsule[8] - too_much, 0)
end

local function no_pause() end

-- pause is called now and then, for a coroutine that does it bit by bit. origin is where the joint of the head is in the model, get_in_bone(name, x, y, z)
-- returns the bone that goes along with that one and where a place in the model is in its space, surfaces are those that it lies on besides the skin (hair/distance.lua). Returns the mesh
function scalp_hair.Build(face, name, origin, get_in_bone, surfaces, pause)
	pause = pause or no_pause
	local style, model = scalp_hair.Styles[name], face.model
	local scale = model.Scale
	-- the face can change in the meantime
	local points, normals = ffi.new("float[?]", model.point_count * 3),
	ffi.new("float[?]", model.point_count * 3)
	ffi.copy(points, face.points, ffi.sizeof(points))
	ffi.copy(normals, face.normals, ffi.sizeof(normals))
	local list = {
		{
			points = points,
			normals = normals,
			triangles = model.triangles,
			count = model.index_count,
		},
	}

	for _, surface in ipairs(surfaces or {}) do
		list[#list + 1] = surface
	end

	if style.hem and not model.body then
		list[#list + 1] = groom.GetSkirt(model, points, normals)
	end

	local made = groom.Grow(style, model, points, normals, list, 7, pause)
	local places, K = made.places, made.points

	local function get_place(i, k)
		local o = (i * K + k) * 3
		return places[o + 2] * scale - origin[1],
		places[o + 1] * scale - origin[2],
		-places[o] * scale - origin[3]
	end

	local middle = {
		made.middle[3] * scale - origin[1],
		made.middle[2] * scale - origin[2],
		-made.middle[1] * scale - origin[3],
	}
	local own, chains, chain_lengths

	if style.moves then
		local radius = SKULL * scale
		own = guides.New(
			{
				{
					middle[1] - 0.02,
					middle[2],
					middle[3],
					middle[1] + 0.015,
					middle[2],
					middle[3],
					radius,
					radius,
				},
			},
			style.moves.damping
		)
		local lines, numbers = {}, {}

		for i = 0, made.locks - 1 do
			if made.widths[i] > 0 and made.lengths[i] > 0.12 then
				local line = {}

				for k = 0, K - 1 do
					line[k + 1] = {get_place(i, k)}
				end

				lines[#lines + 1], numbers[#numbers + 1] = line, i
			end
		end

		local of = own:AddLines(
			lines,
			CHAINS,
			CHAIN_POINTS,
			{
				stiffness = style.moves.stiffness,
				is_held = function(x, y, z)
					return made.get_height(-(z + origin[3]) / scale, (y + origin[2]) / scale, (x + origin[1]) / scale) < style.volume * 1.2 and
						y > middle[2] - 0.05
				end,
			}
		)
		chains, chain_lengths = {}, {}
		-- as much smaller that no guide is in it at rest
		own.body = {}
		fit(own, own.capsules[1], 0, 0, 0)

		for _, info in ipairs(made.body) do
			local a, b = info[1], info[2]
			local capsule = {
				a[3] * scale,
				a[2] * scale,
				-a[1] * scale,
				b[3] * scale,
				b[2] * scale,
				-b[1] * scale,
				a[4] * scale,
				b[4] * scale,
			}
			fit(own, capsule, origin[1], origin[2], origin[3])
			local bone, ax, ay, az = get_in_bone(info.bone, capsule[1], capsule[2], capsule[3])
			local _, bx, by, bz = get_in_bone(info.bone, capsule[4], capsule[5], capsule[6])
			table.insert(own.body, {bone, ax, ay, az, bx, by, bz, capsule[7], capsule[8]})
		end

		for index, i in ipairs(numbers) do
			chains[i] = of[index]
		end

		for index, chain in ipairs(own.chains) do
			local first, total = chain[1], 0

			for i = first, first + chain[2] - 2 do
				local o, d = i * 3, 0

				for k = 1, 3 do
					d = d + (own.rest[o + 3 + k] - own.rest[o + k]) ^ 2
				end

				total = total + sqrt(d)
			end

			chain_lengths[index] = total / scale
		end
	end

	local hairs = strands.New{
		Color = {0.86, 0.8, 0.72},
		ColorTip = {1, 0.97, 0.92},
		Roughness = 0.38,
		IsFree = true,
		Guides = own,
	}

	local function get_bound(i, k)
		local chain = chains and chains[made.lock_id[i]]

		if not chain then return guides.NONE end

		return own:At(chain, k / (K - 1) * made.lengths[i] / chain_lengths[chain])
	end

	for i = 0, made.count - 1 do
		if i % 128 == 0 then pause() end

		if made.widths[i] > 0 then
			local nx, ny, nz = made.ups[i * 3 + 2], made.ups[i * 3 + 1], -made.ups[i * 3]
			local radius = made.widths[i] * 0.5 * scale

			for k = 0, K - 1 do
				local t = k / (K - 1)
				local x, y, z = get_place(i, k)
				hairs:AddFree(
					x,
					y,
					z,
					nx,
					ny,
					nz,
					1,
					radius * (1 - style.taper * t ^ 2.5),
					t,
					made.tones[i],
					k == K - 1
				)

				if own then hairs:Bind(get_bound(i, k)) end
			end
		end
	end

	pause()
	local asked = 0

	hairs:BakeOpenness(
		function(x, y, z)
			asked = asked + 1

			if asked % 1024 == 0 then pause() end

			return made.get_height(-(z + origin[3]) / scale, (y + origin[2]) / scale, (x + origin[1]) / scale) * scale
		end,
		0.45,
		style.dense
	)

	pause()
	-- the cards
	local mesh = MeshBuilder.New()
	local bound, vertices = {}, 0
	local count = min(made.tufts, CARDS)
	local rows = min(K, 10)
	local wide = sqrt(made.count / count) * (style.hem and 0.0011 or 0.0014) * scale

	for i = 0, count - 1 do
		if made.widths[i] > 0 and made.lengths[i] > 0.004 then
			local cell, before = i % 4
			local ux, uy, uz = made.ups[i * 3 + 2], made.ups[i * 3 + 1], -made.ups[i * 3]

			for row = 0, rows - 1 do
				local t = row / (rows - 1)
				local k = math.floor(t * (K - 1) + 0.5)
				local x, y, z = get_place(i, k)
				local ax, ay, az = get_place(i, max(k - 1, 0))
				local bx, by, bz = get_place(i, min(k + 1, K - 1))
				local tx, ty, tz = bx - ax, by - ay, bz - az
				-- out of the head, and across the lock and that
				local ox, oy, oz = x - middle[1], (y - middle[2]) * 0.4, z - middle[3]
				local l = 1 / sqrt(ox * ox + oy * oy + oz * oz + 1e-12)
				ox, oy, oz = ox * l + ux * 0.5, oy * l + uy * 0.5, oz * l + uz * 0.5
				l = 1 / sqrt(ox * ox + oy * oy + oz * oz + 1e-12)
				ox, oy, oz = ox * l, oy * l, oz * l
				local cx, cy, cz = ty * oz - tz * oy, tz * ox - tx * oz, tx * oy - ty * ox
				l = sqrt(cx * cx + cy * cy + cz * cz)

				if l < 1e-7 then cx, cy, cz, l = 1, 0, 0, 1 end

				local half = wide * 0.5 * (1 - 0.5 * t) / l
				local shade = 0.6 + 0.4 * t
				local ids = {}
				mesh:SetColor(shade, shade, shade)

				for side = 0, 1 do
					local s = (side * 2 - 1) * half
					ids[side] = mesh:Vertex(
						x + cx * s - ox * DEEPER,
						y + cy * s - oy * DEEPER,
						z + cz * s - oz * DEEPER,
						ox,
						oy,
						oz,
						(cell + 0.1 + 0.8 * side) / 8,
						0.25 + 0.65 * t
					)

					if own then bound[ids[side]] = get_bound(i, k) end

					vertices = max(vertices, ids[side] + 1)
				end

				if before then mesh:Quad(before[0], before[1], ids[1], ids[0]) end

				before = ids
			end
		end
	end

	if own then own:SetCards(bound, vertices) end

	local polygon = mesh:Build{static = true}
	polygon:SetKeepDetail(true)
	polygon.Strands = hairs
	return polygon
end

return scalp_hair
