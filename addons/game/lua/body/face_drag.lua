local flex_drag = import("goluwa/render3d/animation/flex_drag.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- drags a place on a face to change its shape: finds which of the sliders of the build (face_shapes.lua) have to change, and by how much, for that
-- place to get to where it is pulled, as flex_drag.lua does it with expressions. The live face says what each slider does to the place, and
-- shows the build that comes out some frames later. What is missing then is what is solved for the next time, so it gets there
-- although what a slider does changes on the way.
-- To turn it as well there is a ring of places on the skin around it, which should keep their shape and only turn. An eye is only such a ring
local face_drag = {}
-- a slider that moves the place less than this share of what it moves the most on the head is one for somewhere else
local LEAST_HERE = 0.25
-- the same against the slider that moves the place the most
local LEAST_SHARE = 0.08
-- one that moves the place less than this all the way is left out, in millimeters
local LEAST_REACH = 0.3
-- what it costs to use a slider against a flex, which are not to be seen when they are not needed. The shape may be a mix of many
local COST = 0.1
-- how much more it costs to use a slider that moves all of the head as far as the place, than one that only moves the place
local WIDE_COST = 12
-- how much of its range a slider moves at most from what is seen
local MOST_AT_ONCE = 0.35
-- how many millimeters further off a single slider may stay for each that it costs less
local SINGLE_COST = 0.4
-- how many places there are in a ring, how far they are to the side and up from its middle in meters in the world, and how much all of them count
-- against the place itself
local RING, RING_SIZE, EYE_SIZE, RING_WEIGHT = 12, {0.015, 0.015}, {0.018, 0.012}, 1.5
-- how much more it counts where an eye is than where a place is, as what moves all of it moves much of the face
local EYE_WEIGHT = 2
-- fewer than this say nothing about how it is turned
local LEAST_RING = 4
local Place = {}
Place.__index = Place

local function dot(a, b)
	local sum = 0

	for i = 1, #a do
		sum = sum + a[i] * b[i]
	end

	return sum
end

local function new(dressed)
	return setmetatable(
		{
			dressed = dressed,
			live = dressed.live,
			angle = 0,
			jobs = {},
			build = dressed.look.build,
		},
		Place
	)
end

local function add_point(self, hit)
	local place = flex_drag.FromHit(hit, true)

	if not place then return end

	self.rig = place.rig
	return {place = place, skin = hit.poly.Skin, source = hit.poly.SkinSource}
end

-- the place on the face of an entity with a dressed_body that a hit of raycast.lua is on, or nil if there is none or it has no live face yet
function face_drag.FromHit(dressed, hit)
	if not dressed.live then return end

	local self = new(dressed)
	self.point = add_point(self, hit)

	if not self.point then return end

	self:Ask()
	return self
end

-- the eye that a hit is on, seen from origin
function face_drag.FromEye(dressed, hit, origin)
	local rig = dressed.Owner.animator:GetRig()

	if not dressed.live or not rig then return end

	local world, middle, nearest = dressed.Owner.transform:GetWorldMatrix(), nil, math.huge

	for _, eye in ipairs(rig.skeleton.Eyes or {}) do
		local o = rig.bone_indices[eye.name] * 12
		local at = Vec3(
			world:TransformVectorUnpacked(rig.world[o + 3], rig.world[o + 7], rig.world[o + 11])
		)
		local far = (at - hit.position):GetLength()

		if far < nearest then middle, nearest = at, far end
	end

	if not middle then return end

	local self = new(dressed)
	self.is_eye = true

	if not self:AddRing(middle, origin, EYE_SIZE) then return end

	return self
end

-- finds the places on the skin around a position in the world as they are seen from origin. Returns false if there are not enough
function Place:AddRing(middle, origin, size)
	local owner = self.dressed.Owner
	local forward = (middle - origin):GetNormalized()
	local right = forward:GetCross(Vec3(0, 1, 0)):GetNormalized()
	local up = right:GetCross(forward)
	local ring = {}

	for i = 1, RING do
		local angle = i / RING * math.pi * 2
		local to = middle + right * (math.cos(angle) * size[1]) + up * (math.sin(angle) * size[2])

		for _, hit in ipairs(
			raycast.Cast(
				origin,
				(to - origin):GetNormalized(),
				10,
				function(entity)
					while entity:IsValid() do
						if entity == owner then return true end

						entity = entity:GetParent()
					end

					return false
				end
			)
		) do
			local material = hit.primitive.material

			-- the skin below the brows and the lashes, but not what is behind an eye
			if material and material.eye_config then break end

			if material and material.Name == "body/head_skin" then
				ring[#ring + 1] = add_point(self, hit)

				break
			end
		end
	end

	if #ring < LEAST_RING then return false end

	self.ring = ring
	local x, y, z = self:Get()

	for _, point in ipairs(ring) do
		local px, py, pz = self:GetPoint(point)
		point.x, point.y, point.z = px - x, py - y, pz - z
	end

	self:Ask()
	return true
end

function Place:GetPoints()
	local points = {self.point}

	for _, point in ipairs(self.ring or {}) do
		points[#points + 1] = point
	end

	return points
end

-- asks what the sliders do to all the places. Those of before stay until it is known
function Place:Ask()
	self:Cancel()
	local points, by_mesh, meshes = self:GetPoints(), {}, {}

	for _, point in ipairs(points) do
		local asked = by_mesh[point.source]

		if not asked then
			asked = {vertices = {}, points = {}}
			by_mesh[point.source] = asked
			meshes[#meshes + 1] = point.source
		end

		point.ways = nil
		table.insert(asked.points, point)

		for _, corner in ipairs(point.place.corners) do
			table.insert(asked.vertices, corner.vertex)
		end
	end

	local left, by_key, sliders = #meshes, {}, {}

	for i, mesh in ipairs(meshes) do
		local asked = by_mesh[mesh]
		self.jobs[i] = self.live:Probe(
			mesh,
			asked.vertices,
			self.build,
			function(found)
				self.jobs[i] = nil
				left = left - 1

				for _, slider in ipairs(found or {}) do
					local known = by_key[slider.key]

					if not known then
						known = {
							key = slider.key,
							value = slider.value,
							low = slider.low,
							high = slider.high,
							sides = {},
						}
						by_key[slider.key] = known
						sliders[#sliders + 1] = known
					end

					for _, name in ipairs{"up", "down"} do
						local tried = slider[name]

						if tried then
							local side = known.sides[name] or {most = tried.most, mean = tried.mean, ways = {}}
							known.sides[name] = side

							for k, point in ipairs(asked.points) do
								local o = k * 3 - 3
								local x, y, z = point.place:GetWay{tried.ways[o + 1], tried.ways[o + 2], tried.ways[o + 3]}
								side.ways[point] = {x * 1000, y * 1000, z * 1000}
							end
						end
					end
				end

				if left == 0 then self.sliders = self:Pick(sliders, points) end
			end
		)
	end
end

local NOWHERE = {0, 0, 0}

-- those that are for this place, the one that moves it the most first. Each gets far, how many millimeters it moves it all the way, and way, where to
function Place:Pick(sliders, points)
	local out = {}

	for _, slider in ipairs(sliders) do
		local here = 0

		for name, side in pairs(slider.sides) do
			local reach = name == "up" and slider.high - slider.value or slider.low - slider.value
			slider.cost = 1 + WIDE_COST * side.mean / side.most

			for _, point in ipairs(points) do
				local way = side.ways[point] or NOWHERE
				local far = math.sqrt(dot(way, way))
				here = math.max(here, far / 1000 / side.most)

				if far * math.abs(reach) > (slider.far or LEAST_REACH) then
					slider.far = far * math.abs(reach)
					slider.way = {way[1] * reach, way[2] * reach, way[3] * reach}
				end
			end
		end

		if slider.far and here > LEAST_HERE then
			-- one that moves another place more is rather for that one
			slider.cost = slider.cost / here ^ 2
			out[#out + 1] = slider
		end
	end

	-- one for a small part of the face before one for all of it that moves the place as far
	table.sort(out, function(a, b)
		return a.far / a.cost > b.far / b.cost
	end)

	while
		out[2] and
		out[#out].far / out[#out].cost < out[1].far / out[1].cost * LEAST_SHARE
	do
		table.remove(out)
	end

	return out
end

-- nobody waits for what the sliders do there
function Place:Cancel()
	for i, job in pairs(self.jobs) do
		self.live:CancelProbe(job)
		self.jobs[i] = nil
	end
end

function Place:GetPoint(point)
	point.place:SetSource(self.rig:GetVertexSource(point.skin) or point.source)
	return point.place:Get()
end

-- where it is in the model, on the face that is seen. That of an eye is the middle of what is around it
function Place:Get()
	if self.point then return self:GetPoint(self.point) end

	local x, y, z = 0, 0, 0

	for _, point in ipairs(self.ring) do
		local px, py, pz = self:GetPoint(point)
		x, y, z = x + px / #self.ring, y + py / #self.ring, z + pz / #self.ring
	end

	return x, y, z
end

-- false as soon as the model is another one
function Place:IsValid()
	return self.dressed:IsValid() and
		self.dressed.live == self.live and
		self.dressed.Owner.animator:GetRig() == self.rig
end

-- how far it should be turned from how it was, in radians and clockwise for who looks at it from origin in the world, which is where the places around it
-- are looked for the first time. Returns false if there are none
function Place:Turn(angle, origin)
	if not self.ring then
		local at = self.dressed.Owner.transform:GetWorldMatrix():TransformVector(Vec3(self:Get()))

		if not self:AddRing(at, origin, RING_SIZE) then return false end
	end

	self.angle = angle
	return true
end

-- where the places around it are in the model, and where they should be if it was at x, y, z: lists of {from, to}. dx, dy, dz is the direction it is
-- seen in
function Place:GetRing(x, y, z, dx, dy, dz)
	local out, axis = {}, Vec3(dx, dy, dz)
	local sin, cos = math.sin(self.angle), math.cos(self.angle)

	for i, point in ipairs(self.ring or {}) do
		local offset = Vec3(point.x, point.y, point.z)
		local turned = offset * cos + axis:GetCross(offset) * sin + axis * (
				axis:Dot(offset) * (
					1 - cos
				)
			)
		out[i] = {Vec3(self:GetPoint(point)), Vec3(x, y, z) + turned}
	end

	return out
end

-- moves the sliders so that the place gets next to x, y, z in the model, turned as Turn says. How far it is along the direction dx, dy, dz, which is the
-- one it is seen in, does not matter. Call it again as long as it is held: it gets closer each time. With is_single only the slider that gets the
-- closest is used
function Place:Pull(x, y, z, dx, dy, dz, is_single)
	if not self.sliders then return end

	-- two directions across the one it is seen in
	local axis = Vec3(dx, dy, dz)
	local right = axis:GetCross(math.abs(dy) < 0.9 and Vec3(0, 1, 0) or Vec3(1, 0, 0)):GetNormalized()
	local up = right:GetCross(axis)
	local px, py, pz = self:Get()
	local weight = self.ring and RING_WEIGHT / math.sqrt(#self.ring) or 0

	-- how far to go for the place and then for each of those around it against the place, in millimeters
	local function add(out, x, y, z, weight)
		out[#out + 1] = (x * right.x + y * right.y + z * right.z) * weight
		out[#out + 1] = (x * up.x + y * up.y + z * up.z) * weight
	end

	local own = self.is_eye and EYE_WEIGHT or 1
	local goal = {}
	add(goal, x - px, y - py, z - pz, 1000 * own)

	for _, pair in ipairs(self:GetRing(px, py, pz, dx, dy, dz)) do
		local off = pair[2] - pair[1]
		add(goal, off.x, off.y, off.z, 1000 * weight)
	end

	local function get_column(side)
		local out, middle = {}, self.point and (side.ways[self.point] or NOWHERE)

		if not middle then
			middle = {0, 0, 0}

			for _, point in ipairs(self.ring) do
				local way = side.ways[point] or NOWHERE

				for i = 1, 3 do
					middle[i] = middle[i] + way[i] / #self.ring
				end
			end
		end

		add(out, middle[1], middle[2], middle[3], own)

		for _, point in ipairs(self.ring or {}) do
			local way = side.ways[point] or NOWHERE
			add(out, way[1] - middle[1], way[2] - middle[2], way[3] - middle[3], weight)
		end

		return out
	end

	-- of the face that is seen, not of the last one that was asked for
	local shown = self.live:GetShown()
	local columns, now, low, high, costs = {}, {}, {}, {}, {}

	for i, slider in ipairs(self.sliders) do
		local value = shown[slider.key] or slider.value
		now[i] = value - slider.value
		local best, best_gain

		-- up and down are not the same way, and it is on one side of where it started or goes to the one that helps more
		for name, side in pairs(slider.sides) do
			local sign = name == "up" and 1 or -1
			local column = get_column(side)
			local gain = now[i] * sign > 0.001 and math.huge or dot(column, goal) * sign

			if not best or gain > best_gain then best, best_gain = column, gain end
		end

		columns[i], costs[i] = best, slider.cost * COST
		local most = (slider.high - slider.low) * MOST_AT_ONCE
		low[i] = math.max(slider.low - slider.value, now[i] - most)
		high[i] = math.min(slider.high - slider.value, now[i] + most)
	end

	local amounts

	if is_single then
		-- from where it was without any of them
		for i, column in ipairs(columns) do
			for k = 1, #goal do
				goal[k] = goal[k] + column[k] * now[i]
			end
		end

		local best, best_left, best_amount = nil, math.huge, 0

		for i, column in ipairs(columns) do
			local square = dot(column, column)
			local amount = math.clamp(square > 0 and dot(column, goal) / square or 0, low[i], high[i])
			local left = 0

			for k = 1, #goal do
				left = left + (goal[k] - column[k] * amount) ^ 2
			end

			-- one for this place before one that gets a little closer but is for another
			left = math.sqrt(left) + SINGLE_COST * self.sliders[i].cost

			-- stays with the one it has when others are as good
			if self.sliders[i].key == self.single then left = left * 0.85 - 0.3 end

			if left < best_left then best, best_left, best_amount = i, left, amount end
		end

		self.single = best and self.sliders[best].key
		amounts = {}

		for i in ipairs(columns) do
			amounts[i] = i == best and best_amount or 0
		end
	else
		amounts = flex_drag.SolveMany(columns, goal, now, low, high, costs)
	end

	local build, values = self.dressed.look.build, nil

	for i, slider in ipairs(self.sliders) do
		local value = slider.value + amounts[i]
		slider.now = value

		if math.abs(value - (build[slider.key] or slider.value)) > 0.002 then
			values = values or {}
			values[slider.key] = value
		end
	end

	if values then self.dressed:ChangeBuilds(values) end

	return px, py, pz
end

return face_drag
