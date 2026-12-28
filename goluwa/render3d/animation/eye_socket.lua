-- closes the gap between the eyelids of a face and its eyeballs, which otherwise shows into the head from the side: a
-- strip of flesh from the edge of the lids down to the eyeball that goes along with the lids
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Material = import("goluwa/render3d/material/material.lua")
local face = import("goluwa/render3d/animation/face.lua")
local add, dot, normalize = face.Add, face.Dot, face.Normalize
local eye_socket = {}
-- rows from the edge of the lid to the eyeball, and columns between two vertices of the edge
local ROWS = 4 -- as many as TINT has steps
local STEPS = 4
-- how deep below the surface of the eyeball it ends, in radii of it
local SINK = 0.03
-- what is left of the color of the skin at the edge of the lid from there to the eyeball: it gets redder and is shaded
-- by the lid
local TINT = {
	{1, 0.94, 0.92},
	{0.85, 0.66, 0.62},
	{0.5, 0.3, 0.27},
	{0.2, 0.09, 0.08},
	{0.08, 0.03, 0.03},
}
-- how much of it is left below the upper lid, which keeps the light out
local UPPER_SHADE = 0.62
local built = table.weak("k")
local materials = table.weak("k")

-- it has the color of the face it belongs to, whose texture may still be loading or change with a skin
function eye_socket.GetMaterial(face_material)
	local texture = face_material:GetAlbedoTexture()

	if not texture then return end

	local material = materials[texture]

	if not material then
		material = Material.New{
			AlbedoTexture = texture,
			ColorMultiplier = face_material:GetColorMultiplier(),
			VertexTint = true,
			RoughnessMultiplier = 0.5,
			MetallicMultiplier = 0,
			-- it is wet, but what it would reflect is the lids and the eyeball: with more it takes on the light of the sky
			SpecularMultiplier = 0.15,
			DoubleSided = true,
		}
		material:SetName("eye_socket")
		materials[texture] = material
	end

	return material
end

-- where the edge between two places of the face is on its texture: a place on a seam is on more than one part of it
local function get_uvs(vertices, a, b)
	local best, best_a, best_b = math.huge

	for _, i in ipairs(a.vertices) do
		for _, j in ipairs(b.vertices) do
			local from, to = vertices[i].uv, vertices[j].uv
			local distance = (from[0] - to[0]) ^ 2 + (from[1] - to[1]) ^ 2

			if distance < best then best, best_a, best_b = distance, from, to end
		end
	end

	return best_a, best_b
end

local function build(found)
	local mesh = MeshBuilder.New()
	local held = {}
	local vertices = found.geometry.vertices

	for _, eye in ipairs(found.eyes) do
		local middle, radius, out = eye.position, eye.radius, eye.out
		local deep = radius * (1 - SINK)
		local columns = {}

		local function get_row(root, t)
			local way = add(root, middle, -1)
			local distance = math.sqrt(dot(way, way))
			local wanted = distance + (math.min(deep, distance - radius * 0.01) - distance) * t
			return add(middle, way, wanted / distance)
		end

		local function add_column(a, b, uv_a, uv_b, share, root, bend)
			-- it faces the middle of the opening and what looks into it
			local way = normalize(add(root, middle, -1))
			local n = normalize(add(out, way, 0.3 - dot(out, way)))
			local upper = 0.5 + 0.5 * math.max(-1, math.min(1, dot(way, eye.up) * 4))
			local shade = 1 + (UPPER_SHADE - 1) * upper
			local u, v = uv_a[0] + (uv_b[0] - uv_a[0]) * share, uv_a[1] + (uv_b[1] - uv_a[1]) * share
			local column = {}

			for j = 0, ROWS do
				local t = j / ROWS
				-- the edge of the lid is straight from vertex to vertex, what lies on the eyeball is round
				local from = add(root, bend, t)
				local p = get_row(from, t)
				local tint = TINT[j + 1]
				-- the edge itself is as bright as the skin next to it
				local light = 1 + (shade - 1) * math.min(t * 2, 1)
				mesh:SetColor(tint[1] * light, tint[2] * light, tint[3] * light)
				column[j] = mesh:Vertex(p[1], p[2], p[3], n[1], n[2], n[3], u, v)
				held[#held + 1] = {
					{a.vertices[1], 1 - share},
					{b.vertices[1], share},
					Move = function(delta)
						return add(get_row(add(from, delta, 1), t), p, -1), {0, 0, 0}
					end,
				}
			end

			columns[#columns + 1] = column
		end

		local ring = eye.ring

		for i, a in ipairs(ring) do
			local before, b, after = ring[(i - 2) % #ring + 1], ring[i % #ring + 1], ring[(i + 1) % #ring + 1]
			local uv_a, uv_b = get_uvs(vertices, a, b)

			for step = 0, STEPS - 1 do
				local f = step / STEPS
				local root, bend = {}, {}

				for c = 1, 3 do
					local p0, p1, p2, p3 = before.position[c], a.position[c], b.position[c], after.position[c]
					root[c] = p1 + (p2 - p1) * f
					bend[c] = 0.5 * (
							2 * p1 + (
								p2 - p0
							) * f + (
								2 * p0 - 5 * p1 + 4 * p2 - p3
							) * f * f + (
								3 * p1 - p0 - 3 * p2 + p3
							) * f * f * f
						) - root[c]
				end

				add_column(a, b, uv_a, uv_b, f, root, bend)
			end
		end

		for i, a in ipairs(columns) do
			local b = columns[i % #columns + 1]

			for j = 0, ROWS - 1 do
				mesh:OrientedTriangle(a[j], b[j], b[j + 1], out[1], out[2], out[3])
				mesh:OrientedTriangle(a[j], b[j + 1], a[j + 1], out[1], out[2], out[3])
			end
		end
	end

	return face.BuildPolygon("eye_socket", mesh, found.skin, held)
end

-- the mesh for a visual with this skeleton and the primitive of its face, nil when it has no eyelids
function eye_socket.Get(visual, skeleton)
	local found = face.Find(visual, skeleton)

	if not found or found.is_closed then return end

	for _, primitive in ipairs(visual.ModelPrimitives) do
		local polygon = primitive:IsValid() and primitive:GetPolygon3D()

		-- the meshes of a model can share a skin
		if
			polygon and
			polygon.Skin == found.skin and
			polygon:GetMaterialSlot() == found.slot
		then
			built[skeleton] = built[skeleton] or build(found)
			return built[skeleton], primitive
		end
	end
end

return eye_socket
