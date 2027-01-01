local ffi = require("ffi")
local solver = import("goluwa/render3d/cloth/solver.lua")
-- what of a cloth goes with the bones of who wears it: the particles that are pinned, and the capsules it lies on. They are
-- given where the model is bound, each point as {x, y, z, bones = {{name of a bone, weight}, ...}}
local Followers = {}
Followers.__index = Followers
local Doubles = ffi.typeof("double[?]")

-- pins (by particle) and capsules ({a, b, radius_a, radius_b}, where a and b are points) are those of mesh_cloth.Build
function Followers.New(description, rig)
	local pins, capsules = description.pins, description.capsules
	local points, particles = {}, {}

	for particle, pin in pairs(pins) do
		points[#points + 1] = pin
		particles[#points] = particle
	end

	local self = setmetatable({rig = rig, pin_count = #points, particles = particles}, Followers)
	self.rest, self.hangs_from = description.rest, {}
	local index_of = {}

	for i, particle in ipairs(particles) do
		index_of[particle] = i
	end

	for particle, pin in pairs(description.anchors) do
		self.hangs_from[particle] = index_of[pin]
	end

	self.capsules, self.first_capsules = {}, capsules

	for i = 1, math.min(#capsules, solver.MAX_COLLIDERS) do
		local capsule = capsules[i]
		points[#points + 1] = capsule[1]
		points[#points + 1] = capsule[2]
		self.capsules[i] = {capsule[3], capsule[4]}
	end

	-- one row for each bone of a point
	self.starts, self.bones, self.weights, self.points = {0}, {}, {}, points
	local point_of = {}

	for i, point in ipairs(points) do
		for _, bone in ipairs(point.bones) do
			self.bones[#self.bones + 1] = assert(rig.bone_indices[bone[1]:lower()], bone[1])
			self.weights[#self.bones] = bone[2]
			point_of[#self.bones] = i - 1
		end

		self.starts[i + 1] = #self.bones
	end

	-- the same for all points at once
	local count = #self.bones
	self.row_count, self.point_count = count, #points
	self.row_bones, self.row_points, self.row_weights = ffi.new("int32_t[?]", count), ffi.new("int32_t[?]", count), Doubles(count)

	for k = 1, count do
		self.row_bones[k - 1] = self.bones[k] * 12
		self.row_points[k - 1] = point_of[k] * 3
		self.row_weights[k - 1] = self.weights[k]
	end

	self.places = Doubles(#points * 3)
	self:PutPlaces()
	self.now, self.before = Doubles(#points * 3), Doubles(#points * 3)
	self.targets = Doubles(description.particles * 3)
	return self
end

function Followers:PutPlaces()
	local moved = self.moved

	for i, point in ipairs(self.points) do
		local at = moved and moved[point] or point
		self.places[i * 3 - 3], self.places[i * 3 - 2], self.places[i * 3 - 1] = at[1], at[2], at[3]
	end
end

-- where the bones take all points
function Followers:MoveAll(out)
	local matrices, places = self.rig.matrices, self.places
	local bones, points, weights = self.row_bones, self.row_points, self.row_weights
	ffi.fill(out, self.point_count * 3 * 8)

	for k = 0, self.row_count - 1 do
		local m, o, w = bones[k], points[k], weights[k]
		local x, y, z = places[o], places[o + 1], places[o + 2]
		out[o] = out[o] + (
				matrices[m] * x + matrices[m + 1] * y + matrices[m + 2] * z + matrices[m + 3]
			) * w
		out[o + 1] = out[o + 1] + (
				matrices[m + 4] * x + matrices[m + 5] * y + matrices[m + 6] * z + matrices[m + 7]
			) * w
		out[o + 2] = out[o + 2] + (
				matrices[m + 8] * x + matrices[m + 9] * y + matrices[m + 10] * z + matrices[m + 11]
			) * w
	end
end

-- where the bones of a point take a place of the bound model
function Followers:Move(index, px, py, pz)
	local matrices, bones, weights = self.rig.matrices, self.bones, self.weights
	local x, y, z = 0, 0, 0

	for k = self.starts[index] + 1, self.starts[index + 1] do
		local m, w = bones[k] * 12, weights[k]
		x = x + (
				matrices[m] * px + matrices[m + 1] * py + matrices[m + 2] * pz + matrices[m + 3]
			) * w
		y = y + (
				matrices[m + 4] * px + matrices[m + 5] * py + matrices[m + 6] * pz + matrices[m + 7]
			) * w
		z = z + (
				matrices[m + 8] * px + matrices[m + 9] * py + matrices[m + 10] * pz + matrices[m + 11]
			) * w
	end

	return x, y, z
end

-- pins and ends of capsules that are somewhere else than where the model has them: {[point] = {x, y, z}}, nil for none, and the capsules that
-- they are of, whose radii count instead
function Followers:SetMoved(moved, capsules)
	self.moved = moved
	self:PutPlaces()

	for i, radii in ipairs(self.capsules) do
		local capsule = capsules and capsules[i] or self.first_capsules[i]
		radii[1], radii[2] = capsule[3], capsule[4]
	end
end

-- frame is what Prepare of the instance returned, writes the first colliders of it and returns how many
function Followers:Apply(instance, frame)
	local now, before = self.now, self.before
	self.rig:Update()
	self:MoveAll(now)

	if instance.reset then
		ffi.copy(before, now, self.point_count * 3 * 8)
	else
		-- where they were, seen from where the model is now
		for o = 0, self.point_count * 3 - 1, 3 do
			local x, y, z = before[o], before[o + 1], before[o + 2]
			before[o] = frame[0] * x + frame[1] * y + frame[2] * z + frame[3]
			before[o + 1] = frame[4] * x + frame[5] * y + frame[6] * z + frame[7]
			before[o + 2] = frame[8] * x + frame[9] * y + frame[10] * z + frame[11]
		end
	end

	local targets = self.targets

	-- the cloth starts out as it is bound, moved along with the pins it hangs from
	if instance.reset then
		for particle, index in pairs(self.hangs_from) do
			targets[particle * 3], targets[particle * 3 + 1], targets[particle * 3 + 2] = self:Move(
				index,
				self.rest[particle * 3 + 1],
				self.rest[particle * 3 + 2],
				self.rest[particle * 3 + 3]
			)
		end
	end

	local cx, cy, cz = 0, 0, 0

	for i = 1, self.pin_count do
		local o, p = i * 3 - 3, self.particles[i] * 3
		targets[p], targets[p + 1], targets[p + 2] = now[o], now[o + 1], now[o + 2]
		cx, cy, cz = cx + now[o], cy + now[o + 1], cz + now[o + 2]
	end

	-- around where the cloth is
	self.center_x, self.center_y, self.center_z = cx / self.pin_count, cy / self.pin_count, cz / self.pin_count
	instance.targets_start, instance.targets_end = targets, targets
	local colliders = instance:GetColliders()

	for i, radii in ipairs(self.capsules) do
		local o = (self.pin_count + i * 2 - 2) * 3
		solver.WriteCapsule(
			colliders,
			(i - 1) * 28,
			before[o],
			before[o + 1],
			before[o + 2],
			before[o + 3],
			before[o + 4],
			before[o + 5],
			now[o],
			now[o + 1],
			now[o + 2],
			now[o + 3],
			now[o + 4],
			now[o + 5],
			radii[1],
			radii[2]
		)
	end

	-- where the last step leaves them
	local done = instance.blend_end

	for i = 0, #self.points * 3 - 1 do
		before[i] = before[i] + (now[i] - before[i]) * done
	end

	return #self.capsules
end

return Followers
