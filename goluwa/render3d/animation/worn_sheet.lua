local ffi = require("ffi")
local solver = import("goluwa/render3d/cloth/solver.lua")
-- cloth that lies on a body and is skinned with it, but also folds and swings. A mesh says so with Skin.Sheet: a coarse cloth whose
-- points are some of its vertices (Anchors), so they are where those are on any body. They are posed like the vertices, the solver
-- (cloth/solver.lua) lets them move from there, and the skinning shader moves each vertex as far as the three points around it did.
-- Where nothing presses or pulls on it the cloth is exactly the mesh.
--
-- Skin.Sheet has Count points, Triangles between them, Behind (for each point which way is out of what it lies on, and how far away that
-- is), Vertices (eight numbers of 16 bits for each vertex, see SheetVertices in skinning.lua), an Id, and if it has them Damping and Bend: meshes for further away with the same one
-- go with the points of the finest
local WornSheets = {}
WornSheets.__index = WornSheets
WornSheets.SUBSTEP = 1 / 120
WornSheets.ITERATIONS = 4
-- how much of its speed relative to the body it loses, 1/s. Thin cloth hardly swings on, with less it looks heavy
WornSheets.DAMPING = 20
-- how much of the way back to its shape it goes in a 60th of a second
WornSheets.ATTRACTION = 0.03
-- how much shorter and longer it gets before it folds or pulls
WornSheets.SHORTEST, WornSheets.LONGEST = 0.99, 1
-- for cloth that is as hard to bend as BEND, harder cloth gives way less
WornSheets.BEND_COMPLIANCE, WornSheets.BEND = 1e-2, 5e-6
WornSheets.FRICTION = 0.25
WornSheets.PRESSURE = 0.1
-- how far from its shape it gets out from the body and along it, in units of the model
WornSheets.REACH, WornSheets.SLIDE = 0.05, 0.01
-- how many meters away it starts to move less, and where it is only skinned
WornSheets.FADE_FROM, WornSheets.FADE_TO = 7, 10
local descriptions = setmetatable({}, {__mode = "k"})

-- the edges of a sheet, and across each the two corners that are not on it
local function get_constraints(sheet, rest)
	local out, opposite = {}, {}
	local give = WornSheets.BEND_COMPLIANCE * WornSheets.BEND / (sheet.Bend or WornSheets.BEND)
	local triangles, count = sheet.Triangles, ffi.sizeof(sheet.Triangles) / 2

	local function add(a, b, shortest, longest, compliance)
		local x, y, z = rest[a * 3 + 1] - rest[b * 3 + 1],
		rest[a * 3 + 2] - rest[b * 3 + 2],
		rest[a * 3 + 3] - rest[b * 3 + 3]
		local length = math.sqrt(x * x + y * y + z * z)
		local o = #out
		out[o + 1], out[o + 2], out[o + 3], out[o + 4], out[o + 5] = a, b, length * shortest, length * longest, compliance
	end

	for first = 0, count - 1, 3 do
		for k = 0, 2 do
			local a, b, c = triangles[first + k], triangles[first + (k + 1) % 3], triangles[first + (k + 2) % 3]

			if a ~= b and b ~= c and a ~= c then
				local key = math.min(a, b) * 65536 + math.max(a, b)
				local other = opposite[key]

				if not other then
					opposite[key] = c
					add(a, b, WornSheets.SHORTEST, WornSheets.LONGEST, 0)
				elseif other ~= c then
					add(other, c, 1, 1, give)
				end
			end
		end
	end

	return out
end

-- where its points are and how the bones move them is the same for all who wear the mesh
local function get_description(skin, polygon)
	if descriptions[skin] then return descriptions[skin] end

	local sheet = skin.Sheet
	local count = sheet.Count
	local rest, inv_mass, attraction, triangles = {}, {}, {}, {}
	local places = ffi.new("float[?]", count * 3)
	local bones, weights = ffi.new("uint16_t[?]", count * 4), ffi.new("float[?]", count * 4)

	for i = 0, count - 1 do
		local vertex = sheet.Anchors[i]
		local x, y, z = polygon:GetVertexPosition(vertex + 1)
		rest[i * 3 + 1], rest[i * 3 + 2], rest[i * 3 + 3] = x, y, z
		places[i * 3], places[i * 3 + 1], places[i * 3 + 2] = x, y, z
		inv_mass[i + 1], attraction[i + 1] = 1, WornSheets.ATTRACTION

		for k = 0, 3 do
			bones[i * 4 + k], weights[i * 4 + k] = skin.BoneIndices[vertex * 4 + k], skin.BoneWeights[vertex * 4 + k]
		end
	end

	for i = 0, ffi.sizeof(sheet.Triangles) / 2 - 1 do
		triangles[i + 1] = sheet.Triangles[i]
	end

	local description = {
		count = count,
		places = places,
		bones = bones,
		weights = weights,
		behind = sheet.Behind,
		id = sheet.Id,
		solver = solver.NewDescription{
			particles = count,
			rest = rest,
			inv_mass = inv_mass,
			attraction = attraction,
			triangles = triangles,
			constraints = get_constraints(sheet, rest),
			substep = WornSheets.SUBSTEP,
			iterations = WornSheets.ITERATIONS,
			damping = sheet.Damping or WornSheets.DAMPING,
			pressure = WornSheets.PRESSURE,
			skin = 0.1,
			turbulence = 0.3,
			thickness = 0,
			friction = WornSheets.FRICTION,
			goes_along = true,
			offsets = true,
			reach = WornSheets.REACH,
			slide = WornSheets.SLIDE,
			-- it already hangs
			rest_down = {0, -1, 0},
		},
	}
	descriptions[skin] = description
	return description
end

-- those of the parts of a rig (Rig.New), nil if it has none
function WornSheets.New(parts)
	local list, by_id = {}, {}

	for _, part in ipairs(parts) do
		local sheet = part.skin.Sheet

		if
			sheet and
			part.polygon and
			not by_id[sheet.Id] and
			part.polygon:GetLODLevel() == 0
		then
			local description = get_description(part.skin, part.polygon)
			local entry = {
				description = description,
				instance = solver.NewInstance(description.solver),
				targets = ffi.new("float[?]", description.count * 3),
				behind = ffi.new("float[?]", description.count * 4),
			}
			entry.instance.targets_start, entry.instance.targets_end = entry.targets, entry.targets
			entry.instance.behind = entry.behind
			by_id[sheet.Id], list[#list + 1] = entry, entry
		end
	end

	if not list[1] then return end

	return setmetatable({list = list, by_id = by_id, share = 0, moved = false}, WornSheets)
end

function WornSheets:Remove()
	for _, entry in ipairs(self.list) do
		entry.instance:Remove()
	end
end

-- distance is how far it is from who sees it
function WornSheets:Advance(dt, matrix, distance)
	local share = math.clamp((WornSheets.FADE_TO - distance) / (WornSheets.FADE_TO - WornSheets.FADE_FROM), 0, 1)
	self.share = share

	for _, entry in ipairs(self.list) do
		if share > 0 then
			entry.instance:Advance(dt, matrix)
		else
			-- it begins again where it is then
			entry.instance.initialized, entry.instance.dt, entry.ready = false, 0, false
		end
	end

	self.moved = share > 0
end

local function pose(description, matrices, targets, behind)
	local places, bones, weights, rest_behind = description.places, description.bones, description.weights, description.behind

	for i = 0, description.count - 1 do
		local o, h = i * 3, i * 4
		local a, b, c, d = bones[h] * 12, bones[h + 1] * 12, bones[h + 2] * 12, bones[h + 3] * 12
		local u, v, w, t = weights[h], weights[h + 1], weights[h + 2], weights[h + 3]
		-- one without a weight counts for nothing, whichever it is
		local m00 = matrices[a] * u + matrices[b] * v + matrices[c] * w + matrices[d] * t
		local m01 = matrices[a + 1] * u + matrices[b + 1] * v + matrices[c + 1] * w + matrices[d + 1] * t
		local m02 = matrices[a + 2] * u + matrices[b + 2] * v + matrices[c + 2] * w + matrices[d + 2] * t
		local m03 = matrices[a + 3] * u + matrices[b + 3] * v + matrices[c + 3] * w + matrices[d + 3] * t
		local m10 = matrices[a + 4] * u + matrices[b + 4] * v + matrices[c + 4] * w + matrices[d + 4] * t
		local m11 = matrices[a + 5] * u + matrices[b + 5] * v + matrices[c + 5] * w + matrices[d + 5] * t
		local m12 = matrices[a + 6] * u + matrices[b + 6] * v + matrices[c + 6] * w + matrices[d + 6] * t
		local m13 = matrices[a + 7] * u + matrices[b + 7] * v + matrices[c + 7] * w + matrices[d + 7] * t
		local m20 = matrices[a + 8] * u + matrices[b + 8] * v + matrices[c + 8] * w + matrices[d + 8] * t
		local m21 = matrices[a + 9] * u + matrices[b + 9] * v + matrices[c + 9] * w + matrices[d + 9] * t
		local m22 = matrices[a + 10] * u + matrices[b + 10] * v + matrices[c + 10] * w + matrices[d + 10] * t
		local m23 = matrices[a + 11] * u + matrices[b + 11] * v + matrices[c + 11] * w + matrices[d + 11] * t
		local x, y, z = places[o], places[o + 1], places[o + 2]
		targets[o] = m00 * x + m01 * y + m02 * z + m03
		targets[o + 1] = m10 * x + m11 * y + m12 * z + m13
		targets[o + 2] = m20 * x + m21 * y + m22 * z + m23
		x, y, z = rest_behind[h], rest_behind[h + 1], rest_behind[h + 2]
		local nx, ny, nz = m00 * x + m01 * y + m02 * z,
		m10 * x + m11 * y + m12 * z,
		m20 * x + m21 * y + m22 * z
		local scale = 1 / math.max(math.sqrt(nx * nx + ny * ny + nz * nz), 1e-6)
		behind[h], behind[h + 1], behind[h + 2], behind[h + 3] = nx * scale, ny * scale, nz * scale, rest_behind[h + 3]
	end
end

-- after the matrices of the rig are known. Without time that has passed it stays as it is, and it returns false
function WornSheets:Apply(rig)
	if not self.moved then return false end

	self.moved = false

	for _, entry in ipairs(self.list) do
		pose(entry.description, rig.matrices, entry.targets, entry.behind)
		entry.instance:Prepare()
		entry.ready = true
		solver.Queue(entry.instance)
	end

	return true
end

-- the address of how the points of one have moved, nil as long as they have not
function WornSheets:GetFrames(id)
	local entry = self.by_id[id]

	if self.share > 0 and entry and entry.ready then
		return entry.instance.frames:GetDeviceAddress()
	end
end

return WornSheets
