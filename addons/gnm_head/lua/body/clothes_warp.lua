local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local render = import("goluwa/render/render.lua")
local model_file = import("goluwa/render3d/model/file.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local shape = import("lua/body/shape.lua")
local files = import("lua/body/garment_files.lua")
local garment_controls = import("lua/body/garment_controls.lua")
-- moves the vertices of the clothes of a model that is there to about where they will be on one whose garments have other numbers, at once. It
-- is only to follow the mouse: what it can not show, as what comes into view below a shorter shirt, is there with the next model
local clothes_warp = {}
local META = {}
META.__index = META
local POSITION = vertex_layout.Get("position").group_float_offset
local WORDS = vertex_layout.CoreStride / 4
-- the gpu can still read what was written the last frames
local BUFFERS = 3
local SCALE = shape.Scale
local TRUNK, UPPER_ARM, LOWER_ARM, THIGH, SHIN = 0, 1, 2, 3, 4
local LIMBS = {upper_arm = UPPER_ARM, lower_arm = LOWER_ARM, thigh = THIGH, shin = SHIN}
local HEIGHT_STEP = 0.1
-- how far from a hem, a cuff or a neckline the cloth goes along with it at least, in meters
local HEM_REACH, CUFF_REACH, NECK_REACH = 0.25, 0.15, 0.1
local STEP, STEPS = 0.01, 200
local sqrt, abs, max, min, floor = math.sqrt, math.abs, math.max, math.min, math.floor

-- rig is that of the model, parts are its meshes with what the generator says about them (generators/outfits.lua). Nil if it says nothing
function clothes_warp.New(rig, parts)
	local info = parts and parts.info

	if not (info and info.figure) then return end

	local self = setmetatable(
		{
			rig = rig,
			figure = info.figure,
			slots = info.slots,
			entries = {},
			hanging = {},
			buffers = {},
			at = 0,
			size = 0,
		},
		META
	)

	for i, layers in ipairs(info.layers) do
		local mesh, on_rig = layers and parts[i].mesh, false

		for _, skinned in ipairs(mesh and mesh.packed and rig.skinned or {}) do
			if
				skinned.bind_vertex_buffer == mesh.mesh.vertex_buffer and
				skinned.count == mesh.packed.vertex_count
			then
				self.entries[#self.entries + 1] = {
					skinned = skinned,
					address = skinned.bind_address,
					vertices = mesh.packed.vertices,
					count = skinned.count,
					layers = layers,
					skin = mesh.Skin,
				}
				on_rig = true

				break
			end
		end

		if layers and not on_rig and not mesh.Skin then
			self.hanging[#self.hanging + 1] = {geometry = model_file.GetGeometry(mesh), slot = info.slots[layers[1][2]]}
		end
	end

	return self
end

-- how high something on whoever wears it is on the body that it was cut on
function META:GetHeight(y)
	local heights = self.figure.heights

	for i = 1, #heights - 1 do
		local from, to = (i - 1) * HEIGHT_STEP + heights[i], i * HEIGHT_STEP + heights[i + 1]

		if y < to or i == #heights - 1 then
			return (i - 1 + (y - from) / max(to - from, 0.01)) * HEIGHT_STEP
		end
	end

	return y
end

-- how far down a limb a place is, in the meters that garments are measured in, and the way down it. The left limbs are those with z below 0
function META:GetAlong(limb, x, y, z)
	local info, side = self.figure.limbs[limb], z < 0 and -1 or 1
	local dx, dy, dz = info.to[1] - info.from[1], info.to[2] - info.from[2], info.to[3] - info.from[3]
	local long = sqrt(dx * dx + dy * dy + dz * dz)
	dx, dy, dz = dx / long, dy / long, dz / long
	local at = (x - info.from[1]) * dx + (y - info.from[2]) * dy + (z * side - info.from[3]) * dz
	return at / long * info.length, dx, dy, dz * side
end

-- the way out from the middle of a limb, or of the trunk without one
function META:GetOut(limb, x, y, z)
	local dx, dy, dz = x + 0.01, 0, z

	if limb then
		local info, at, ax, ay, az = self.figure.limbs[limb], self:GetAlong(limb, x, y, z)
		-- this is in the meters that garments are measured in
		dx, dy, dz = x - info.from[1], y - info.from[2], z - info.from[3] * (z < 0 and -1 or 1)
		at = dx * ax + dy * ay + dz * az
		dx, dy, dz = dx - ax * at, dy - ay * at, dz - az * at
	end

	local far = max(sqrt(dx * dx + dy * dy + dz * dz), 0.01)
	return dx / far, dy / far, dz / far
end

-- which part of the body each bone is of
local function get_parts_of_bones(self)
	if self.bones then return self.bones end

	self.bones = {}

	for i, name in ipairs(self.rig.skeleton.BoneNames) do
		name = name:lower()
		self.bones[i - 1] = name:find("upperarm") and
			UPPER_ARM or
			(
				name:find("forearm") or
				name:find("hand") or
				name:find("finger")
			) and
			LOWER_ARM or
			name:find("thigh") and
			THIGH or
			(
				name:find("calf") or
				name:find("foot") or
				name:find("toe")
			) and
			SHIN or
			TRUNK
	end

	return self.bones
end

-- the part of the body that a vertex goes along with the most
function META:GetPart(skin, vertex)
	local bones = get_parts_of_bones(self)
	local arm, leg, most, best = 0, 0, 0, TRUNK

	for k = vertex * 4, vertex * 4 + 3 do
		local part, weight = bones[skin.BoneIndices[k]] or TRUNK, skin.BoneWeights[k]

		if part == UPPER_ARM or part == LOWER_ARM then
			arm = arm + weight
		elseif part == THIGH or part == SHIN then
			leg = leg + weight
		end

		if part ~= TRUNK and weight > most then most, best = weight, part end
	end

	if arm > 0.5 or leg > 0.5 then return best end

	return TRUNK
end

local NAMES = {
	[UPPER_ARM] = "upper_arm",
	[LOWER_ARM] = "lower_arm",
	[THIGH] = "thigh",
	[SHIN] = "shin",
}
clothes_warp.PartNames = NAMES

-- the parts of the body and the heights of the vertices of a mesh, once
local function measure(self, entry)
	if entry.parts then return end

	entry.parts, entry.along = ffi.new("uint8_t[?]", entry.count), ffi.new("float[?]", entry.count)

	for i = 0, entry.count - 1 do
		local p = entry.vertices[i].position
		local part = self:GetPart(entry.skin, i)
		entry.parts[i] = part
		entry.along[i] = part == TRUNK and
			self:GetHeight(p[1] / SCALE) or
			(
				self:GetAlong(NAMES[part], p[0] / SCALE, p[1] / SCALE, p[2] / SCALE)
			)
	end
end

local function find_step(data, list, kind)
	for _, piece in ipairs(data.pieces) do
		for _, step in ipairs(piece.kind == "shell" and piece[list] or {}) do
			if step.kind == kind and not step.off then return step end
		end
	end
end

-- where a garment ends, in the meters it is measured in: hem is a height, cuff has the limb and how far down it, neckline the step for it, collar
-- the height of its top
function clothes_warp.GetEdges(data)
	local halves = find_step(data, "steps", "halves")
	local hem, cuff = find_step(data, "steps", "hem"), find_step(data, "arm", "cuff")
	local collar = find_step(data, "trunk", "collar")
	return {
		hem = halves and halves.bottom or hem and hem.y,
		cuff = cuff,
		neckline = find_step(data, "steps", "neckline"),
		collar = collar and collar.top,
	}
end

-- how much further out the cloth is, by the part of the body and how far down that is. Nil if it is not
local function get_widths(old, new)
	local before, after = garment_controls.GetStations(old), garment_controls.GetStations(new)
	local lists, any = {}, false

	-- others were added or taken away, so there is nothing to tell which is which
	if #before ~= #after then return end

	for i, station in ipairs(after) do
		if before[i].limb == station.limb then
			local sum = 0

			for k = station.from, 5 do
				sum = sum + (station.numbers[k] - before[i].numbers[k]) / (6 - station.from)
			end

			any = any or abs(sum) > 1e-6
			local part = LIMBS[station.limb] or TRUNK
			lists[part] = lists[part] or {}
			table.insert(lists[part], {station.numbers[1], sum})
		end
	end

	if not any then return end

	local out = {}

	for part, list in pairs(lists) do
		table.sort(list, function(a, b)
			return a[1] < b[1]
		end)

		local widths = ffi.new("float[?]", STEPS + 1)
		local k = 1

		for i = 0, STEPS do
			local at = i * STEP

			while list[k + 1] and list[k + 1][1] < at do
				k = k + 1
			end

			local a, b = list[k], list[k + 1] or list[k]
			local share = b[1] > a[1] and max(min((at - a[1]) / (b[1] - a[1]), 1), 0) or 0
			widths[i] = a[2] + (b[2] - a[2]) * share
		end

		out[part] = widths
	end

	return out
end

-- what is different between two garments that were made out of the same, or nil if that can not be seen by moving vertices
local function get_change(old, new)
	if old == new or files.GetGarmentName(old) ~= files.GetGarmentName(new) then
		return
	end

	old, new = files.GetGarment(old), files.GetGarment(new)
	local from, to = clothes_warp.GetEdges(old), clothes_warp.GetEdges(new)
	local out, any = {widths = get_widths(old, new)}, false

	if from.hem and to.hem and from.hem ~= to.hem then
		out.hem, out.lower = from.hem, to.hem - from.hem
		out.hem_reach = max(HEM_REACH, abs(out.lower) * 1.5)
		any = true
	end

	if from.cuff and to.cuff and from.cuff.at ~= to.cuff.at then
		out.cuff_part, out.cuff, out.longer = LIMBS[from.cuff.limb], from.cuff.at, to.cuff.at - from.cuff.at
		out.cuff_reach = max(CUFF_REACH, abs(out.longer) * 1.5)
		any = true
	end

	if
		from.neckline and
		to.neckline and
		table.serialize_sorted(from.neckline) ~= table.serialize_sorted(to.neckline)
	then
		out.neckline, out.new_neckline, any = from.neckline, to.neckline, true
	end

	if from.collar and to.collar and from.collar ~= to.collar then
		out.collar, out.higher, any = from.collar, to.collar - from.collar, true
	end

	return (any or out.widths) and out or nil
end

function clothes_warp.GetNeckRadius(step, ahead, side)
	local across = ahead * ahead / (ahead * ahead + side * side + 1e-6)
	return step.side + ((ahead > 0 and step.front or step.back) - step.side) * across
end

-- how far a vertex goes, in meters of shape.lua
local function get_shift(self, change, part, along, x, y, z)
	local dx, dy, dz = 0, 0, 0
	local widths = change.widths and change.widths[part]

	if widths then
		local by = widths[max(min(floor(along / STEP + 0.5), STEPS), 0)]
		-- not along the normal, which is the other way on the inside of the cloth
		local ax, ay, az = self:GetOut(NAMES[part], x, y, z)
		dx, dy, dz = ax * by, ay * by, az * by
	end

	if part == UPPER_ARM or part == LOWER_ARM then
		if change.cuff and part == change.cuff_part then
			local share = min((along - change.cuff) / change.cuff_reach + 1, 1)

			if share > 0 then
				local _, ax, ay, az = self:GetAlong(NAMES[part], x, y, z)
				share = share * change.longer
				dx, dy, dz = dx + ax * share, dy + ay * share, dz + az * share
			end
		end

		return dx, dy, dz
	end

	if change.hem then
		local height = part == TRUNK and along or self:GetHeight(y)
		local share = min((change.hem - height) / change.hem_reach + 1, 1)

		if share > 0 then
			share = share * change.lower
			dy = dy + share

			-- the legs are not straight down
			if part ~= TRUNK then
				local _, ax, ay, az = self:GetAlong(NAMES[part], x, y, z)
				dx, dz = dx + ax / ay * share, dz + az / ay * share
			end
		end
	end

	if change.neckline then
		local neck = self.figure.neck
		local ahead, up = x - neck[1], y - neck[2]
		local far = sqrt(ahead * ahead + z * z + up * up)
		local old = clothes_warp.GetNeckRadius(change.neckline, ahead, z)
		local by = clothes_warp.GetNeckRadius(change.new_neckline, ahead, z) - old
		local share = 1 - (far - old) / (NECK_REACH + abs(by) * 1.5)

		if share > 0 and far > 0.01 then
			by = by * min(share, 1) / far
			dx, dy, dz = dx + ahead * by, dy + up * by, dz + z * by
		end
	end

	if change.collar then
		local share = 1 - (change.collar - along) / 0.08

		if share > 0 then dy = dy + min(share, 1) * change.higher end
	end

	return dx, dy, dz
end

local Source = {}
Source.__index = Source

function Source:GetVertexPosition(i)
	local at = (i - 1) * WORDS + POSITION
	return self.floats[at], self.floats[at + 1], self.floats[at + 2]
end

-- old has the garments by slot that the model was made with, and new those it is to look like
function META:Show(old, new)
	local changes, any = {}, false

	for i, slot in ipairs(self.slots) do
		if old[slot] and new[slot] then
			changes[i] = get_change(old[slot], new[slot])
			any = any or changes[i] ~= nil
		end
	end

	if not any then return self:Clear() end

	local shown, size = {}, 0

	for _, entry in ipairs(self.entries) do
		local is_changed = false

		for _, layer in ipairs(entry.layers) do
			is_changed = is_changed or changes[layer[2]] ~= nil
		end

		-- the live face has moved it to another body
		local is_free = entry.is_moved or entry.skinned.bind_address == entry.address

		if is_changed and is_free then
			shown[#shown + 1] = entry
			size = size + entry.count * vertex_layout.CoreStride
		elseif entry.is_moved then
			self:Restore(entry)
		end
	end

	if size == 0 then return end

	self.at = self.at % BUFFERS + 1
	local buffer = self.buffers[self.at]

	if not buffer or buffer.size < size then
		buffer = render.CreateBuffer{
			byte_size = size,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "clothes warp",
		}
		self.buffers[self.at] = buffer
	end

	local bytes, address, offset = ffi.cast("uint8_t *", buffer:Map()), buffer:GetDeviceAddress(), 0

	for _, entry in ipairs(shown) do
		measure(self, entry)
		entry.core = entry.core or vertex_layout.Split(entry.vertices, entry.count)
		-- the memory of the gpu is slow to read, so what a ray hits is kept here
		entry.moved = entry.moved or ffi.new("uint8_t[?]", entry.count * vertex_layout.CoreStride)
		ffi.copy(entry.moved, entry.core, entry.count * vertex_layout.CoreStride)
		self:Move(entry, changes)
		ffi.copy(bytes + offset, entry.moved, entry.count * vertex_layout.CoreStride)
		entry.skinned.bind_address = address + offset
		entry.skinned.source = setmetatable({floats = ffi.cast("const float *", entry.moved), keep = entry.moved}, Source)
		entry.is_moved = true
		offset = offset + entry.count * vertex_layout.CoreStride
	end

	self.rig:Invalidate()
end

function META:Move(entry, changes)
	local floats, vertices = ffi.cast("float *", entry.moved), entry.vertices

	for k, layer in ipairs(entry.layers) do
		local change = changes[layer[2]]
		local last = entry.layers[k + 1] and entry.layers[k + 1][1] or entry.count

		if change then
			for i = layer[1], last - 1 do
				local vertex, at = vertices[i], i * WORDS + POSITION
				local p = vertex.position
				local dx, dy, dz = get_shift(
					self,
					change,
					entry.parts[i],
					entry.along[i],
					p[0] / SCALE,
					p[1] / SCALE,
					p[2] / SCALE
				)
				floats[at] = p[0] + dx * SCALE
				floats[at + 1] = p[1] + dy * SCALE
				floats[at + 2] = p[2] + dz * SCALE
			end
		end
	end
end

function META:Restore(entry)
	entry.skinned.bind_address, entry.skinned.source, entry.is_moved = entry.address, nil, nil
end

-- as the model was made
function META:Clear()
	local any = false

	for _, entry in ipairs(self.entries) do
		if entry.is_moved then
			self:Restore(entry)
			any = true
		end
	end

	if any and not self.rig.removed then self.rig:Invalidate() end
end

-- where a ray hits what hangs from a garment and is simulated, and the slot of that. Only the gpu knows where it is, so this is where it would be
-- if it went along with the hips, as it about does on somebody who stands still
function META:CastHanging(origin, direction, world)
	local bone = self.rig.bone_indices["valvebiped.bip01_pelvis"]

	if not self.hanging[1] or not bone then return end

	local inverse, m, o = world:GetInverse(), self.rig.matrices, bone * 12
	local x, y, z = inverse:TransformVectorUnpacked(origin:Unpack())
	local tx, ty, tz = inverse:TransformVectorUnpacked((origin + direction):Unpack())

	-- the bone turns and moves, so its inverse is the other way around
	local function to_bind(x, y, z)
		x, y, z = x - m[o + 3], y - m[o + 7], z - m[o + 11]
		return m[o] * x + m[o + 4] * y + m[o + 8] * z,
		m[o + 1] * x + m[o + 5] * y + m[o + 9] * z,
		m[o + 2] * x + m[o + 6] * y + m[o + 10] * z
	end

	x, y, z = to_bind(x, y, z)
	tx, ty, tz = to_bind(tx, ty, tz)
	local dx, dy, dz = tx - x, ty - y, tz - z
	local best, slot = math.huge, nil

	for _, part in ipairs(self.hanging) do
		local vertices, indices = part.geometry.vertices, part.geometry.indices

		for i = 0, part.geometry.index_count - 3, 3 do
			local a, b, c = vertices[indices[i]].position, vertices[indices[i + 1]].position, vertices[indices[i + 2]].position
			local ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
			local vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
			local px, py, pz = dy * vz - dz * vy, dz * vx - dx * vz, dx * vy - dy * vx
			local det = ux * px + uy * py + uz * pz

			if abs(det) > 1e-12 then
				local sx, sy, sz = x - a[0], y - a[1], z - a[2]
				local u = (sx * px + sy * py + sz * pz) / det
				local qx, qy, qz = sy * uz - sz * uy, sz * ux - sx * uz, sx * uy - sy * ux
				local v = (dx * qx + dy * qy + dz * qz) / det
				local far = (vx * qx + vy * qy + vz * qz) / det

				if u >= 0 and v >= 0 and u + v <= 1 and far > 0 and far < best then
					best, slot = far, part.slot
				end
			end
		end
	end

	if not slot then return end

	-- down as the hips are turned
	local fx, fy, fz = world:TransformVectorUnpacked(0, 0, 0)
	local wx, wy, wz = world:TransformVectorUnpacked(-m[o + 1], -m[o + 5], -m[o + 9])
	return slot, best, Vec3(wx - fx, wy - fy, wz - fz)
end

-- whether what was hit is not hidden, as it is when other clothes are seen instead (live_clothes.lua)
function META:IsSeen(hit)
	-- the meshes for further away are hit as well, and lie over or under this one
	return (
			not hit.model or
			hit.model.Visible
		)
		and
		not hit.primitive.primitive.Hidden and
		hit.poly.SkinSource:GetLODLevel() == 0
end

-- the slot of the garment that a hit of raycast.lua is on, where it is in the model as that was made and has been moved since, how it is skinned
-- there as the 12 numbers of a matrix, the part of the body it goes along with, and which piece of the garment it is. Nil if it is no garment
function META:FindHit(hit)
	local poly = hit.poly

	if not (poly and poly.SkinRig == self.rig and poly.raycast_posed) then return end

	for _, entry in ipairs(self.entries) do
		if entry.skin == poly.Skin then
			local slot, piece

			for _, layer in ipairs(entry.layers) do
				if hit.corners[1] >= layer[1] then
					slot, piece = self.slots[layer[2]], layer[3]
				end
			end

			local posed, x, y, z, total = poly.raycast_posed.positions, 0, 0, 0, 0
			local matrix, source = ffi.new("double[12]"), entry.skinned.source or poly.SkinSource
			local at = hit.posed_position
			local nearest, nearest_corner = math.huge, hit.corners[1]

			-- the triangles are small, so where in them it is does not have to be exact
			for _, corner in ipairs(hit.corners) do
				local o = corner * 3
				local far = (posed[o] - at.x) ^ 2 + (posed[o + 1] - at.y) ^ 2 + (posed[o + 2] - at.z) ^ 2
				local share = 1 / (far + 1e-8)
				local px, py, pz = source:GetVertexPosition(corner + 1)
				x, y, z, total = x + px * share, y + py * share, z + pz * share, total + share

				if far < nearest then nearest, nearest_corner = far, corner end

				for k = corner * 4, corner * 4 + 3 do
					local weight, from = entry.skin.BoneWeights[k] * share, entry.skin.BoneIndices[k] * 12

					for c = 0, 11 do
						matrix[c] = matrix[c] + self.rig.matrices[from + c] * weight
					end
				end
			end

			for c = 0, 11 do
				matrix[c] = matrix[c] / total
			end

			return slot,
			x / total,
			y / total,
			z / total,
			matrix,
			self:GetPart(entry.skin, nearest_corner),
			piece
		end
	end
end

return clothes_warp
