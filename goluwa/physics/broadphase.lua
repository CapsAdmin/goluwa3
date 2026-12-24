local AABB = import("goluwa/structs/aabb.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local box_grid = import("goluwa/physics/box_grid.lua")
local stats = import("goluwa/physics/stats.lua")
local trace_break = import("goluwa/jit/tracebreak.lua")
local broadphase = {}
local Broadphase = {}
Broadphase.__index = Broadphase
local DEFAULT_CELL_SIZE = 2
local MIN_CELL_SIZE = 0.5
local DEFAULT_MAX_CELLS_PER_ENTRY = 64

local function is_candidate_body(physics, body)
	return body and body.CollisionEnabled
end

local entry_aabb_scratch_current = AABB(0, 0, 0, 0, 0, 0)
local entry_aabb_scratch_previous = AABB(0, 0, 0, 0, 0, 0)
local look_ahead_position = Vec3()
local entry_aabb_scratch_ahead = AABB(0, 0, 0, 0, 0, 0)
local CANDIDATE_PAD = 0.04

local function build_entry_bounds(body, out, look_ahead)
	local bounds = body:GetBroadphaseAABB(nil, nil, entry_aabb_scratch_current)
	local previous_bounds = body:GetBroadphaseAABB(
		body:GetPreviousPosition(),
		body:GetPreviousRotation(),
		entry_aabb_scratch_previous
	)

	if not out then out = AABB(0, 0, 0, 0, 0, 0) end

	AABB.Union(out, previous_bounds, bounds)

	if look_ahead > 0 then
		look_ahead_position.x = body.Position.x + body.Velocity.x * look_ahead
		look_ahead_position.y = body.Position.y + body.Velocity.y * look_ahead
		look_ahead_position.z = body.Position.z + body.Velocity.z * look_ahead
		AABB.Union(
			out,
			out,
			body:GetBroadphaseAABB(look_ahead_position, nil, entry_aabb_scratch_ahead)
		)
	end

	out.min_x = out.min_x - CANDIDATE_PAD
	out.min_y = out.min_y - CANDIDATE_PAD
	out.min_z = out.min_z - CANDIDATE_PAD
	out.max_x = out.max_x + CANDIDATE_PAD
	out.max_y = out.max_y + CANDIDATE_PAD
	out.max_z = out.max_z + CANDIDATE_PAD
	return out
end

local MAX_FAT_MARGIN = 0.05
local FAT_MARGIN_FRACTION = 0.125
local tight_bounds_scratch = AABB(0, 0, 0, 0, 0, 0)

-- box3d's fat bounds: an entry keeps its cells and pairs while its tight bounds stay inside them
local function inflate_entry_bounds(body, out)
	if body.MotionType == "static" then return out end

	local half = body:GetHalfExtents()
	local margin = math.min(MAX_FAT_MARGIN, FAT_MARGIN_FRACTION * half:GetLength())
	out.min_x = out.min_x - margin
	out.min_y = out.min_y - margin
	out.min_z = out.min_z - margin
	out.max_x = out.max_x + margin
	out.max_y = out.max_y + margin
	out.max_z = out.max_z + margin
	return out
end

local function store_entry_pose(entry, body)
	local p = body.Position
	local r = body.Rotation
	local pp = body.PreviousPosition
	local pr = body.PreviousRotation
	entry.px, entry.py, entry.pz = p.x, p.y, p.z
	entry.collider_version = body.ColliderVersion
	entry.rx, entry.ry, entry.rz, entry.rw = r.x, r.y, r.z, r.w
	entry.ppx, entry.ppy, entry.ppz = pp.x, pp.y, pp.z
	entry.prx, entry.pry, entry.prz, entry.prw = pr.x, pr.y, pr.z, pr.w
end

local function is_entry_pose_current(entry, body)
	local p = body.Position
	local r = body.Rotation
	local pp = body.PreviousPosition
	local pr = body.PreviousRotation
	return entry.collider_version == body.ColliderVersion and
		entry.px == p.x and
		entry.py == p.y and
		entry.pz == p.z and
		entry.rx == r.x and
		entry.ry == r.y and
		entry.rz == r.z and
		entry.rw == r.w and
		entry.ppx == pp.x and
		entry.ppy == pp.y and
		entry.ppz == pp.z and
		entry.prx == pr.x and
		entry.pry == pr.y and
		entry.prz == pr.z and
		entry.prw == pr.w
end

local function get_cell_index(value, cell_size)
	return math.floor(value / cell_size)
end

local function get_cell_range(bounds, cell_size)
	local min_x = get_cell_index(bounds.min_x, cell_size)
	local min_y = get_cell_index(bounds.min_y, cell_size)
	local min_z = get_cell_index(bounds.min_z, cell_size)
	local max_x = get_cell_index(bounds.max_x, cell_size)
	local max_y = get_cell_index(bounds.max_y, cell_size)
	local max_z = get_cell_index(bounds.max_z, cell_size)
	return min_x, min_y, min_z, max_x, max_y, max_z
end

local CELL_KEY_RANGE = 4095
local CELL_KEY_STRIDE = 8192
local CELL_KEY_STRIDE2 = CELL_KEY_STRIDE * CELL_KEY_STRIDE

local function get_cell_key(x, y, z)
	if
		x >= -CELL_KEY_RANGE and
		x < CELL_KEY_RANGE and
		y >= -CELL_KEY_RANGE and
		y < CELL_KEY_RANGE and
		z >= -CELL_KEY_RANGE and
		z < CELL_KEY_RANGE
	then
		return (
				x + CELL_KEY_RANGE
			) * CELL_KEY_STRIDE2 + (
				y + CELL_KEY_RANGE
			) * CELL_KEY_STRIDE + (
				z + CELL_KEY_RANGE
			)
	end

	return x .. ":" .. y .. ":" .. z
end

local function get_cell_span_count(min_x, min_y, min_z, max_x, max_y, max_z)
	return (max_x - min_x + 1) * (max_y - min_y + 1) * (max_z - min_z + 1)
end

local PAIR_KEY_ID_LIMIT = 2097152

local function get_pair_key(entry_a, entry_b)
	local id_a = entry_a.id
	local id_b = entry_b.id

	if id_a >= PAIR_KEY_ID_LIMIT or id_b >= PAIR_KEY_ID_LIMIT then
		if id_a < id_b then return id_a .. ":" .. id_b end

		return id_b .. ":" .. id_a
	end

	if id_a < id_b then return id_a * PAIR_KEY_ID_LIMIT + id_b end

	return id_b * PAIR_KEY_ID_LIMIT + id_a
end

local function add_overflow_hit(hits, entry, other)
	local ordered = hits.ordered
	local pair = {
		entry_a = other.id < entry.id and other or entry,
		entry_b = other.id < entry.id and entry or other,
		hit_index = #ordered + 1,
	}
	ordered[pair.hit_index] = pair
	hits.by_id[other.id] = pair
end

local function remove_overflow_hit(hits, id)
	local pair = hits.by_id[id]

	if not pair then return end

	hits.by_id[id] = nil
	local ordered = hits.ordered
	local last = ordered[#ordered]
	ordered[pair.hit_index] = last
	last.hit_index = pair.hit_index
	ordered[#ordered] = nil
end

local OVERFLOW_CELL_SCALE = 32

local function unindex_overflow_entry(self, entry)
	if entry.loose_index then
		local loose = self.LooseOverflowEntries
		local last = loose[#loose]
		loose[entry.loose_index] = last
		loose[#loose] = nil

		if last ~= entry then last.loose_index = entry.loose_index end

		entry.loose_index = nil
		return
	end

	local keys = entry.overflow_cell_keys

	for i = 1, #keys do
		local cell = self.OverflowCells[keys[i]]
		local index = cell.indices[entry.id]
		local last = cell.entries[#cell.entries]
		cell.entries[index] = last
		cell.entries[#cell.entries] = nil
		cell.indices[entry.id] = nil

		if last ~= entry then cell.indices[last.id] = index end

		if #cell.entries == 0 then self.OverflowCells[keys[i]] = nil end

		keys[i] = nil
	end
end

-- queries find static overflow entries through a coarse grid, moving and huge ones are scanned
local function index_overflow_entry(self, entry, bounds)
	local min_x, min_y, min_z, max_x, max_y, max_z = get_cell_range(bounds, self.CellSize * OVERFLOW_CELL_SCALE)
	entry.overflow_min_x, entry.overflow_min_y, entry.overflow_min_z = min_x, min_y, min_z
	entry.overflow_max_x, entry.overflow_max_y, entry.overflow_max_z = max_x, max_y, max_z

	if
		not entry.static or
		get_cell_span_count(min_x, min_y, min_z, max_x, max_y, max_z) > self.MaxCellsPerEntry
	then
		local loose = self.LooseOverflowEntries
		entry.loose_index = #loose + 1
		loose[entry.loose_index] = entry
		return
	end

	box_grid.ExpandCellBounds(self.OverflowCellBounds, min_x, min_y, min_z, max_x, max_y, max_z)
	entry.overflow_cell_keys = entry.overflow_cell_keys or {}
	local keys = entry.overflow_cell_keys

	for cell_x = min_x, max_x do
		for cell_y = min_y, max_y do
			for cell_z = min_z, max_z do
				local key = get_cell_key(cell_x, cell_y, cell_z)
				local cell = self.OverflowCells[key]

				if not cell then
					cell = {entries = {}, indices = {}}
					self.OverflowCells[key] = cell
				end

				cell.indices[entry.id] = #cell.entries + 1
				cell.entries[#cell.entries + 1] = entry
				keys[#keys + 1] = key
			end
		end
	end
end

local function reindex_overflow_entry(self, entry, bounds)
	if not entry.is_overflow then return end

	if entry.static and not entry.loose_index then
		local min_x, min_y, min_z, max_x, max_y, max_z = get_cell_range(bounds, self.CellSize * OVERFLOW_CELL_SCALE)

		if
			entry.overflow_min_x == min_x and
			entry.overflow_min_y == min_y and
			entry.overflow_min_z == min_z and
			entry.overflow_max_x == max_x and
			entry.overflow_max_y == max_y and
			entry.overflow_max_z == max_z
		then
			return
		end
	elseif not entry.static and entry.loose_index then
		return
	end

	unindex_overflow_entry(self, entry)
	index_overflow_entry(self, entry, bounds)
end

local function remove_entry_from_overflow(self, entry)
	if not entry.is_overflow then return end

	unindex_overflow_entry(self, entry)
	local index = entry.overflow_index
	local last = self.OverflowEntries[#self.OverflowEntries]
	self.OverflowEntries[index] = last
	self.OverflowEntries[#self.OverflowEntries] = nil

	if last and last ~= entry then last.overflow_index = index end

	entry.is_overflow = false
	entry.overflow_index = nil
	entry.overflow_hits = nil
end

local function get_or_create_cell(self, key)
	local cell = self.Cells[key]

	if cell then return cell end

	cell = {
		entries = {},
		indices = {},
	}
	self.Cells[key] = cell
	return cell
end

local function is_pair_candidate(entry_a, entry_b)
	return not (
			entry_a.static and
			entry_b.static
		) and
		not entry_a.pairless and
		not entry_b.pairless and
		entry_a.bounds:IsBoxIntersecting(entry_b.bounds)
end

local function set_pair_active(self, pair, active)
	local index = pair.active_index

	if active == (index ~= nil) then return end

	local list = self.ActivePairs
	local count = #list

	if active then
		list[count + 1] = pair
		pair.active_index = count + 1
	else
		local last = list[count]
		list[index] = last
		last.active_index = index
		list[count] = nil
		pair.active_index = nil
	end
end

local function register_pair(self, entry_a, entry_b)
	if entry_a == entry_b or entry_a.pairless or entry_b.pairless then return end

	local key = get_pair_key(entry_a, entry_b)
	local pair = self.Pairs[key]

	if pair then
		pair.shared_cells = pair.shared_cells + 1
		return pair
	end

	if entry_b.id < entry_a.id then entry_a, entry_b = entry_b, entry_a end

	pair = {
		entry_a = entry_a,
		entry_b = entry_b,
		shared_cells = 1,
	}
	self.Pairs[key] = pair
	set_pair_active(self, pair, is_pair_candidate(entry_a, entry_b))
	return pair
end

local function unregister_pair(self, entry_a, entry_b)
	if entry_a == entry_b then return end

	local key = get_pair_key(entry_a, entry_b)
	local pair = self.Pairs[key]

	if not pair then return end

	pair.shared_cells = pair.shared_cells - 1

	if pair.shared_cells <= 0 then
		set_pair_active(self, pair, false)
		self.Pairs[key] = nil
	end
end

local function remove_entry_from_cell(self, entry, key)
	local cell = self.Cells[key]

	if not cell then return end

	for i = 1, #cell.entries do
		local other = cell.entries[i]

		if other ~= entry then unregister_pair(self, entry, other) end
	end

	local index = cell.indices[entry.id]

	if index then
		local last = cell.entries[#cell.entries]
		cell.entries[index] = last
		cell.entries[#cell.entries] = nil
		cell.indices[entry.id] = nil

		if last and last ~= entry then cell.indices[last.id] = index end
	end

	if #cell.entries == 0 then self.Cells[key] = nil end
end

local function add_entry_to_cell(self, entry, key)
	local cell = get_or_create_cell(self, key)

	for i = 1, #cell.entries do
		register_pair(self, entry, cell.entries[i])
	end

	cell.indices[entry.id] = #cell.entries + 1
	cell.entries[#cell.entries + 1] = entry
	entry.cell_keys[#entry.cell_keys + 1] = key
end

local function remove_entry_from_cells(self, entry)
	for i = 1, #entry.cell_keys do
		remove_entry_from_cell(self, entry, entry.cell_keys[i])
	end

	list.clear(entry.cell_keys)
end

local function remove_entry_from_spatial_index(self, entry)
	if entry.is_overflow then
		remove_entry_from_overflow(self, entry)
	else
		remove_entry_from_cells(self, entry)
	end
end

local function add_entry_to_overflow(self, entry, bounds)
	remove_entry_from_cells(self, entry)
	entry.is_overflow = true
	entry.overflow_index = #self.OverflowEntries + 1
	self.OverflowEntries[entry.overflow_index] = entry
	index_overflow_entry(self, entry, bounds)
end

local function assign_entry_cells(self, entry, bounds)
	remove_entry_from_spatial_index(self, entry)
	local min_x, min_y, min_z, max_x, max_y, max_z = get_cell_range(bounds, self.CellSize)
	local cell_count = get_cell_span_count(min_x, min_y, min_z, max_x, max_y, max_z)
	assert(cell_count == cell_count, "broadphase entry has non-finite bounds")
	entry.cell_min_x = min_x
	entry.cell_min_y = min_y
	entry.cell_min_z = min_z
	entry.cell_max_x = max_x
	entry.cell_max_y = max_y
	entry.cell_max_z = max_z
	entry.cell_count = cell_count

	if cell_count > self.MaxCellsPerEntry then
		add_entry_to_overflow(self, entry, bounds)
		return
	end

	box_grid.ExpandCellBounds(self.CellBounds, min_x, min_y, min_z, max_x, max_y, max_z)

	for cell_x = min_x, max_x do
		for cell_y = min_y, max_y do
			for cell_z = min_z, max_z do
				add_entry_to_cell(self, entry, get_cell_key(cell_x, cell_y, cell_z))
			end
		end
	end
end

local function is_same_spatial_assignment(self, entry, bounds)
	if not entry.cell_min_x then return false end

	local min_x, min_y, min_z, max_x, max_y, max_z = get_cell_range(bounds, self.CellSize)
	local cell_count = get_cell_span_count(min_x, min_y, min_z, max_x, max_y, max_z)
	local should_overflow = cell_count > self.MaxCellsPerEntry

	if entry.is_overflow ~= should_overflow then return false end

	if should_overflow then return true end

	return entry.cell_min_x == min_x and
		entry.cell_min_y == min_y and
		entry.cell_min_z == min_z and
		entry.cell_max_x == max_x and
		entry.cell_max_y == max_y and
		entry.cell_max_z == max_z
end

local function create_entry(self, body)
	self.NextEntryId = self.NextEntryId + 1
	local entry = {
		id = self.NextEntryId,
		body = body,
		bounds = AABB(0, 0, 0, 0, 0, 0),
		cell_keys = {},
		is_overflow = false,
		index = #self.Entries + 1,
		last_seen_step = self.StepStamp,
		overflow_dirty = true,
		static = body.MotionType == "static",
		pairless = body.CollisionMask == 0,
	}
	self.Entries[entry.index] = entry
	self.BodyEntries[body] = entry
	inflate_entry_bounds(body, build_entry_bounds(body, entry.bounds, self.LookAhead))
	assign_entry_cells(self, entry, entry.bounds)
	return entry
end

local function destroy_entry(self, entry)
	remove_entry_from_spatial_index(self, entry)
	entry.overflow_hits = nil
	self.TopologyChanged = true

	for i = 1, #self.OverflowEntries do
		local hits = self.OverflowEntries[i].overflow_hits

		if hits then remove_overflow_hit(hits, entry.id) end
	end

	self.BodyEntries[entry.body] = nil
	stats:Count("broadphase_entries_removed")
	local index = entry.index
	local last = self.Entries[#self.Entries]
	self.Entries[index] = last
	self.Entries[#self.Entries] = nil

	if last and last ~= entry then last.index = index end
end

function broadphase.New(config)
	config = config or {}
	return setmetatable(
		{
			physics = config.physics,
			CellSize = math.max(config.cell_size or DEFAULT_CELL_SIZE, MIN_CELL_SIZE),
			MaxCellsPerEntry = math.max(config.max_cells_per_entry or DEFAULT_MAX_CELLS_PER_ENTRY, 1),
			Entries = {},
			OverflowEntries = {},
			OverflowCells = {},
			LooseOverflowEntries = {},
			BodyEntries = table.weak("k"),
			Cells = {},
			CellBounds = box_grid.CreateCellBounds(),
			OverflowCellBounds = box_grid.CreateCellBounds(),
			Pairs = {},
			ActivePairs = {},
			ChangedEntries = {},
			ChangedConsumed = true,
			StepStamp = 0,
			LookAhead = 0,
			QueryStamp = 0,
			NextEntryId = 0,
		},
		Broadphase
	)
end

function Broadphase:ResetState()
	self.Entries = {}
	self.OverflowEntries = {}
	self.OverflowCells = {}
	self.LooseOverflowEntries = {}
	self.BodyEntries = table.weak("k")
	self.Cells = {}
	self.CellBounds = box_grid.CreateCellBounds()
	self.OverflowCellBounds = box_grid.CreateCellBounds()
	self.Pairs = {}
	self.ActivePairs = {}
	self.ChangedEntries = {}
	self.ChangedConsumed = true
	self.TopologyChanged = false
	self.LastPairs = nil
	self.TrackedEpoch = nil
	self.StepStamp = 0
	self.LookAhead = 0
	self.QueryStamp = 0
	self.NextEntryId = 0
	return self
end

local function query_cell_entries(cell, stamp, out, count)
	for i = 1, #cell.entries do
		local entry = cell.entries[i]

		if entry.query_stamp ~= stamp then
			entry.query_stamp = stamp
			count = count + 1
			out[count] = entry
		end
	end

	return count
end

local function query_packed_range(cells, stamp, out, count, min_x, min_y, min_z, max_x, max_y, max_z)
	trace_break()
	local z_span = max_z - min_z

	for cell_x = min_x, max_x do
		for cell_y = min_y, max_y do
			local key = get_cell_key(cell_x, cell_y, min_z)
			local key_end = key + z_span

			while key <= key_end do
				local cell = cells[key]

				if cell then count = query_cell_entries(cell, stamp, out, count) end

				key = key + 1
			end
		end
	end

	return count
end

local function query_cell_range(cells, stamp, out, count, min_x, min_y, min_z, max_x, max_y, max_z)
	trace_break()

	for cell_x = min_x, max_x do
		for cell_y = min_y, max_y do
			for cell_z = min_z, max_z do
				local cell = cells[get_cell_key(cell_x, cell_y, cell_z)]

				if cell then count = query_cell_entries(cell, stamp, out, count) end
			end
		end
	end

	return count
end

function Broadphase:QueryAABB(aabb, out)
	out = out or {}
	local cells = self.Cells
	self.QueryStamp = self.QueryStamp + 1
	local stamp = self.QueryStamp
	local min_x, min_y, min_z, max_x, max_y, max_z = get_cell_range(aabb, self.CellSize)
	local count = 0
	local entries = self.Entries

	if get_cell_span_count(min_x, min_y, min_z, max_x, max_y, max_z) > #entries then
		for i = 1, #entries do
			local entry = entries[i]

			if not entry.is_overflow and entry.bounds:IsBoxIntersecting(aabb) then
				count = count + 1
				out[count] = entry
			end
		end
	elseif
		min_x >= -CELL_KEY_RANGE and
		min_x < CELL_KEY_RANGE and
		min_y >= -CELL_KEY_RANGE and
		min_y < CELL_KEY_RANGE and
		min_z >= -CELL_KEY_RANGE and
		min_z < CELL_KEY_RANGE and
		max_x >= -CELL_KEY_RANGE and
		max_x < CELL_KEY_RANGE and
		max_y >= -CELL_KEY_RANGE and
		max_y < CELL_KEY_RANGE and
		max_z >= -CELL_KEY_RANGE and
		max_z < CELL_KEY_RANGE
	then
		count = query_packed_range(cells, stamp, out, count, min_x, min_y, min_z, max_x, max_y, max_z)
	else
		count = query_cell_range(cells, stamp, out, count, min_x, min_y, min_z, max_x, max_y, max_z)
	end

	for i = count + 1, #out do
		out[i] = nil
	end

	return out
end

function Broadphase:QueryOverflowAABB(aabb, out)
	self.QueryStamp = self.QueryStamp + 1
	local stamp = self.QueryStamp
	local cells = self.OverflowCells
	local min_x, min_y, min_z, max_x, max_y, max_z = get_cell_range(aabb, self.CellSize * OVERFLOW_CELL_SCALE)
	local count = 0

	if
		get_cell_span_count(min_x, min_y, min_z, max_x, max_y, max_z) > #self.OverflowEntries
	then
		local entries = self.OverflowEntries

		for i = 1, #entries do
			count = count + 1
			out[count] = entries[i]
		end
	else
		count = query_cell_range(cells, stamp, out, count, min_x, min_y, min_z, max_x, max_y, max_z)
		local loose = self.LooseOverflowEntries

		for i = 1, #loose do
			count = count + 1
			out[count] = loose[i]
		end
	end

	for i = count + 1, #out do
		out[i] = nil
	end

	return out
end

do
	local walk = {}

	local function visit_entries(entries, context, limit)
		local stamp = context.stamp

		for i = 1, #entries do
			local entry = entries[i]

			if entry.query_stamp ~= stamp then
				entry.query_stamp = stamp
				limit = context.visit(entry, context.context, limit)
			end
		end

		return limit
	end

	local function visit_cell(context, x, y, z, limit)
		local cell = context.cells[get_cell_key(x, y, z)]

		if cell then return visit_entries(cell.entries, context, limit) end

		return limit
	end

	-- calls visit(entry, context, limit) once for every entry in the cells along the ray, the big ones first and then
	-- nearest first. visit returns the limit to go on with, so the nearest hit ends the walk early
	function Broadphase:WalkRay(ray, limit, visit, context)
		self.QueryStamp = self.QueryStamp + 1
		walk.stamp = self.QueryStamp
		walk.visit = visit
		walk.context = context
		limit = visit_entries(self.LooseOverflowEntries, walk, limit)
		walk.cells = self.OverflowCells
		limit = box_grid.WalkCells(
				ray,
				limit,
				self.CellSize * OVERFLOW_CELL_SCALE,
				self.OverflowCellBounds,
				#self.OverflowEntries,
				visit_cell,
				walk
			) or
			visit_entries(self.OverflowEntries, walk, limit)
		walk.cells = self.Cells
		return box_grid.WalkCells(ray, limit, self.CellSize, self.CellBounds, #self.Entries, visit_cell, walk) or
			visit_entries(self.Entries, walk, limit)
	end
end

function Broadphase:RemoveBody(body)
	local entry = self.BodyEntries[body]

	if entry then destroy_entry(self, entry) end
end

function Broadphase:GetEntries(out)
	out = out or {}

	for i = 1, #self.Entries do
		out[i] = self.Entries[i]
	end

	for i = #self.Entries + 1, #out do
		out[i] = nil
	end

	return out
end

function Broadphase:TrackBodies(bodies, physics_override, incremental)
	local physics = physics_override or self.physics

	if not physics then return self end

	self.StepStamp = self.StepStamp + 1
	local changed = self.ChangedEntries

	if self.ChangedConsumed then
		list.clear(changed)
		self.ChangedConsumed = false
	end

	for i = 1, #bodies do
		local body = bodies[i]
		local entry = self.BodyEntries[body]

		if is_candidate_body(physics, body) then
			if entry and entry.static ~= (body.MotionType == "static") then
				entry.static = not entry.static
				entry.overflow_dirty = true
				changed[#changed + 1] = entry
				reindex_overflow_entry(self, entry, entry.bounds)
			end

			if entry and entry.pairless ~= (body.CollisionMask == 0) then
				entry.pairless = not entry.pairless
				entry.overflow_dirty = true
				changed[#changed + 1] = entry
				assign_entry_cells(self, entry, entry.bounds)
			end

			if entry and is_entry_pose_current(entry, body) then
				entry.last_seen_step = self.StepStamp
			else
				if entry then
					local tight = build_entry_bounds(body, tight_bounds_scratch, self.LookAhead)
					store_entry_pose(entry, body)
					entry.last_seen_step = self.StepStamp

					if not entry.bounds:IsBoxInside(tight) then
						local bounds = entry.bounds
						bounds.min_x, bounds.min_y, bounds.min_z = tight.min_x, tight.min_y, tight.min_z
						bounds.max_x, bounds.max_y, bounds.max_z = tight.max_x, tight.max_y, tight.max_z
						inflate_entry_bounds(body, bounds)
						entry.overflow_dirty = true

						-- a pairless entry never pairs, so pair evaluation can skip it when it only moved
						if not entry.pairless then changed[#changed + 1] = entry end

						stats:Count("broadphase_bounds_updates")

						if not is_same_spatial_assignment(self, entry, bounds) then
							assign_entry_cells(self, entry, bounds)
							stats:Count("broadphase_invalidations")
						else
							reindex_overflow_entry(self, entry, bounds)
						end
					end
				else
					local new_entry = create_entry(self, body)
					store_entry_pose(new_entry, body)
					changed[#changed + 1] = new_entry
					stats:Count("broadphase_entries_added")
				end
			end
		elseif entry then
			destroy_entry(self, entry)
		end
	end

	if not incremental then
		for i = #self.Entries, 1, -1 do
			local entry = self.Entries[i]

			if entry.last_seen_step ~= self.StepStamp then destroy_entry(self, entry) end
		end
	end

	return self
end

function Broadphase:GetCandidatePairs(out)
	out = out or {}

	if #self.ChangedEntries == 0 and not self.TopologyChanged and self.LastPairs == out then
		self.ChangedConsumed = true
		return out
	end

	self.TopologyChanged = false
	self.LastPairs = out
	local overflow_entries = self.OverflowEntries
	local cells = self.Cells
	local pairs_by_key = self.Pairs
	local changed = self.ChangedEntries
	self.EvalStamp = (self.EvalStamp or 0) + 1
	local eval_stamp = self.EvalStamp

	for i = 1, #changed do
		local entry = changed[i]
		local cell_keys = entry.cell_keys

		for k = 1, #cell_keys do
			local cell_entries = cells[cell_keys[k]].entries

			for j = 1, #cell_entries do
				local other = cell_entries[j]

				if other ~= entry then
					local pair = pairs_by_key[get_pair_key(entry, other)]

					if pair and pair.eval_stamp ~= eval_stamp then
						pair.eval_stamp = eval_stamp
						set_pair_active(self, pair, is_pair_candidate(pair.entry_a, pair.entry_b))
					end
				end
			end
		end
	end

	local active_pairs = self.ActivePairs
	local count = #active_pairs

	for i = 1, count do
		out[i] = active_pairs[i]
	end

	local entries = self.Entries
	local changed = self.ChangedEntries

	for i = 1, #overflow_entries do
		local entry = overflow_entries[i]
		local hits = entry.overflow_hits

		if not hits then
			hits = {by_id = {}, ordered = {}}
			entry.overflow_hits = hits
			entry.overflow_dirty = true
		end

		if entry.overflow_dirty then
			entry.overflow_dirty = false
			table.clear(hits.by_id)
			list.clear(hits.ordered)

			for j = 1, #entries do
				local other = entries[j]

				if other ~= entry and is_pair_candidate(entry, other) then
					add_overflow_hit(hits, entry, other)
				end
			end
		else
			for j = 1, #changed do
				local other = changed[j]

				if other ~= entry then
					if is_pair_candidate(entry, other) then
						if not hits.by_id[other.id] then add_overflow_hit(hits, entry, other) end
					else
						remove_overflow_hit(hits, other.id)
					end
				end
			end
		end

		local ordered = hits.ordered

		for j = 1, #ordered do
			local pair = ordered[j]
			local other = pair.entry_a == entry and pair.entry_b or pair.entry_a

			if not other.is_overflow or entry.id < other.id then
				count = count + 1
				out[count] = pair
			end
		end
	end

	self.ChangedConsumed = true

	for i = count + 1, #out do
		out[i] = nil
	end

	return out
end

function Broadphase:BuildCandidatePairs(bodies, out, physics_override, incremental)
	self:TrackBodies(bodies, physics_override, incremental)
	stats:Gauge("broadphase_overflow", #self.OverflowEntries)
	return self:GetCandidatePairs(out)
end

return broadphase
