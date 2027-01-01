local ffi = require("ffi")
local iso = import("goluwa/render3d/model/iso_surface.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local skin = import("lua/body/skin.lua")
local wrinkles = import("lua/body/wrinkles.lua")
local weld = import("lua/body/weld.lua")
local shape = import("lua/body/shape.lua")
local levels = import("lua/body/levels.lua")
local lua_compute = import("goluwa/render/lua_compute.lua")
local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt
-- meshes the pieces of what a body wears, and binds them to the bones
local body_mesh = {}
-- how far from a seam the texture blend ends, the SeamWidth of a material is a share of that
local SEAM_REACH = 0.03
-- the most points of cloth that can be simulated together (solver.MAX_PARTICLES)
local SHEET_POINTS = 2048
body_mesh.SeamReach = SEAM_REACH
-- where the inside of a cloth ends it goes this much deeper little by little, or it would come out where a pose folds the cloth
local INNER_FADE, INNER_DEPTH = 0.03, 0.008

-- the same box on both sides
function body_mesh.Sides(min, max)
	return {{min, max}, {{min[1], min[2], -max[3]}, {max[1], max[2], -min[3]}}}
end

-- cloth that ends at open edges gets a thickness: another side further in, and a round edge between the two. is_seen(x, y, z, vertex)
-- is how far a place is from where the inside can not be seen anymore, it is only made where that is more than 0
local function thicken(mesh, thickness, is_seen)
	local count, index_count = mesh:GetVertexCount(), mesh:GetIndexCount()
	-- which vertex each one that is added is behind
	local made_of = {}
	local positions = ffi.new("double[?]", count * 3)

	for i = 0, count - 1 do
		positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2] = mesh:GetPosition(i)
	end

	-- it is laid out in panels, whose vertices are not shared
	local same = weld(positions, count, 1e-6)
	local triangles = ffi.new("uint32_t[?]", index_count)
	ffi.copy(triangles, mesh.indices, index_count * 4)
	local sides = {}

	for first = 0, index_count - 1, 3 do
		for k = 0, 2 do
			sides[same[triangles[first + k]] * count + same[triangles[first + (k + 1) % 3]]] = true
		end
	end

	-- the sides that only one triangle has, and which way it is out of the cloth there, for each end of them
	local edges, out = {}, ffi.new("double[?]", count * 3)

	for first = 0, index_count - 1, 3 do
		for k = 0, 2 do
			local a, b, c = triangles[first + k], triangles[first + (k + 1) % 3], triangles[first + (k + 2) % 3]

			if not sides[same[b] * count + same[a]] then
				local ax, ay, az = positions[a * 3], positions[a * 3 + 1], positions[a * 3 + 2]
				local bx, by, bz = positions[b * 3] - ax, positions[b * 3 + 1] - ay, positions[b * 3 + 2] - az
				local cx, cy, cz = positions[c * 3] - ax, positions[c * 3 + 1] - ay, positions[c * 3 + 2] - az
				local along = (cx * bx + cy * by + cz * bz) / max(bx * bx + by * by + bz * bz, 1e-18)
				local x, y, z = bx * along - cx, by * along - cy, bz * along - cz
				local share = sqrt(bx * bx + by * by + bz * bz) / max(sqrt(x * x + y * y + z * z), 1e-9)
				edges[#edges + 1] = {a, b}

				for _, i in ipairs{same[a] * 3, same[b] * 3} do
					out[i], out[i + 1], out[i + 2] = out[i] + x * share, out[i + 1] + y * share, out[i + 2] + z * share
				end
			end
		end
	end

	local function add(i, further, deeper, nx, ny, nz)
		local vertex, o = mesh.vertices[i], same[i] * 3
		local n, uv, blend = vertex.normal, vertex.uv, vertex.texture_blend
		local ex, ey, ez = out[o], out[o + 1], out[o + 2]
		local length = max(sqrt(ex * ex + ey * ey + ez * ez), 1e-12)
		ex, ey, ez = ex / length, ey / length, ez / length

		-- the edge itself faces that way
		if not nx then nx, ny, nz = ex, ey, ez end

		local made = mesh:Vertex(
			positions[i * 3] + ex * further - n[0] * deeper,
			positions[i * 3 + 1] + ey * further - n[1] * deeper,
			positions[i * 3 + 2] + ez * further - n[2] * deeper,
			nx,
			ny,
			nz,
			uv[0] + further * 9,
			uv[1] + deeper * 9
		)
		mesh:SetVertexTextureBlend(made, blend)
		made_of[made] = i
		return made
	end

	local seen, share = ffi.new("bool[?]", count), ffi.new("double[?]", count)

	for i = 0, count - 1 do
		local reach = is_seen(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2], i)
		seen[i], share[i] = reach > 0, min(reach / INNER_FADE, 1)
	end

	local inner, middle = {}, {}

	local function get_inner(i)
		if not inner[i] then
			local n = mesh.vertices[i].normal
			inner[i] = add(i, 0, thickness + INNER_DEPTH * (1 - share[i]), -n[0], -n[1], -n[2])
		end

		return inner[i]
	end

	local function get_middle(i)
		middle[i] = middle[i] or add(i, thickness * 0.35, thickness * 0.5)
		return middle[i]
	end

	-- the builder turns triangles around
	local function triangle(a, b, c)
		mesh:Triangle(a, c, b)
	end

	for first = 0, index_count - 1, 3 do
		local a, b, c = triangles[first], triangles[first + 1], triangles[first + 2]

		if seen[a] and seen[b] and seen[c] then
			triangle(get_inner(a), get_inner(c), get_inner(b))
		end
	end

	for _, edge in ipairs(edges) do
		local a, b = edge[1], edge[2]

		if seen[a] and seen[b] then
			local ma, mb, ia, ib = get_middle(a), get_middle(b), get_inner(a), get_inner(b)
			triangle(b, a, ma)
			triangle(b, ma, mb)
			triangle(mb, ma, ia)
			triangle(mb, ia, ib)
		end
	end

	return made_of
end

-- options: material, cell (how fine it is), field (the distance), bounds (boxes), smoothing (of the weights), tile (meters of
-- a texture), follow (see skin.Bind), seam (how far a place is from a line the corners should lie on), keep and skip (what can
-- be seen, a piece can end up empty), rim and uncut (see iso_surface). With layers it is several surfaces that are open, each
-- with its own field, rim, uncut and bounds, thickness is that of all of them, for is_seen see thicken
function body_mesh.Piece(options)
	local mesh = MeshBuilder.New()
	-- without a gpu it is worked out here, which takes longer
	local batch = lua_compute.IsAvailable() and lua_compute.Batch or nil

	local function build(mesh, layer, open)
		for _, box in ipairs(layer.bounds) do
			iso.Build(
				mesh,
				layer.field,
				box[1],
				box[2],
				options.cell,
				{
					lipschitz = 1.7,
					batch = batch,
					tile = options.tile,
					line = options.seam,
					line_reach = SEAM_REACH,
					rim = layer.rim,
					uncut = layer.uncut,
					open = open,
					skip = options.skip,
					may_be_empty = options.keep ~= nil,
					keep = options.keep,
				}
			)
		end
	end

	if options.layers then
		for _, layer in ipairs(options.layers) do
			local sheet = MeshBuilder.New()
			build(sheet, layer, true)
			thicken(sheet, options.thickness, options.is_seen)
			mesh:Append(sheet)
		end
	else
		build(mesh, options)
	end

	return {
		mesh = mesh,
		give = wrinkles.Apply(mesh),
		material = options.material,
		smoothing = options.smoothing or 4,
		follow = options.follow,
	}
end

-- a piece of cloth that is only one side of it so far. its folds are in its shape, so
-- there are none from the wrinkle map on it. options: material, smoothing, follow, thickness is_seen (see thicken),
-- and moving, what of it moves when it is worn: {id, count, triangles, behind (four numbers for each point), anchors (the vertex that
-- is each point), points and shares (three points for each vertex)}
function body_mesh.Sheet(mesh, options)
	local give = wrinkles.Flatten(mesh)
	local count = mesh:GetVertexCount()
	local made_of = thicken(mesh, options.thickness, options.is_seen)
	local moving = options.moving

	if moving then
		local size = mesh:GetVertexCount()
		-- three points and how much of all that a vertex moves, then how much of each point
		local vertices = ffi.new("uint16_t[?]", size * 8)

		for i = 0, size - 1 do
			local from = made_of[i] or i

			for k = 0, 2 do
				vertices[i * 8 + k] = moving.points[from * 3 + k]
				vertices[i * 8 + 4 + k] = floor(moving.shares[from * 3 + k] * 65535 + 0.5)
			end

			vertices[i * 8 + 3] = moving.moves and floor(moving.moves[from] * 65535 + 0.5) or 65535
		end

		moving.vertices = vertices
	end

	local all = ffi.new("float[?]", mesh:GetVertexCount())
	ffi.copy(all, give, count * 4)
	return {
		mesh = mesh,
		give = all,
		material = options.material,
		smoothing = options.smoothing,
		follow = options.follow,
		moving = moving,
	}
end

-- the sheets that move of all that is in one mesh, as one, see worn_sheet.lua. skins is {first vertex, count, skin, moving}
local function merge_sheets(skins, count)
	local points, corners, id, damping, bend = 0, 0

	for _, piece in ipairs(skins) do
		local moving = piece[4]

		if moving then
			id, damping, bend = id or moving.id, damping or moving.damping, bend or moving.bend
			points, corners = points + moving.count, corners + ffi.sizeof(moving.triangles) / 2
		end
	end

	if points == 0 or points > SHEET_POINTS then return end

	local out = {
		Id = id,
		Count = points,
		Damping = damping,
		Bend = bend,
		Vertices = ffi.new("uint16_t[?]", count * 8),
		Triangles = ffi.new("uint16_t[?]", corners),
		Anchors = ffi.new("uint32_t[?]", points),
		Behind = ffi.new("float[?]", points * 4),
	}
	points, corners = 0, 0

	for _, piece in ipairs(skins) do
		local first, size, moving = piece[1], piece[2], piece[4]

		if moving then
			for i = 0, size - 1 do
				for k = 0, 7 do
					out.Vertices[(first + i) * 8 + k] = moving.vertices[i * 8 + k] + (k < 3 and points or 0)
				end
			end

			for i = 0, ffi.sizeof(moving.triangles) / 2 - 1 do
				out.Triangles[corners + i] = moving.triangles[i] + points
			end

			for i = 0, moving.count - 1 do
				out.Anchors[points + i] = first + moving.anchors[i]

				for k = 0, 3 do
					out.Behind[(points + i) * 4 + k] = moving.behind[i * 4 + k] * (k == 3 and shape.Scale or 1)
				end
			end

			points, corners = points + moving.count, corners + ffi.sizeof(moving.triangles) / 2
		end
	end

	return out
end

-- how far before and behind the joint of the toes a shoe bends
local BEND = 0.03

-- shoes go with the feet and the toes only, also where the leg is close
local function get_shoe_follow(body)
	local sides = {}

	for _, bone in ipairs(body_skeleton.GetModelBones(body.Name)) do
		local side = bone[1]:match("([LR])_Toe0$")

		if side then
			sides[bone[5] > 0 and 1 or -1] = {foot = side .. "_Foot", toes = side .. "_Toe0", x = bone[3] / shape.Scale}
		end
	end

	return function(_, add, x, _, z)
		local side = sides[z > 0 and 1 or -1]
		local t = math.min(math.max((x - side.x + BEND) / (BEND * 2), 0), 1)
		t = t * t * (3 - 2 * t)
		add(side.foot, 1 - t)

		if t > 0 then add(side.toes, t) end
	end
end

-- how fine the model is further away, and from how many times its radius
local LEVELS = {
	{detail = 1, distance = 0},
	{detail = 0.5, distance = levels.Distances[1]},
	{detail = 0.3, distance = levels.Distances[2]},
}
local ROUGH = {{detail = 0.35, distance = 0}}

-- puts a piece into the mesh of its material
local function append(found, entry)
	local first = found.mesh:Append(entry.mesh)
	table.insert(found.skins, {first, entry.mesh:GetVertexCount(), entry.skin, entry.moving})
	-- from which vertex on it is of which layer, and of which piece of that
	table.insert(found.layers, {first, entry.layer, entry.piece})
end

local function get_merged_skin(found)
	local count = found.mesh:GetVertexCount() * 4
	local indices, weights = ffi.new("uint8_t[?]", count), ffi.new("float[?]", count)
	local give, hold = ffi.new("float[?]", count / 4), ffi.new("float[?]", count)

	for _, piece in ipairs(found.skins) do
		local first, size, skinned = piece[1] * 4, piece[2] * 4, piece[3]
		ffi.copy(indices + first, skinned.BoneIndices, size)
		ffi.copy(weights + first, skinned.BoneWeights, size * 4)
		ffi.copy(give + piece[1], skinned.Give, piece[2] * 4)
		ffi.copy(hold + first, skinned.Hold, size * 4)
	end

	return {
		BoneIndices = indices,
		BoneWeights = weights,
		Flexes = {},
		Give = give,
		Hold = hold,
		Sheet = merge_sheets(found.skins, count / 4),
	}
end

local function is_same(a, b)
	if #a ~= #b then return false end

	for i, value in ipairs(a) do
		if b[i] ~= value then return false end
	end

	return true
end

-- puts the pieces of one material into one mesh, and returns those as {mesh, material, stiff, on_top, layers}. What is on top of the rest is one
-- of its own. make_mesh(builder) finishes one
local function merge(entries, get_material, make_mesh)
	local out, by_material = {}, {}

	for _, entry in ipairs(entries) do
		local key = entry.material .. (
				entry.stiff and
				" stiff" or
				""
			) .. (
				entry.on_top and
				" on top" or
				""
			)

		if not by_material[key] then
			by_material[key] = {}
			out[#out + 1] = by_material[key]
		end

		table.insert(by_material[key], entry)
	end

	for i, own in ipairs(out) do
		local entry = own[1]
		-- when one garment is changed the pieces of the others are the same ones as before (garments.Build), and so is what they were put
		-- into
		local before = entry.merged

		if not (before and is_same(before.entries, own)) then
			local found = {mesh = MeshBuilder.New(), skins = {}, layers = {}}

			for _, other in ipairs(own) do
				append(found, other)
			end

			local mesh = make_mesh(found.mesh)
			mesh.Skin = get_merged_skin(found)
			entry.merged = {
				entries = own,
				part = {
					mesh = mesh,
					material = get_material(entry.material),
					stiff = entry.stiff,
					on_top = entry.on_top,
					layers = found.layers,
				},
			}
		end

		out[i] = entry.merged.part
	end

	return out
end

-- get_pieces(detail) makes the pieces of a level, body is the one (bodies.lua) that wears it, extra has bones on top of
-- those of the body. Returns one mesh for each material, and for what hangs and is simulated one of its own, which has cloth
-- (scarf.lua) and is the same from everywhere
function body_mesh.Finish(get_pieces, get_material, name, body, extra, is_rough)
	local parts = {skeleton = body_skeleton.New(body.Figure, extra)}

	for level, info in ipairs(is_rough and ROUGH or LEVELS) do
		local entries = {}

		for _, entry in ipairs(get_pieces(info.detail)) do
			if entry.cloth then
				if level == 1 then
					local mesh = entry.mesh

					for i = 0, mesh:GetVertexCount() - 1 do
						local x, y, z = mesh:GetPosition(i)
						mesh:SetPosition(i, x * shape.Scale, y * shape.Scale, z * shape.Scale)
					end

					parts[#parts + 1] = {
						mesh = mesh:Build{static = true, name = name, lod_keep = true, tangents_by_area = true},
						material = get_material(entry.material),
						cloth = entry.cloth,
						layers = {{0, entry.layer, entry.piece}},
					}
				end
			elseif not entry.mesh:IsEmpty() then
				-- the corners are further apart, so the same evening out needs fewer steps
				if entry.stiff then entry.follow = get_shoe_follow(body) end

				entry.skin = entry.skin or
					skin.Bind(entry, math.ceil(entry.smoothing * info.detail), extra, body)
				entries[#entries + 1] = entry
			end
		end

		local merged = merge(entries, get_material, function(builder)
			return builder:Build{
				static = true,
				name = name,
				lod_level = level - 1,
				lod_distance = info.distance,
				tangents_by_area = true,
			}
		end)

		for _, part in ipairs(merged) do
			parts[#parts + 1] = part
		end
	end

	return parts
end

return body_mesh
