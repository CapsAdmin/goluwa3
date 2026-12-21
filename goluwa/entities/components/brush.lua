local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local Entity = import("goluwa/entities/entity.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local brush_geometry = import("goluwa/static_world/brush_geometry.lua")
local world_pack = import("goluwa/static_world/world_pack.lua")
local units = import("goluwa/static_world/units.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local static_world = import("goluwa/entities/components/static_world.lua")
local META = objects.CreateTemplate("brush")
META:StartStorable()
META:GetSet("Sides", nil, {Hidden = true})
META:GetSet("Collide", true, {callback = "OnShapeChanged"})
-- an edit that would leave the brush with more corners than this is refused: the cost of reshaping a brush grows
-- very fast with its corner count, and a shape that keeps gaining corners is one that has gone wrong
META:GetSet("MaxVertices", 64)
META:EndStorable()
local MATRIX_FIELDS = {}

for row = 0, 3 do
	for column = 0, 3 do
		list.insert(MATRIX_FIELDS, "m" .. row .. column)
	end
end

function META:GetSides()
	return self.sides and world_pack.PackSides(self.sides)
end

function META:SetSides(value)
	self.sides = world_pack.UnpackSides(value)
	self:OnShapeChanged()
end

function META:OnShapeChanged()
	self.corners = nil
	self.polygons = nil
	self.side_polygons = nil

	if self.sides and self.property_side_count ~= #self.sides then
		self.property_side_count = #self.sides
		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end

	objects.NotifyPropertyListeners(self, {var_name = "Size"})

	if self.world then self.world:MarkDirty(self) end
end

function META:CreateRecord()
	return {
		kind = "brush",
		spans = {},
		mins = Vec3(math.huge, math.huge, math.huge),
		maxs = Vec3(-math.huge, -math.huge, -math.huge),
	}
end

function META:UpdateRecord(record)
	record.sides = self.sides
	record.collide = self.Collide
end

function META:Attach()
	local world = static_world.Find(self.Owner)

	if world then
		self.world = world
		world:AddSource(self)
	end
end

function META:OnDeserialized()
	self.Owner:SetTransient(false)
	self:Attach()
end

function META:OnRemove()
	if self.world and self.world:IsValid() then self.world:RemoveSource(self) end
end

function META:GetPolygons()
	if self.polygons then return self.polygons end

	local polygons = {}
	local side_polygons = {}
	local inverse = self.Owner.transform:GetWorldMatrixInverse()

	for i, side in ipairs(self.sides) do
		local points = side.visible and brush_geometry.ClipSide(self.sides, i)

		if points then
			local vecs = side.vecs
			local polygon = Polygon3D.New()

			for j = 2, #points - 1 do
				for _, index in ipairs{1, j, j + 1} do
					local point = points[index]
					polygon:AddVertex{
						pos = inverse:TransformVector(units.PositionToEngine(point)),
						uv = Vec2(
							vecs[1] * point.x + vecs[2] * point.y + vecs[3] * point.z + vecs[4],
							vecs[5] * point.x + vecs[6] * point.y + vecs[7] * point.z + vecs[8]
						),
						texture_blend = 0,
					}
				end
			end

			local vertices = polygon:GetVertices()

			for k = 1, #vertices, 3 do
				local a, b, c = vertices[k], vertices[k + 1], vertices[k + 2]
				local normal = (c.pos - a.pos):Cross(b.pos - a.pos):GetNormalized()
				a.normal, b.normal, c.normal = normal, normal, normal
			end

			polygon:BuildBoundingBox()
			polygon:BuildTangents()
			polygon:Upload(nil)
			list.insert(polygons, polygon)
			side_polygons[i] = polygon
		end
	end

	self.polygons = polygons
	self.side_polygons = side_polygons
	return polygons
end

function META:GetSidePolygon(index)
	self:GetPolygons()
	return self.side_polygons[index]
end

-- the corners of every side, false for a side that is clipped away entirely. Kept until the shape changes
local function get_corners(self)
	local cache = self.corners

	if cache and cache.sides == self.sides then return cache end

	cache = {sides = self.sides}

	for i = 1, #self.sides do
		cache[i] = brush_geometry.ClipSide(self.sides, i) or false
	end

	self.corners = cache
	return cache
end

function META:GetSideCorners(index)
	return get_corners(self)[index] or nil
end

function META:GetSideCenter(index)
	local corners = get_corners(self)[index]

	if not corners then return self.sides[index].normal * self.sides[index].dist end

	local center = Vec3(0, 0, 0)

	for _, point in ipairs(corners) do
		center = center + point
	end

	return center / #corners
end

function META:GetVisibleSideCount()
	local count = 0
	local corners = get_corners(self)

	for i = 1, #self.sides do
		if corners[i] then count = count + 1 end
	end

	return count
end

function META:SetSideDist(index, dist)
	local side = self.sides[index]
	local previous = side.dist

	if math.abs(dist - previous) < 0.0001 then return true end

	local vertex_count = #self:GetVertices()
	side.dist = dist
	self.corners = nil

	-- a side pushed out past where its neighbours meet has no face left, and neither has a brush with too few
	if not self:GetSideCorners(index) or self:GetVisibleSideCount() < 4 then
		side.dist = previous
		self.corners = nil
		return false
	end

	local new_count = #self:GetVertices()

	if new_count > self.MaxVertices and new_count > vertex_count then
		side.dist = previous
		self.corners = nil
		return false, "vertex_limit"
	end

	self:OnShapeChanged()
	return true
end

do
	local MERGE_DISTANCE = 0.05
	local PLANE_EPSILON = 0.05
	-- how far off a plane a point may be and still count as on it when a shape is built around points. It is far
	-- below the distance at which corners are merged: a side that misses one of its own corners by more than that
	-- splits the corner into several, a little apart, and each reshape would then be built around more points
	local HULL_EPSILON = 1e-5
	-- three points make a plane unless they are in a line: the sine of the angle between them, and a floor on the
	-- size of the triangle. Small triangles do count, a shape with one left out is no longer closed
	local MIN_SINE = 1e-4
	local SAME_PLANE_COSINE = 1 - 1e-9
	local SAME_PLANE_DISTANCE = 1e-3
	local MIN_CROSS_LENGTH = 1e-6

	local function add_vertices(vertices, corners)
		for _, point in ipairs(corners) do
			local found = false

			for _, vertex in ipairs(vertices) do
				if
					math.abs(vertex.x - point.x) < MERGE_DISTANCE and
					math.abs(vertex.y - point.y) < MERGE_DISTANCE and
					math.abs(vertex.z - point.z) < MERGE_DISTANCE
				then
					found = true

					break
				end
			end

			if not found then vertices[#vertices + 1] = point end
		end

		return vertices
	end

	-- the brush's corners: where its sides' outlines meet. They are read off the sides as they are clipped by each
	-- other and not from where any three planes cross, since sides that are almost in one plane cross each other
	-- anywhere on it, which would give corners in the middle of a face
	function META:GetVertices()
		local corners = get_corners(self)
		local vertices = {}

		for i = 1, #self.sides do
			if corners[i] then add_vertices(vertices, corners[i]) end
		end

		return vertices
	end

	-- drops the sides that the others clip away entirely. Returns what is left and its corners
	local function drop_hidden(sides)
		local kept = {}
		local vertices = {}

		for i = 1, #sides do
			local corners = brush_geometry.ClipSide(sides, i)

			if corners then
				kept[#kept + 1] = sides[i]
				add_vertices(vertices, corners)
			end
		end

		return kept, vertices
	end

	-- makes the brush the convex shape around the points. Returns false when they do not make a solid, and
	-- false, "vertex_limit" when the shape would have more corners than MaxVertices
	function META:RebuildFromPoints(points, templates, required)
		-- points that would be merged into one corner afterwards are one point here as well
		points = add_vertices({}, points)
		local count = #points

		if count > self.MaxVertices and count > #self:GetVertices() then
			return false, "vertex_limit"
		end

		local sides = {}
		local seen = {}
		local on_plane = {}
		local xs, ys, zs = {}, {}, {}

		for i, point in ipairs(points) do
			xs[i], ys[i], zs[i] = point.x, point.y, point.z
		end

		for a = 1, count - 2 do
			for b = a + 1, count - 1 do
				local abx, aby, abz = xs[b] - xs[a], ys[b] - ys[a], zs[b] - zs[a]
				local ab_length = math.sqrt(abx * abx + aby * aby + abz * abz)

				for c = b + 1, count do
					local acx, acy, acz = xs[c] - xs[a], ys[c] - ys[a], zs[c] - zs[a]
					local nx, ny, nz = aby * acz - abz * acy, abz * acx - abx * acz, abx * acy - aby * acx
					local length = math.sqrt(nx * nx + ny * ny + nz * nz)

					if
						length > MIN_CROSS_LENGTH and
						length > MIN_SINE * ab_length * math.sqrt(acx * acx + acy * acy + acz * acz)
					then
						nx, ny, nz = nx / length, ny / length, nz / length
						local dist = nx * xs[a] + ny * ys[a] + nz * zs[a]
						local above, below = false, false
						local on_count = 0
						local on_min, on_max = 0, 0

						for k = 1, count do
							local d = nx * xs[k] + ny * ys[k] + nz * zs[k] - dist

							if d > HULL_EPSILON then
								above = true
							elseif d < -HULL_EPSILON then
								below = true
							else
								on_count = on_count + 1
								on_plane[on_count] = k
								on_min, on_max = math.min(on_min, d), math.max(on_max, d)
							end

							if above and below then break end
						end

						if not (above and below) and (above or below) then
							local normal = Vec3(nx, ny, nz)
							-- the plane is moved out to its outermost point, so it cuts none of them off
							dist = dist + (above and on_min or on_max)

							if above then normal, dist = normal * -1, -dist end

							local key = table.concat(on_plane, ",", 1, on_count)
							local duplicate = seen[key]
							seen[key] = true

							-- the same plane found again through other points of it, a hair off
							for _, side in ipairs(sides) do
								if duplicate then break end

								if
									side.normal:Dot(normal) > SAME_PLANE_COSINE and
									math.abs(side.dist - dist) < SAME_PLANE_DISTANCE
								then
									duplicate = true
									side.dist = math.max(side.dist, dist)
								end
							end

							if not duplicate then
								local template, best = templates[1], -math.huge

								for _, candidate in ipairs(templates) do
									local facing = normal:Dot(candidate.normal)

									if facing > best then template, best = candidate, facing end
								end

								local side = table.copy(template)
								side.normal, side.dist = normal, dist
								list.insert(sides, side)
							end
						end
					end
				end
			end
		end

		if #sides < 4 then return false end

		for _, point in ipairs(required) do
			local touching = 0

			for _, side in ipairs(sides) do
				if math.abs(side.normal:Dot(point) - side.dist) < PLANE_EPSILON * 2 then
					touching = touching + 1
				end
			end

			if touching < 3 then return false end
		end

		local vertices
		sides, vertices = drop_hidden(sides)

		if #sides < 4 then return false end

		if #vertices > self.MaxVertices and #vertices > #self:GetVertices() then
			return false, "vertex_limit"
		end

		local changed = #sides ~= #self.sides

		for i = 1, #sides do
			local old = self.sides[i]

			if
				changed or
				(
					old.normal - sides[i].normal
				):GetLength() > 0.0001 or
				math.abs(old.dist - sides[i].dist) > 0.0001
			then
				changed = true

				break
			end
		end

		if changed then
			self.sides = sides
			self:OnShapeChanged()
		end

		return true
	end
end

do
	local function get_bounds(brush)
		local min = Vec3(math.huge, math.huge, math.huge)
		local max = Vec3(-math.huge, -math.huge, -math.huge)
		local vertices = brush:GetVertices()

		for _, vertex in ipairs(vertices) do
			min.x, min.y, min.z = math.min(min.x, vertex.x), math.min(min.y, vertex.y), math.min(min.z, vertex.z)
			max.x, max.y, max.z = math.max(max.x, vertex.x), math.max(max.y, vertex.y), math.max(max.z, vertex.z)
		end

		return min, max, vertices
	end

	-- the size of the brush's bounding box in meters on the engine axes
	function META:GetSize()
		local min, max = get_bounds(self)
		local size = max - min
		return Vec3(size.y, size.z, size.x) * units.meters
	end

	-- stretches the brush about the center of its bounding box so the box gets this size
	function META:SetSize(size)
		local min, max, vertices = get_bounds(self)
		local center = (min + max) / 2
		local old = max - min
		local new = Vec3(size.z, size.x, size.y) / units.meters
		local points = {}

		for i, vertex in ipairs(vertices) do
			points[i] = Vec3(
				center.x + (vertex.x - center.x) * math.max(new.x, 1) / math.max(old.x, 1),
				center.y + (vertex.y - center.y) * math.max(new.y, 1) / math.max(old.y, 1),
				center.z + (vertex.z - center.z) * math.max(new.z, 1) / math.max(old.z, 1)
			)
		end

		return self:RebuildFromPoints(points, self.sides, {})
	end
end

do
	local DEFAULT_VECS = {
		x = {0, 1 / 256, 0, 0, 0, 0, -1 / 256, 0},
		y = {1 / 256, 0, 0, 0, 0, 0, -1 / 256, 0},
		z = {1 / 256, 0, 0, 0, 0, -1 / 256, 0, 0},
	}

	function META:SetSideMaterial(index, texname)
		local side = self.sides[index]
		local old = side.texname
		side.texname = texname

		if not side.vecs then
			local normal = side.normal
			local ax, ay, az = math.abs(normal.x), math.abs(normal.y), math.abs(normal.z)
			side.vecs = table.copy(DEFAULT_VECS[ax >= ay and ax >= az and "x" or ay >= az and "y" or "z"])
		end

		self:OnShapeChanged()
		objects.NotifyPropertyListeners(self, {var_name = "Material " .. index}, old, texname)
	end

	local function side_property(index)
		return {
			var_name = "Material " .. index,
			type = "string",
			asset = "materials",
			category = "Materials",
			default = "",
			get = function(brush)
				local texname = brush.sides[index].texname
				return texname and "materials/" .. texname .. ".vmt" or ""
			end,
			set = function(brush, path)
				brush:SetSideMaterial(index, path:match("^materials/(.*)%.vmt$") or path)
			end,
		}
	end

	function META:GetDynamicProperties()
		local properties = {
			{
				var_name = "Size",
				type = "vec3",
				category = "Shape",
				get = function(brush)
					return brush:GetSize()
				end,
				set = function(brush, size)
					brush:SetSize(size)
				end,
			},
			{
				var_name = "Set all",
				type = "action",
				button_text = "Pick material",
				category = "Materials",
				action = function(brush)
					event.Call(
						"PickObject",
						"asset",
						function(path)
							local texname = path:match("^materials/(.*)%.vmt$")

							for i = 1, #brush.sides do
								brush:SetSideMaterial(i, texname)
							end
						end,
						{category = "materials"}
					)
				end,
			},
		}

		for i = 1, #self.sides do
			properties[#properties + 1] = side_property(i)
		end

		return properties
	end
end

function META:Recenter()
	local sum = Vec3(0, 0, 0)
	local count = 0

	for i = 1, #self.sides do
		for _, point in ipairs(self:GetSideCorners(i) or {}) do
			sum = sum + point
			count = count + 1
		end
	end

	if count == 0 then return end

	local transform = self.Owner.transform
	local delta = units.PositionToEngine(sum / count) - transform:GetWorldPosition()
	transform:SetPosition(transform:GetPosition() + delta)
	self.last_matrix = transform:GetWorldMatrix():Copy()
	self.polygons = nil
	self.side_polygons = nil
end

function META:Activate()
	if self.active then return end

	self.active = true
	self.last_matrix = self.Owner.transform:GetWorldMatrix():Copy()
	self:AddGlobalEvent("Update")
end

function META:OnUpdate()
	local matrix = self.Owner.transform:GetWorldMatrix()
	local last = self.last_matrix
	local moved = false

	for _, field in ipairs(MATRIX_FIELDS) do
		if matrix[field] ~= last[field] then
			moved = true

			break
		end
	end

	if not moved then return end

	local inverse = last:GetInverse()
	local reference_z = Vec3(0, 0, 1)
	local reference_x = Vec3(1, 0, 0)

	local function carry(point)
		return units.PositionFromEngine(matrix:TransformVector(inverse:TransformVector(units.PositionToEngine(point))))
	end

	for _, side in ipairs(self.sides) do
		local normal = side.normal
		local origin = normal * side.dist
		local u = normal:GetCross(math.abs(normal.z) < 0.9 and reference_z or reference_x):GetNormalized() * 64
		local v = normal:GetCross(u):GetNormalized() * 64
		local a, b, c = carry(origin), carry(origin + u), carry(origin + v)
		local new_normal = (b - a):GetCross(c - a):GetNormalized()

		if new_normal:Dot(carry(origin + normal) - a) < 0 then
			new_normal = new_normal * -1
		end

		side.normal, side.dist = new_normal, new_normal:Dot(a)
	end

	self.last_matrix = matrix:Copy()
	self:OnShapeChanged()
end

do
	local FACES = {
		{Vec3(1, 0, 0), "x", 1, {0, 1, 0}, {0, 0, -1}},
		{Vec3(-1, 0, 0), "x", -1, {0, 1, 0}, {0, 0, -1}},
		{Vec3(0, 1, 0), "y", 1, {1, 0, 0}, {0, 0, -1}},
		{Vec3(0, -1, 0), "y", -1, {1, 0, 0}, {0, 0, -1}},
		{Vec3(0, 0, 1), "z", 1, {1, 0, 0}, {0, -1, 0}},
		{Vec3(0, 0, -1), "z", -1, {1, 0, 0}, {0, -1, 0}},
	}

	function META.CreateBox(parent, min, max, texname)
		local sides = {}

		for i, face in ipairs(FACES) do
			local axis, sign = face[2], face[3]
			local u, v = face[4], face[5]
			sides[i] = {
				normal = face[1]:Copy(),
				dist = sign == 1 and max[axis] or -min[axis],
				texname = texname,
				vecs = {
					u[1] / 256,
					u[2] / 256,
					u[3] / 256,
					0,
					v[1] / 256,
					v[2] / 256,
					v[3] / 256,
					0,
				},
				visible = true,
			}
		end

		return META.Create(parent, sides, "brush")
	end
end

-- a brush entity with these sides (Source units, world space) under parent, its transform at the center of its faces
function META.Create(parent, sides, name)
	local entity = Entity.New{Name = name, Parent = parent}
	entity:AddComponent("transform")
	entity:SetTransient(false)
	local brush = entity:AddComponent("brush")
	brush.sides = sides
	brush:Recenter()
	brush:Attach()
	return entity
end

-- subtracts this brush from every brush of its static world that it overlaps: each one is replaced by the convex
-- pieces left of it. Returns {{target = entity, pieces = {entity, ...}}, ...}, the targets are left to the caller
function META:Carve()
	local world = self.world or static_world.Find(self.Owner)
	local min, max = Vec3(math.huge, math.huge, math.huge), Vec3(-math.huge, -math.huge, -math.huge)

	for _, vertex in ipairs(self:GetVertices()) do
		min.x, min.y, min.z = math.min(min.x, vertex.x), math.min(min.y, vertex.y), math.min(min.z, vertex.z)
		max.x, max.y, max.z = math.max(max.x, vertex.x), math.max(max.y, vertex.y), math.max(max.z, vertex.z)
	end

	local results = {}

	for _, component in ipairs(list.copy(world.source_list)) do
		local record = world.records[component]

		if
			component ~= self and
			component.Type == "brush" and
			world.sources[component] and
			not (
				record and
				(
					record.mins.x > max.x or
					record.mins.y > max.y or
					record.mins.z > max.z or
					record.maxs.x < min.x or
					record.maxs.y < min.y or
					record.maxs.z < min.z
				)
			)
		then
			local pieces = brush_geometry.Subtract(component.sides, self.sides)

			if pieces then
				local target = component.Owner
				local created = {}

				for i, sides in ipairs(pieces) do
					created[i] = META.Create(target:GetParent(), sides, target:GetName())
					created[i].brush:SetCollide(component.Collide)
				end

				results[#results + 1] = {target = target, pieces = created}
			end
		end
	end

	return results
end

return META:Register()
