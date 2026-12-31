local ffi = require("ffi")
local solver = import("goluwa/render3d/cloth/solver.lua")
local min, max, floor, sqrt = math.min, math.max, math.floor, math.sqrt
-- what moves hairs that have points of their own (strands.New with IsFree): a few chains of particles through them that the cloth solver
-- simulates. The first two of a chain are fixed to the head, the others are drawn back to where they are at rest, less so the further they are from
-- the root. Each point of a hair goes along with a place on one of the chains (STRAND:Bind), and so do the cards that cast its shadow
local guides = {}
local Uints = ffi.typeof("uint32_t[?]")
local Doubles = ffi.typeof("double[?]")
-- a point that does not go along with any
guides.NONE = 0xFFFFFFFF
-- how often a second one swings that is 10 cm from the root, for a stiffness of 1
local SWING = 1.6
local MOST_SWING = 11
local SUBSTEP = 1 / 120
local GRAVITY = 9.81
-- of what a chain stands for: a lock this thick in meters if nothing else is said, that has a third as much hair in it as there is room for
local LOCK_RADIUS = 0.006
local LOCK_DENSITY = 1300 * 0.35
local AIR = 1.2 * 1.1
-- from the points to what they collide with
local THICKNESS = 0.002
local GUIDES = {}
GUIDES.__index = GUIDES

-- damping is how fast what swings slows down. capsules are {ax, ay, az, bx, by, bz, radius_a, radius_b} in the space of the hair, which they go along with: the skull
function guides.New(capsules, damping)
	return setmetatable(
		{
			rest = {},
			inv_mass = {},
			swing = {},
			radii = {},
			neighbours = {},
			chains = {},
			capsules = capsules or {},
			-- what is in the body of who has the hair, instead of BODY: {bone, ax, ay, az, bx, by, bz, radius_a, radius_b} in the space of that bone. Neither
			-- these nor the capsules are made smaller then, so there must be no hair in them at rest
			body = nil,
			damping = damping or 5,
		},
		GUIDES
	)
end

-- points = {{x, y, z}, ...} from the root to the tip, not less than 3 of them. options: stiffness, 1 for hair that hangs and more for hair that is
-- styled, radius of what it stands for in meters, and is_held(x, y, z), where it lies on the head: from the root to where it leaves that it does not move. Returns which chain it is
function GUIDES:Add(points, options)
	local first = #self.inv_mass
	local count = #points
	local along = 0
	local is_held = options and options.is_held
	local held = true
	assert(first + count <= solver.MAX_PARTICLES, "too many hair guides")

	for i, point in ipairs(points) do
		local before = points[i - 1]

		if before then
			along = along + sqrt((point[1] - before[1]) ^ 2 + (point[2] - before[2]) ^ 2 + (point[3] - before[3]) ^ 2)
		end

		local at = first + i - 1

		for k = 1, 3 do
			self.rest[at * 3 + k] = point[k]
		end

		held = held and
			(
				i <= 2 or
				(
					i < count and
					is_held ~= nil and
					is_held(point[1], point[2], point[3])
				)
			)
		self.inv_mass[at + 1] = held and 0 or 1
		-- gravity is only simulated as how it is different from that at rest, which together with this is what a pendulum does
		local hangs = sqrt(GRAVITY / max(along, 0.001)) / (2 * math.pi)
		local stiff = SWING * (options and options.stiffness or 1) * 0.1 / max(along, 0.001)
		self.swing[at + 1] = min(sqrt(hangs * hangs + stiff * stiff), MOST_SWING)
		self.radii[at + 1] = options and options.radius or LOCK_RADIUS
		self.neighbours[at * 2 + 1] = i == 1 and at or at - 1
		self.neighbours[at * 2 + 2] = i == count and at or at + 1
	end

	self.chains[#self.chains + 1] = {first, count}
	return #self.chains
end

-- what a point is bound to that is a share t of the way along a chain
function GUIDES:At(chain, t)
	local first, count = self.chains[chain][1], self.chains[chain][2]
	local at = min(max(t, 0), 1) * (count - 1)
	local i = min(floor(at), count - 2)
	return first + i + floor((at - i) * 65535 + 0.5) * 65536
end

-- and one that is next to a place on it, which is t
function GUIDES:FindNearest(chain, x, y, z)
	local first, count = self.chains[chain][1], self.chains[chain][2]
	local rest = self.rest
	local best, nearest = 0, math.huge

	for i = 0, count - 2 do
		local o = (first + i) * 3
		local ax, ay, az = rest[o + 1], rest[o + 2], rest[o + 3]
		local dx, dy, dz = rest[o + 4] - ax, rest[o + 5] - ay, rest[o + 6] - az
		local t = (
				(
					x - ax
				) * dx + (
					y - ay
				) * dy + (
					z - az
				) * dz
			) / max(dx * dx + dy * dy + dz * dz, 1e-12)
		t = min(max(t, 0), 1)
		local distance = (ax + dx * t - x) ^ 2 + (ay + dy * t - y) ^ 2 + (az + dz * t - z) ^ 2

		if distance < nearest then best, nearest = (i + t) / (count - 1), distance end
	end

	return best, sqrt(nearest)
end

-- vertices[i] is what vertex i of the cards is bound to, from 0
function GUIDES:SetCards(vertices, count)
	self.cards = Uints(count)
	self.card_count = count

	for i = 0, count - 1 do
		self.cards[i] = vertices[i] or guides.NONE
	end
end

function GUIDES:GetDescription()
	if self.description then return self.description end

	local rest, inv_mass, neighbours = self.rest, self.inv_mass, self.neighbours
	local count = #inv_mass
	local attraction, drag, constraints = {}, {}, {}
	local low, high = {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}

	for i = 1, count do
		-- as a spring that swings that often
		local pull = min((self.swing[i] * 2 * math.pi * SUBSTEP) ^ 2, 0.9)
		attraction[i] = 1 - (1 - pull) ^ (1 / (SUBSTEP * 60))
		drag[i] = AIR / (math.pi * self.radii[i] * LOCK_DENSITY)

		for k = 1, 3 do
			local value = rest[(i - 1) * 3 + k]
			low[k], high[k] = min(low[k], value), max(high[k], value)
		end
	end

	local function distance(a, b)
		a, b = a * 3, b * 3
		return sqrt(
			(
					rest[a + 1] - rest[b + 1]
				) ^ 2 + (
					rest[a + 2] - rest[b + 2]
				) ^ 2 + (
					rest[a + 3] - rest[b + 3]
				) ^ 2
		)
	end

	local function connect(a, b, least, most, compliance)
		if inv_mass[a + 1] == 0 and inv_mass[b + 1] == 0 then return end

		for _, value in ipairs{a, b, least, most, compliance} do
			constraints[#constraints + 1] = value
		end
	end

	for _, chain in ipairs(self.chains) do
		local first, points = chain[1], chain[2]
		local along = {[0] = 0}

		for i = 1, points - 1 do
			local d = distance(first + i - 1, first + i)
			along[i] = along[i - 1] + d
			connect(first + i - 1, first + i, d, d, 0)

			if i > 1 then
				d = distance(first + i - 2, first + i)
				connect(first + i - 2, first + i, d, d, 2e-4)
			end

			-- it does not get longer
			local last_held = first

			while inv_mass[last_held + 2] == 0 do
				last_held = last_held + 1
			end

			if first + i > last_held + 2 then
				connect(last_held, first + i, 0, along[i] - along[last_held - first], 0)
			end
		end
	end

	local outputs

	if self.cards then
		local list = {}

		for v = 0, self.card_count - 1 do
			local at = self.cards[v]
			local o = v * 4

			if at == guides.NONE then
				-- the first ones do not move
				list[o + 1], list[o + 2], list[o + 3], list[o + 4] = 0, 0, 1, 0
			else
				local particle = at % 65536
				list[o + 1], list[o + 2], list[o + 3] = particle, neighbours[particle * 2 + 1], particle + 1
				list[o + 4] = max(floor(at / 65536) / 65535, 1e-6)
			end
		end

		outputs = {list}
	end

	self.description = solver.NewDescription{
		particles = count,
		rest = rest,
		inv_mass = inv_mass,
		attraction = attraction,
		drag = drag,
		constraints = constraints,
		outputs = outputs,
		neighbours = neighbours,
		substep = SUBSTEP,
		iterations = 3,
		damping = self.damping,
		pressure = 1,
		thickness = THICKNESS,
		friction = 0.2,
		turbulence = 0.35,
		toward_target = true,
		goes_along = true,
		rest_down = {0, -1, 0},
		rest_bounds = {low[1], low[2], low[3], high[1], high[2], high[3]},
	}
	return self.description
end

-- lines = {{{x, y, z}, ...}, ...}, each from the root to the tip. Adds at most count chains of so many points that go through the middle of those
-- that are next to each other, and returns which one each line belongs to
function GUIDES:AddLines(lines, count, points, options)
	local SAMPLES = 5
	local features = {}

	local function sample(line, t)
		local along, total = {0}, 0

		for i = 2, #line do
			local a, b = line[i - 1], line[i]
			total = total + sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
			along[i] = total
		end

		local wanted, i = t * total, 1

		while i < #line - 1 and along[i + 1] < wanted do
			i = i + 1
		end

		local f = min(max((wanted - along[i]) / max(along[i + 1] - along[i], 1e-9), 0), 1)
		local a, b = line[i], line[i + 1]
		return a[1] + (b[1] - a[1]) * f,
		a[2] + (b[2] - a[2]) * f,
		a[3] + (b[3] - a[3]) * f
	end

	for i, line in ipairs(lines) do
		local feature = {}

		for k = 0, SAMPLES - 1 do
			feature[k * 3 + 1], feature[k * 3 + 2], feature[k * 3 + 3] = sample(line, k / (SAMPLES - 1))
		end

		features[i] = feature
	end

	local function get_distance(a, b)
		local sum = 0

		for k = 1, SAMPLES * 3 do
			sum = sum + (a[k] - b[k]) ^ 2
		end

		return sum
	end

	-- each next one starts where the ones before are furthest away
	local centers, nearest, of = {}, {}, {}

	for i = 1, #lines do
		nearest[i] = math.huge
	end

	local at = 1

	while #centers < min(count, #lines) do
		local center = features[at]
		centers[#centers + 1] = center
		local furthest = -1

		for i, feature in ipairs(features) do
			nearest[i] = min(nearest[i], get_distance(feature, center))

			if nearest[i] > furthest then at, furthest = i, nearest[i] end
		end

		if furthest <= 0 then break end
	end

	for _ = 1, 5 do
		local sums, counts = {}, {}

		for i, feature in ipairs(features) do
			local best, best_distance = 1, math.huge

			for c, center in ipairs(centers) do
				local distance = get_distance(feature, center)

				if distance < best_distance then best, best_distance = c, distance end
			end

			of[i] = best
			counts[best] = (counts[best] or 0) + 1
			sums[best] = sums[best] or {}

			for k = 1, SAMPLES * 3 do
				sums[best][k] = (sums[best][k] or 0) + feature[k]
			end
		end

		for c, sum in pairs(sums) do
			for k = 1, SAMPLES * 3 do
				sum[k] = sum[k] / counts[c]
			end

			centers[c] = sum
		end
	end

	local members, chains = {}, {}

	for i, c in ipairs(of) do
		members[c] = members[c] or {}
		table.insert(members[c], lines[i])
	end

	for c = 1, #centers do
		if members[c] then
			local path = {}

			for k = 1, points do
				local x, y, z = 0, 0, 0

				for _, line in ipairs(members[c]) do
					local lx, ly, lz = sample(line, (k - 1) / (points - 1))
					x, y, z = x + lx, y + ly, z + lz
				end

				path[k] = {x / #members[c], y / #members[c], z / #members[c]}
			end

			chains[c] = self:Add(path, options)
		end
	end

	for i, c in ipairs(of) do
		of[i] = chains[c]
	end

	return of
end

-- for strands.Serialize
function GUIDES:Serialize(add)
	return {
		rest = self.rest,
		inv_mass = self.inv_mass,
		swing = self.swing,
		radii = self.radii,
		damping = self.damping,
		neighbours = self.neighbours,
		chains = self.chains,
		capsules = self.capsules,
		body = self.body,
		card_count = self.cards and self.card_count or nil,
		cards = self.cards and add(self.cards, self.card_count * 4) or nil,
	}
end

function guides.Deserialize(info, blob)
	local self = guides.New(info.capsules, info.damping)
	self.rest, self.inv_mass, self.swing = info.rest, info.inv_mass, info.swing
	self.neighbours, self.chains, self.radii = info.neighbours, info.chains, info.radii
	self.body = info.body

	if info.cards then
		self.card_count = info.card_count
		self.cards = Uints(info.card_count)
		ffi.copy(self.cards, blob + info.cards, info.card_count * 4)
	end

	return self
end

do
	-- what the chains of one that wears them lie on, as Followers (cloth/followers.lua)
	local Wearer = {}
	Wearer.__index = Wearer
	-- {bone, bone, radius, radius}
	local BODY = {
		{"ValveBiped.Bip01_Head1", "ValveBiped.Bip01_Spine4", 0.05, 0.07},
		{"ValveBiped.Bip01_L_UpperArm", "ValveBiped.Bip01_R_UpperArm", 0.06, 0.06},
		{"ValveBiped.Bip01_Spine4", "ValveBiped.Bip01_Spine2", 0.09, 0.11},
	}

	-- entity is what has the hair
	function guides.NewWearer(self, entity)
		local description = self:GetDescription()
		local bounds = description.rest_bounds
		return setmetatable(
			{
				guides = self,
				entity = entity,
				center_x = (bounds[1] + bounds[4]) / 2,
				center_y = (bounds[2] + bounds[5]) / 2,
				center_z = (bounds[3] + bounds[6]) / 2,
				-- only what gets as far down as the neck
				has_body = bounds[2] < -0.02,
				radii = {},
				now = Doubles((#self.capsules + #(self.body or BODY)) * 6),
				before = Doubles((#self.capsules + #(self.body or BODY)) * 6),
			},
			Wearer
		)
	end

	-- the ends of the capsules of the body in the space of the hair. Returns how many
	local function add_body(self, instance, count)
		local parent = self.entity:GetParent()
		local animator = parent:IsValid() and parent.animator
		local rig = animator and animator:GetRig()

		if not rig then return count end

		local body = parent.transform:GetWorldMatrix()
		local m, w = instance.to_model, instance.next_matrix

		if self.guides.body then
			local world = rig.world

			for _, capsule in ipairs(self.guides.body) do
				local o = rig.bone_indices[capsule[1]:lower()]

				if o then
					o = o * 12

					for k = 0, 1 do
						local ax, ay, az = capsule[2 + k * 3], capsule[3 + k * 3], capsule[4 + k * 3]
						local x, y, z = body:TransformVectorUnpacked(
							world[o] * ax + world[o + 1] * ay + world[o + 2] * az + world[o + 3],
							world[o + 4] * ax + world[o + 5] * ay + world[o + 6] * az + world[o + 7],
							world[o + 8] * ax + world[o + 9] * ay + world[o + 10] * az + world[o + 11]
						)
						x, y, z = x - w[3], y - w[7], z - w[11]
						local to = count * 6 + k * 3
						self.now[to] = m[0] * x + m[1] * y + m[2] * z
						self.now[to + 1] = m[3] * x + m[4] * y + m[5] * z
						self.now[to + 2] = m[6] * x + m[7] * y + m[8] * z
					end

					count = count + 1
					self.radii[count] = self.radii[count] or {capsule[8], capsule[9]}
				end
			end

			return count
		end

		for _, capsule in ipairs(BODY) do
			local a, b = rig.bone_indices[capsule[1]:lower()], rig.bone_indices[capsule[2]:lower()]

			if a and b then
				for k = 0, 1 do
					local o = (k == 0 and a or b) * 12
					local x, y, z = body:TransformVectorUnpacked(rig.world[o + 3], rig.world[o + 7], rig.world[o + 11])
					x, y, z = x - w[3], y - w[7], z - w[11]
					local to = count * 6 + k * 3
					self.now[to] = m[0] * x + m[1] * y + m[2] * z
					self.now[to + 1] = m[3] * x + m[4] * y + m[5] * z
					self.now[to + 2] = m[6] * x + m[7] * y + m[8] * z
				end

				count = count + 1
				self.radii[count] = self.radii[count] or {capsule[3], capsule[4]}
			end
		end

		return count
	end

	-- as much smaller that no hair is in it at rest
	local function fit(self, count)
		local rest, inv_mass = self.guides.rest, self.guides.inv_mass

		for c = 1, count do
			local o, now, radii = c * 6 - 6, self.now, self.radii[c]
			local dx, dy, dz = now[o + 3] - now[o], now[o + 4] - now[o + 1], now[o + 5] - now[o + 2]
			local size = max(dx * dx + dy * dy + dz * dz, 1e-12)
			local too_much = 0

			for i = 0, #inv_mass - 1 do
				if inv_mass[i + 1] > 0 then
					local x, y, z = rest[i * 3 + 1] - now[o], rest[i * 3 + 2] - now[o + 1], rest[i * 3 + 3] - now[o + 2]
					local t = min(max((x * dx + y * dy + z * dz) / size, 0), 1)
					local distance = sqrt((x - dx * t) ^ 2 + (y - dy * t) ^ 2 + (z - dz * t) ^ 2)
					too_much = max(too_much, radii[1] + (radii[2] - radii[1]) * t + THICKNESS - distance)
				end
			end

			radii[1], radii[2] = max(radii[1] - too_much, 0), max(radii[2] - too_much, 0)
		end
	end

	-- frame is what Prepare of the instance returned, writes the first colliders of it and returns how many
	function Wearer:Apply(instance, frame)
		local now, before = self.now, self.before
		local count = 0

		for i, capsule in ipairs(self.guides.capsules) do
			for k = 1, 6 do
				now[i * 6 - 7 + k] = capsule[k]
			end

			self.radii[i] = self.radii[i] or {capsule[7], capsule[8]}
			count = i
		end

		if self.has_body then count = add_body(self, instance, count) end

		if not self.guides.body and self.fitted ~= count then
			fit(self, count)
			self.fitted = count
		end

		local colliders = instance:GetColliders()

		for i = 0, count * 2 - 1 do
			local o = i * 3
			local x, y, z = before[o], before[o + 1], before[o + 2]

			if instance.reset then
				before[o], before[o + 1], before[o + 2] = now[o], now[o + 1], now[o + 2]
			else
				before[o] = frame[0] * x + frame[1] * y + frame[2] * z + frame[3]
				before[o + 1] = frame[4] * x + frame[5] * y + frame[6] * z + frame[7]
				before[o + 2] = frame[8] * x + frame[9] * y + frame[10] * z + frame[11]
			end
		end

		for i = 1, count do
			local o = i * 6 - 6
			local radii = self.radii[i]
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
		for i = 0, count * 6 - 1 do
			before[i] = before[i] + (now[i] - before[i]) * instance.blend_end
		end

		return count
	end
end

return guides
