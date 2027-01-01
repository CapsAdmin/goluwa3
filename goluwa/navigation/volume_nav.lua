local physics = PHYSICS_STATE and
	import("goluwa/physics/worker.lua").physics or
	import("goluwa/physics.lua")
local fluid = import("goluwa/physics/fluid.lua")
local get_time = import("goluwa/bindings/time.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local grid_nav = import("goluwa/navigation/grid_nav.lua")
-- pathfinding through open space, for what flies or swims: no baked data, a grid of cubes (twice the agent's radius,
-- at least MIN_CELL, or bigger when asked) of which a search only looks at those it reaches. A cube is in the agent's medium when its
-- middle is: "air" above any water, "water" under the surface, both by the agent's radius. Steps between the middles
-- are swept with the agent's radius when a search first takes them (lazily: a step found blocked looks for another
-- way into its cube from those already reached), the answers kept until a static body changes or CacheLifetime
-- passes. Only static bodies are swept, as GridNav probes them. The path found is pulled tight with sweeps
local volume_nav = {}
volume_nav.__index = volume_nav
volume_nav.CacheLifetime = 60
volume_nav.QueueSearch = grid_nav.QueueSearch
local MIN_CELL = 1
local HEURISTIC_WEIGHT = 1.5
local OFFSET = 4096
local SPAN = 8192
local DIRS = {}
-- the direction index of an offset, (dx + 1) * 9 + (dy + 1) * 3 + dz + 2
local DIR_INDEX = {}

for dx = -1, 1 do
	for dy = -1, 1 do
		for dz = -1, 1 do
			if dx ~= 0 or dy ~= 0 or dz ~= 0 then
				DIRS[#DIRS + 1] = {dx, dy, dz, math.sqrt(dx * dx + dy * dy + dz * dz)}
				DIR_INDEX[(dx + 1) * 9 + (dy + 1) * 3 + dz + 2] = #DIRS
			end
		end
	end
end

local sweep_from, sweep_delta = Vec3(), Vec3()
local shared = {}

local function cell_key(ix, iy, iz)
	return ((ix + OFFSET) * SPAN + (iy + OFFSET)) * SPAN + (iz + OFFSET)
end

function volume_nav.New(radius, medium, cell)
	return setmetatable(
		{
			kind = "volume",
			agent = {radius, medium, cell},
			radius = radius,
			medium = medium,
			cell = math.max(MIN_CELL, radius * 2, cell or 0),
			max_nodes = 3000,
			inside = {},
			edges = {},
			built = get_time(),
			static_version = RigidBody.StaticVersion,
		},
		volume_nav
	)
end

-- cell, when given and bigger than the agent, makes a coarser grid: quicker round big things, blind to narrow gaps
function volume_nav.Get(radius, medium, cell)
	local key = radius .. ":" .. medium .. ":" .. (cell or 0)
	local nav = shared[key]

	if not nav then
		nav = volume_nav.New(radius, medium, cell)
		shared[key] = nav
	end

	return nav
end

function volume_nav:Invalidate()
	self.inside = {}
	self.edges = {}
	self.built = get_time()
	self.static_version = RigidBody.StaticVersion
end

-- whether a point is in the medium, margin inside it
function volume_nav:InMedium(x, y, z, margin)
	local depth = fluid.HasRegions() and fluid.GetDepth(x, y, z)

	if self.medium == "water" then return depth ~= nil and depth > margin end

	return not depth or depth < -margin
end

function volume_nav:IsCellInMedium(ix, iy, iz)
	local key = cell_key(ix, iy, iz)
	local inside = self.inside[key]

	if inside == nil then
		local cell = self.cell
		inside = self:InMedium(ix * cell, iy * cell, iz * cell, self.radius)
		self.inside[key] = inside
	end

	return inside
end

function volume_nav:GetCell(x, y, z)
	local cell = self.cell
	return math.floor(x / cell + 0.5),
	math.floor(y / cell + 0.5),
	math.floor(z / cell + 0.5)
end

local function swept_clear(radius, x0, y0, z0, x1, y1, z1)
	sweep_from.x, sweep_from.y, sweep_from.z = x0, y0, z0
	sweep_delta.x, sweep_delta.y, sweep_delta.z = x1 - x0, y1 - y0, z1 - z0
	return not physics.Sweep(sweep_from, sweep_delta, radius, nil, nil, grid_nav.LevelOptions)
end

-- a straight way between two points: nothing in it and its middle in the medium
function volume_nav:WorldEdgeClear(x0, y0, z0, x1, y1, z1)
	return self:InMedium((x0 + x1) * 0.5, (y0 + y1) * 0.5, (z0 + z1) * 0.5, 0) and
		swept_clear(self.radius, x0, y0, z0, x1, y1, z1)
end

-- the start and the goal are where they are, not at their cube's middle, so their steps are not kept, and they are
-- swept thinner: an agent up against something would otherwise find every way out of where it is blocked
local function edge_clear(nav, a, b)
	if a.exact or b.exact then
		return nav:InMedium((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, (a.z + b.z) * 0.5, 0) and
			swept_clear(nav.radius * 0.5, a.x, a.y, a.z, b.x, b.y, b.z)
	end

	local from, to = a, b

	if b.key < a.key then from, to = b, a end

	local key = from.key * 32 + DIR_INDEX[(
			to.ix - from.ix + 1
		) * 9 + (
			to.iy - from.iy + 1
		) * 3 + to.iz - from.iz + 2]
	local clear = nav.edges[key]

	if clear == nil then
		clear = swept_clear(nav.radius, from.x, from.y, from.z, to.x, to.y, to.z)
		nav.edges[key] = clear
	end

	return clear
end

local function heap_push(heap, f, id)
	local n = #heap + 1
	heap[n] = {f, id}

	while n > 1 do
		local p = math.floor(n / 2)

		if heap[p][1] <= heap[n][1] then break end

		heap[p], heap[n] = heap[n], heap[p]
		n = p
	end
end

local function heap_pop(heap)
	local top = heap[1]
	local last = table.remove(heap)
	local n = #heap

	if n == 0 then return top end

	heap[1] = last
	local i = 1

	while true do
		local l, r, m = i * 2, i * 2 + 1, i

		if l <= n and heap[l][1] < heap[m][1] then m = l end

		if r <= n and heap[r][1] < heap[m][1] then m = r end

		if m == i then break end

		heap[i], heap[m] = heap[m], heap[i]
		i = m
	end

	return top
end

-- weighted past the true distance: a big wall is gone round rather than every cube in front of it tried first
local function heuristic(search, node)
	local goal = search.goal
	local dx, dy, dz = goal.x - node.x, goal.y - node.y, goal.z - node.z
	return math.sqrt(dx * dx + dy * dy + dz * dz) * HEURISTIC_WEIGHT
end

local function distance(a, b)
	local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function offer(search, node, other)
	local g = node.g + distance(node, other)

	if g < other.g then
		other.g, other.parent, other.checked = g, node, false
		heap_push(search.open, g + heuristic(search, other), other.key)
	end
end

function volume_nav:BeginSearch(from, to)
	if
		RigidBody.StaticVersion ~= self.static_version or
		get_time() - self.built > volume_nav.CacheLifetime
	then
		self:Invalidate()
	end

	local sx, sy, sz = self:GetCell(from.x, from.y, from.z)
	local gx, gy, gz = self:GetCell(to.x, to.y, to.z)
	local key = cell_key(sx, sy, sz)
	local start = {
		ix = sx,
		iy = sy,
		iz = sz,
		x = from.x,
		y = from.y,
		z = from.z,
		key = key,
		g = 0,
		exact = true,
	}
	local search = {
		nav = self,
		gx = gx,
		gy = gy,
		gz = gz,
		goal = to,
		nodes = {[key] = start},
		open = {},
		expanded = 0,
		seconds = 0,
		best = start,
	}
	search.best_h = heuristic(search, start)
	heap_push(search.open, search.best_h, key)
	return search
end

-- a step into node found blocked: the cheapest other way in from what the search already reached
function volume_nav:Reparent(search, node)
	node.g, node.parent = math.huge, nil
	local nodes = search.nodes

	for d = 1, #DIRS do
		local dir = DIRS[d]
		local other = nodes[cell_key(node.ix + dir[1], node.iy + dir[2], node.iz + dir[3])]

		if other and other.closed and other.g < math.huge and edge_clear(self, other, node) then
			local g = other.g + distance(other, node)

			if g < node.g then node.g, node.parent = g, other end
		end
	end

	if node.parent then
		node.checked = true
		heap_push(search.open, node.g + heuristic(search, node), node.key)
	end
end

-- the farthest point it sees from each point it keeps, so the path cuts every corner it can
function volume_nav:Smooth(points)
	local count = #points

	if count < 3 then return points end

	local smooth = {points[1]}
	local anchor = points[1]
	local i = 2

	while i < count do
		local after = points[i + 1]

		if not self:WorldEdgeClear(anchor.x, anchor.y, anchor.z, after.x, after.y, after.z) then
			anchor = points[i]
			smooth[#smooth + 1] = anchor
		end

		i = i + 1
	end

	smooth[#smooth + 1] = points[count]
	return smooth
end

function volume_nav:Step(search, seconds)
	local cell = self.cell
	local started, stepped = get_time(), false
	local open, nodes = search.open, search.nodes
	local gx, gy, gz = search.gx, search.gy, search.gz

	while #open > 0 and search.expanded < self.max_nodes do
		-- at least one node, so that the shortest slice still gets on
		if stepped and get_time() - started > seconds then
			search.seconds = search.seconds + get_time() - started
			return false
		end

		stepped = true
		local node = nodes[heap_pop(open)[2]]

		if node.closed or node.g == math.huge then goto continue end

		if node.parent and not node.checked then
			if not edge_clear(self, node.parent, node) then
				self:Reparent(search, node)

				goto continue
			end

			node.checked = true
		end

		node.closed = true
		search.expanded = search.expanded + 1
		local h = heuristic(search, node)

		if h < search.best_h then search.best, search.best_h = node, h end

		if node.ix == gx and node.iy == gy and node.iz == gz then
			search.found = node

			break
		end

		for d = 1, #DIRS do
			local dir = DIRS[d]
			local ix, iy, iz = node.ix + dir[1], node.iy + dir[2], node.iz + dir[3]
			local key = cell_key(ix, iy, iz)
			local other = nodes[key]

			if other == nil then
				if ix == gx and iy == gy and iz == gz then
					local goal = search.goal
					other = {
						ix = ix,
						iy = iy,
						iz = iz,
						x = goal.x,
						y = goal.y,
						z = goal.z,
						key = key,
						g = math.huge,
						exact = true,
					}
				elseif self:IsCellInMedium(ix, iy, iz) then
					other = {
						ix = ix,
						iy = iy,
						iz = iz,
						x = ix * cell,
						y = iy * cell,
						z = iz * cell,
						key = key,
						g = math.huge,
					}
				else
					other = false
				end

				nodes[key] = other
			end

			if other and not other.closed then offer(search, node, other) end
		end

		::continue::
	end

	local goal = search.found or search.best
	local points = {}
	local walker = goal

	while walker do
		table.insert(points, 1, Vec3(walker.x, walker.y, walker.z))
		walker = walker.parent
	end

	search.path = {
		points = self:Smooth(points),
		complete = search.found ~= nil,
		exhausted = #open == 0 and search.found == nil,
		expanded = search.expanded,
		length = goal.g,
	}
	search.seconds = search.seconds + get_time() - started
	search.path.seconds = search.seconds
	return true
end

function volume_nav:FindPath(from, to)
	local search = self:BeginSearch(from, to)
	self:Step(search, math.huge)
	return search.path
end

return volume_nav
