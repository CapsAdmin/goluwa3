local ffi = require("ffi")
local iso = import("goluwa/render3d/model/iso_surface.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local skin = import("lua/body/skin.lua")
local wrinkles = import("lua/body/wrinkles.lua")
local weld = import("lua/body/weld.lua")
local shape = import("lua/body/shape.lua")
local lua_compute = import("goluwa/render/lua_compute.lua")
local max, min, sqrt = math.max, math.min, math.sqrt
-- meshes the pieces of what a body wears, and binds them to the bones
local body_mesh = {}
-- how far from a seam the texture blend ends, the SeamWidth of a material is a share of that
local SEAM_REACH = 0.03
-- where the inside of a cloth ends it goes this much deeper little by little, or it would come out where a pose folds the cloth
local INNER_FADE, INNER_DEPTH = 0.03, 0.008

-- the same box on both sides
function body_mesh.Sides(min, max)
	return {{min, max}, {{min[1], min[2], -max[3]}, {max[1], max[2], -min[3]}}}
end

-- cloth that ends at open edges gets a thickness: another side further in, and a round edge between the two. is_seen(x, y, z)
-- is how far a place is from where the inside can not be seen anymore, it is only made where that is more than 0
local function thicken(mesh, thickness, is_seen)
	local count, index_count = mesh:GetVertexCount(), mesh:GetIndexCount()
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
		return made
	end

	local seen, share = ffi.new("bool[?]", count), ffi.new("double[?]", count)

	for i = 0, count - 1 do
		local reach = is_seen(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2])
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
end

-- options: material, cell (how fine it is), field (the distance), bounds (boxes), smoothing (of the weights), tile (meters of
-- a texture), chart and uv (how the texture lies, see iso_surface), follow (see skin.Bind), seam (how far a place is from a
-- line the corners should lie on), wrinkles (what presses the cloth together, see wrinkles.lua), keep and skip (what can
-- be seen, a piece can end up empty), rim and uncut (see iso_surface). With layers it is several surfaces that are open, each
-- with its own field, rim, uncut, bounds and turn (the side it is on), thickness is that of all of them, for is_seen see
-- thicken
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
					chart = options.chart,
					uv = options.uv,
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

	local turns

	if options.layers then
		turns = {}

		for _, layer in ipairs(options.layers) do
			local sheet = MeshBuilder.New()
			build(sheet, layer, true)
			thicken(sheet, options.thickness, options.is_seen)
			local first = mesh:Append(sheet)

			if layer.turn then
				turns[#turns + 1] = {first, sheet:GetVertexCount(), layer.turn}
			end
		end
	else
		build(mesh, options)
	end

	return {
		mesh = mesh,
		give = wrinkles.Apply(mesh, options.wrinkles),
		material = options.material,
		smoothing = options.smoothing or 4,
		follow = options.follow,
		turns = turns,
	}
end

-- how fine the model is further away, and from how many times its radius
local LEVELS = {
	{detail = 1, distance = 0},
	{detail = 0.5, distance = 5},
	{detail = 0.3, distance = 13},
}
local ROUGH = {{detail = 0.35, distance = 0}}

-- puts the pieces of one material into one mesh, {mesh, skin, material}. What is on top of the rest is one of its own
local function merge(entries)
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
		local found = by_material[key]

		if not found then
			found = {
				material = entry.material,
				stiff = entry.stiff,
				on_top = entry.on_top,
				mesh = MeshBuilder.New(),
				skins = {},
				layers = {},
			}
			by_material[key] = found
			out[#out + 1] = found
		end

		local first = found.mesh:Append(entry.mesh)
		table.insert(found.skins, {first, entry.mesh:GetVertexCount(), entry.skin})
		-- from which vertex on it is of which layer, and of which piece of that
		table.insert(found.layers, {first, entry.layer, entry.piece})
	end

	for _, found in ipairs(out) do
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

		found.skin = {
			BoneIndices = indices,
			BoneWeights = weights,
			Flexes = {},
			Give = give,
			Hold = hold,
		}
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
				entry.skin = entry.skin or
					skin.Bind(entry, math.ceil(entry.smoothing * info.detail), extra, body)
				entries[#entries + 1] = entry
			end
		end

		for _, entry in ipairs(merge(entries)) do
			local polygon = entry.mesh:Build{
				static = true,
				name = name,
				lod_level = level - 1,
				lod_distance = info.distance,
				tangents_by_area = true,
			}
			polygon.Skin = entry.skin
			parts[#parts + 1] = {
				mesh = polygon,
				material = get_material(entry.material),
				stiff = entry.stiff,
				on_top = entry.on_top,
				layers = entry.layers,
			}
		end
	end

	return parts
end

return body_mesh
