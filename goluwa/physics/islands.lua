local stats = import("goluwa/physics/stats.lua")
local islands = {}
local PAIR_KEY_ID_LIMIT = 2097152
local active_islands = {}
local island_pos = {}
local body_island = table.weak("k")
local prev_pair_links = {}
local prev_pair_link_keys = {}
local prev_constraints = {}
local prev_constraint_list = {}
local spare_pair_links = {}
local spare_pair_link_keys = {}
local spare_constraints = {}
local spare_constraint_list = {}
local next_body_rank = 0
local constraint_body_seen = {}
local constraint_body_stamp = 0
local anchor_comp_seen = {}
local anchor_comp_stamp = 0
local moved_anchor_seen = table.weak("k")
local needs_body_scan = true
local anchor_islands = table.weak("k")
local pending_islands = {}
local awake_islands = {}
local prepared_epoch = -1
local scanned_epoch = -1
local scanned_count = -1
local prepare_stamp = 0

local function get_pair_key(entry_a, entry_b)
	local id_a = entry_a.id
	local id_b = entry_b.id

	if id_b < id_a then id_a, id_b = id_b, id_a end

	if id_a >= PAIR_KEY_ID_LIMIT or id_b >= PAIR_KEY_ID_LIMIT then
		return id_a .. "_" .. id_b
	end

	return id_a * PAIR_KEY_ID_LIMIT + id_b
end

local function is_dynamic_body(body)
	return body and body.MotionType == "dynamic" and body.InverseMass > 0
end

local function is_anchor_body(body)
	return body and not is_dynamic_body(body)
end

local function is_body_transform_moving(body)
	if not body then return false end

	local previous_position = body.PreviousPosition
	local current_position = body.Position
	local dx = current_position.x - previous_position.x
	local dy = current_position.y - previous_position.y
	local dz = current_position.z - previous_position.z

	if dx * dx + dy * dy + dz * dz > 0.0001 * 0.0001 then return true end

	local previous_rotation = body.PreviousRotation
	local current_rotation = body.Rotation
	local dot = math.min(
		1,
		math.abs(
			previous_rotation.x * current_rotation.x + previous_rotation.y * current_rotation.y + previous_rotation.z * current_rotation.z + previous_rotation.w * current_rotation.w
		)
	)
	return 1 - dot > 0.0001
end

local function get_body_rank(body)
	local rank = body.IslandRank

	if not rank then
		next_body_rank = next_body_rank + 1
		rank = next_body_rank
		body.IslandRank = rank
	end

	return rank
end

local function touch_island(island)
	if island.pending then return end

	island.pending = true
	pending_islands[#pending_islands + 1] = island
end

local function drop_anchor_memberships(island)
	local bodies = island.bodies

	for i = 1, #bodies do
		local set = anchor_islands[bodies[i]]

		if set then set[island] = nil end
	end
end

local function add_member(island, body)
	if island.body_set[body] then return end

	touch_island(island)
	island.body_set[body] = true
	island.bodies[#island.bodies + 1] = body

	if is_dynamic_body(body) then
		body_island[body] = island
		island.dynamic_bodies[#island.dynamic_bodies + 1] = body
		local rank = get_body_rank(body)

		if rank < island.root_rank then
			island.root_rank = rank
			island.root = body
		end
	else
		local set = anchor_islands[body]

		if not set then
			set = {}
			anchor_islands[body] = set
		end

		set[island] = true
	end
end

local function remove_member(island, body)
	if not island.body_set[body] then return end

	touch_island(island)
	local set = anchor_islands[body]

	if set then set[island] = nil end

	island.body_set[body] = nil
	local bodies = island.bodies

	for i = 1, #bodies do
		if bodies[i] == body then
			local last = bodies[#bodies]
			bodies[i] = last
			bodies[#bodies] = nil

			break
		end
	end

	local dynamic_bodies = island.dynamic_bodies

	for i = 1, #dynamic_bodies do
		if dynamic_bodies[i] == body then
			local last = dynamic_bodies[#dynamic_bodies]
			dynamic_bodies[i] = last
			dynamic_bodies[#dynamic_bodies] = nil

			break
		end
	end

	if is_dynamic_body(body) and island.root == body then
		local root = nil
		local root_rank = nil

		for i = 1, #dynamic_bodies do
			local candidate = dynamic_bodies[i]
			local rank = get_body_rank(candidate)

			if not root or rank < root_rank then root, root_rank = candidate, rank end
		end

		if root then
			island.root = root
			island.root_rank = root_rank
		end
	end
end

local function create_island(root_body)
	local island = {
		root = root_body,
		root_rank = get_body_rank(root_body),
		bodies = {},
		body_set = {},
		dynamic_bodies = {},
		pair_links = {},
		pair_slot = {},
		pair_keys = {},
		pairs = {},
		constraint_set = {},
		constraints = {},
		awake_dynamic_bodies = {},
		constraint_dynamic_bodies = {},
	}
	active_islands[#active_islands + 1] = island
	island_pos[island] = #active_islands
	add_member(island, root_body)
	stats:Count("island_created")
	return island
end

local function destroy_island(island)
	needs_body_scan = true
	drop_anchor_memberships(island)
	local bodies = island.bodies

	for i = 1, #bodies do
		body_island[bodies[i]] = nil
	end

	island.body_set = {}
	list.remove_value(awake_islands, island)
	list.remove_value(pending_islands, island)
	local pos = island_pos[island]

	if pos then
		island_pos[island] = nil
		local last = active_islands[#active_islands]
		active_islands[pos] = last
		active_islands[#active_islands] = nil

		if last ~= island then island_pos[last] = pos end
	end

	stats:Count("island_destroyed")
end

local function add_pair_slot(island, key, pair)
	touch_island(island)
	local pairs = island.pairs
	local slot = #pairs + 1
	pairs[slot] = pair
	island.pair_slot[key] = slot
	island.pair_keys[slot] = key
end

local function remove_pair_slot(island, key)
	touch_island(island)
	local slot = island.pair_slot[key]

	if not slot then return end

	island.pair_slot[key] = nil
	local pairs = island.pairs
	local last_index = #pairs

	if slot ~= last_index then
		local last_key = island.pair_keys[last_index]
		pairs[slot] = pairs[last_index]
		island.pair_keys[slot] = last_key
		island.pair_slot[last_key] = slot
	end

	pairs[last_index] = nil
	island.pair_keys[last_index] = nil
end

local function remove_constraint_from_island(island, constraint)
	if not island.constraint_set[constraint] then return end

	island.constraint_set[constraint] = nil
	local constraints = island.constraints

	for i = 1, #constraints do
		if constraints[i] == constraint then
			local last = constraints[#constraints]
			constraints[i] = last
			constraints[#constraints] = nil

			break
		end
	end

	island.needs_constraint_refresh = true
	island.dirty = true
end

local function merge_islands(island_a, island_b)
	local main, other

	if island_a.root_rank <= island_b.root_rank then
		main, other = island_a, island_b
	else
		main, other = island_b, island_a
	end

	local other_bodies = other.bodies

	for i = 1, #other_bodies do
		add_member(main, other_bodies[i])
	end

	local other_keys = other.pair_keys

	for i = 1, #other_keys do
		local key = other_keys[i]
		main.pair_links[key] = other.pair_links[key]
		add_pair_slot(main, key, other.pairs[i])
	end

	local other_constraints = other.constraints

	for i = 1, #other_constraints do
		local constraint = other_constraints[i]

		if not main.constraint_set[constraint] then
			main.constraint_set[constraint] = true
			main.constraints[#main.constraints + 1] = constraint
			main.needs_constraint_refresh = true
		end
	end

	drop_anchor_memberships(other)
	other.pair_links = {}
	other.pair_slot = {}
	other.pair_keys = {}
	other.pairs = {}
	other.constraint_set = {}
	other.constraints = {}
	other.bodies = {}
	other.dynamic_bodies = {}
	other.body_set = {}
	destroy_island(other)
	stats:Count("island_merge")
	return main
end

local function attach_body(island, body)
	if not body then return island end

	if is_dynamic_body(body) then
		local mapped = body_island[body]

		if mapped and mapped ~= island then
			island = merge_islands(mapped, island)
		end

		if body_island[body] ~= island then add_member(island, body) end

		return island
	end

	if not island.body_set[body] then add_member(island, body) end

	return island
end

local function link_bodies(body_a, body_b)
	local dynamic_a = is_dynamic_body(body_a)
	local dynamic_b = is_dynamic_body(body_b)

	if not dynamic_a and not dynamic_b then return nil end

	local island = dynamic_a and body_island[body_a] or nil

	if not island then
		island = dynamic_b and
			body_island[body_b] or
			create_island(dynamic_a and body_a or body_b)
	end

	island = attach_body(island, body_a)
	island = attach_body(island, body_b)
	return island
end

local function refresh_constraint_summary(island)
	local out = island.constraint_dynamic_bodies
	list.clear(out)
	constraint_body_stamp = constraint_body_stamp + 1
	local stamp = constraint_body_stamp
	local constraints = island.constraints

	for i = 1, #constraints do
		local constraint = constraints[i]
		local body_a = constraint.Body0

		if is_dynamic_body(body_a) and constraint_body_seen[body_a] ~= stamp then
			constraint_body_seen[body_a] = stamp
			out[#out + 1] = body_a
		end

		local body_b = constraint.Body1

		if is_dynamic_body(body_b) and constraint_body_seen[body_b] ~= stamp then
			constraint_body_seen[body_b] = stamp
			out[#out + 1] = body_b
		end
	end

	island.has_constraints = constraints[1] ~= nil
end

local function clear_membership(island)
	drop_anchor_memberships(island)
	touch_island(island)
	local bodies = island.bodies

	for i = 1, #bodies do
		local body = bodies[i]

		if body_island[body] == island then body_island[body] = nil end
	end

	island.body_set = {}
	list.clear(island.bodies)
	list.clear(island.dynamic_bodies)
end

local function find_root_index(parent, i)
	while parent[i] ~= i do
		parent[i] = parent[parent[i]]
		i = parent[i]
	end

	return i
end

local function union(parent, i, j)
	i, j = find_root_index(parent, i), find_root_index(parent, j)

	if i ~= j then parent[j] = i end
end

local function split_island(island)
	island.dirty = false
	local dynamics = island.dynamic_bodies
	local dynamic_count = #dynamics

	if dynamic_count == 0 then
		destroy_island(island)
		return
	end

	local index_of = {}

	for i = 1, dynamic_count do
		index_of[dynamics[i]] = i
	end

	local parent = {}

	for i = 1, dynamic_count do
		parent[i] = i
	end

	local pair_links = island.pair_links
	local pair_keys = island.pair_keys
	local constraints = island.constraints

	for k = 1, #pair_keys do
		local link = pair_links[pair_keys[k]]

		if island.body_set[link.a] and island.body_set[link.b] then
			local i = index_of[link.a]
			local j = index_of[link.b]

			if i and j then union(parent, i, j) end
		end
	end

	for k = 1, #constraints do
		local constraint = constraints[k]
		local i = constraint.Body0 and index_of[constraint.Body0] or nil
		local j = constraint.Body1 and index_of[constraint.Body1] or nil

		if i and j then union(parent, i, j) end
	end

	local components = {}
	local component_roots = {}
	local component_count = 0

	for i = 1, dynamic_count do
		local r = find_root_index(parent, i)
		local comp = components[r]

		if not comp then
			comp = {dynamics = {}, anchors = {}}
			components[r] = comp
			component_count = component_count + 1
			component_roots[component_count] = r
		end

		comp.dynamics[#comp.dynamics + 1] = dynamics[i]
	end

	local dropped_anchor_count = 0

	for i = 1, #island.bodies do
		local body = island.bodies[i]

		if not index_of[body] then
			anchor_comp_stamp = anchor_comp_stamp + 1
			local comp_stamp = anchor_comp_stamp
			local attached_any = false

			for k = 1, #pair_keys do
				local link = pair_links[pair_keys[k]]
				local other

				if link.a == body then
					other = link.b
				elseif link.b == body then
					other = link.a
				end

				local j = other and index_of[other] or nil

				if j then
					local r = find_root_index(parent, j)

					if anchor_comp_seen[r] ~= comp_stamp then
						anchor_comp_seen[r] = comp_stamp
						local comp = components[r]
						comp.anchors[#comp.anchors + 1] = body
					end

					attached_any = true
				end
			end

			if not attached_any then
				for k = 1, #constraints do
					local constraint = constraints[k]
					local other

					if constraint.Body0 == body then
						other = constraint.Body1
					elseif constraint.Body1 == body then
						other = constraint.Body0
					end

					local j = other and index_of[other] or nil

					if j then
						local r = find_root_index(parent, j)

						if anchor_comp_seen[r] ~= comp_stamp then
							anchor_comp_seen[r] = comp_stamp
							local comp = components[r]
							comp.anchors[#comp.anchors + 1] = body
						end

						attached_any = true
					end
				end
			end

			if not attached_any then
				dropped_anchor_count = dropped_anchor_count + 1
			end
		end
	end

	if component_count == 1 and dropped_anchor_count == 0 then return end

	local root_index = index_of[island.root]
	local keep_root = root_index and find_root_index(parent, root_index) or nil
	local kept = keep_root and components[keep_root] or nil

	if not kept then
		keep_root = component_roots[1]
		kept = components[keep_root]
	end

	for c = 1, component_count do
		local r = component_roots[c]
		local comp = components[r]

		if r ~= keep_root then
			local new_island = create_island(comp.dynamics[1])

			for i = 2, #comp.dynamics do
				add_member(new_island, comp.dynamics[i])
			end

			for i = 1, #comp.anchors do
				add_member(new_island, comp.anchors[i])
			end

			for k = 1, #pair_keys do
				local key = pair_keys[k]
				local link = pair_links[key]

				if new_island.body_set[link.a] and new_island.body_set[link.b] then
					new_island.pair_links[key] = link
					add_pair_slot(new_island, key, island.pairs[k])
				end
			end

			for k = 1, #constraints do
				local constraint = constraints[k]
				local body_a = constraint.Body0
				local body_b = constraint.Body1

				if
					(
						not body_a or
						new_island.body_set[body_a]
					)
					and
					(
						not body_b or
						new_island.body_set[body_b]
					)
				then
					new_island.constraint_set[constraint] = true
					new_island.constraints[#new_island.constraints + 1] = constraint
					new_island.needs_constraint_refresh = true
				end
			end
		end
	end

	if component_count > 1 then stats:Count("island_split") end

	clear_membership(island)

	for i = 1, #kept.dynamics do
		add_member(island, kept.dynamics[i])
	end

	for i = 1, #kept.anchors do
		add_member(island, kept.anchors[i])
	end

	for k = #pair_keys, 1, -1 do
		local key = pair_keys[k]
		local link = pair_links[key]

		if not (island.body_set[link.a] and island.body_set[link.b]) then
			pair_links[key] = nil
			remove_pair_slot(island, key)
		end
	end

	for k = #constraints, 1, -1 do
		local constraint = constraints[k]
		local body_a = constraint.Body0
		local body_b = constraint.Body1

		if
			not (
				(
					not body_a or
					island.body_set[body_a]
				)
				and
				(
					not body_b or
					island.body_set[body_b]
				)
			)
		then
			island.constraint_set[constraint] = nil
			constraints[k] = constraints[#constraints]
			constraints[#constraints] = nil
			island.needs_constraint_refresh = true
		end
	end

	island.dirty = false
end

function islands.UpdateSimulationIslands(bodies, candidate_pairs, constraints, solver, activity_epoch)
	constraints = constraints or {}
	candidate_pairs = candidate_pairs or {}

	if needs_body_scan or scanned_epoch ~= activity_epoch or scanned_count ~= #bodies then
		scanned_epoch = activity_epoch
		scanned_count = #bodies
		needs_body_scan = false

		for i = 1, #bodies do
			local body = bodies[i]

			if is_dynamic_body(body) and body_island[body] == nil then
				create_island(body)
			end
		end
	end

	local curr_links = spare_pair_links
	local curr_link_keys = spare_pair_link_keys
	table.clear(curr_links)
	list.clear(curr_link_keys)

	for i = 1, #candidate_pairs do
		local pair = candidate_pairs[i]
		local body_a, body_b = nil, nil
		local settled_epoch = pair.settled_epoch

		if settled_epoch ~= activity_epoch then
			body_a = pair.entry_a.body
			body_b = pair.entry_b.body

			-- nothing about a pair of sleeping bodies changes until one of them does
			if
				settled_epoch and
				settled_epoch >= body_a.ActivityStamp and
				settled_epoch >= body_b.ActivityStamp
			then
				settled_epoch = activity_epoch
				pair.settled_epoch = activity_epoch
			end
		end

		if settled_epoch == activity_epoch then
			local key = pair.settled_key
			local link = pair.settled_link

			if prev_pair_links[key] == link then
				if link then
					curr_links[key] = link
					curr_link_keys[#curr_link_keys + 1] = key
				end

				goto continue_pair
			end
		end

		body_a = body_a or pair.entry_a.body
		body_b = body_b or pair.entry_b.body
		local dynamic_a = is_dynamic_body(body_a)
		local dynamic_b = is_dynamic_body(body_b)
		local key = get_pair_key(pair.entry_a, pair.entry_b)
		local asleep = not (dynamic_a and body_a.Awake) and not (dynamic_b and body_b.Awake)

		if not (dynamic_a or dynamic_b) or solver and not solver:IslandPairFilter(pair) then
			if asleep then
				pair.settled_epoch = activity_epoch
				pair.settled_key = key
				pair.settled_link = nil
			end

			goto continue_pair
		end

		do
			local link = prev_pair_links[key]

			if link then
				local island = body_island[dynamic_a and body_a or body_b]

				if island then
					if link.a ~= body_a or link.b ~= body_b then
						link.a = body_a
						link.b = body_b
					end

					curr_links[key] = link
					curr_link_keys[#curr_link_keys + 1] = key
					local slot = island.pair_slot[key]

					if slot and island.pairs[slot] ~= pair then
						island.pairs[slot] = pair
					elseif not slot then
						island.pair_links[key] = link
						add_pair_slot(island, key, pair)
					end

					island = attach_body(island, body_a)
					island = attach_body(island, body_b)
				end
			else
				curr_links[key] = {a = body_a, b = body_b}
				curr_link_keys[#curr_link_keys + 1] = key
				local island = link_bodies(body_a, body_b)

				if island then
					island.pair_links[key] = curr_links[key]
					add_pair_slot(island, key, pair)
				end
			end
		end

		if asleep and curr_links[key] then
			pair.settled_epoch = activity_epoch
			pair.settled_key = key
			pair.settled_link = curr_links[key]
		end

		::continue_pair::
	end

	for i = 1, #prev_pair_link_keys do
		local key = prev_pair_link_keys[i]
		local link = prev_pair_links[key]

		if curr_links[key] == nil then
			-- a removed body has left its island already, the pair is then in the island of the other body
			local island = is_dynamic_body(link.a) and body_island[link.a] or nil

			if not island and is_dynamic_body(link.b) then
				island = body_island[link.b]
			end

			if island and island.pair_links[key] then
				island.pair_links[key] = nil
				remove_pair_slot(island, key)
				island.dirty = true
			end
		end
	end

	spare_pair_links = prev_pair_links
	spare_pair_link_keys = prev_pair_link_keys
	prev_pair_links = curr_links
	prev_pair_link_keys = curr_link_keys
	local curr_constraints = spare_constraints
	local curr_constraint_list = spare_constraint_list
	table.clear(curr_constraints)
	list.clear(curr_constraint_list)

	for i = 1, #constraints do
		local constraint = constraints[i]

		if constraint and constraint.Enabled ~= false and constraint:IsValid() then
			if prev_constraints[constraint] ~= nil then
				curr_constraints[constraint] = true
				curr_constraint_list[#curr_constraint_list + 1] = constraint
			else
				local body_a = constraint.Body0
				local body_b = constraint.Body1
				local bodies_valid = (not body_a or body_a:IsValid()) and (not body_b or body_b:IsValid())

				if bodies_valid and (is_dynamic_body(body_a) or is_dynamic_body(body_b)) then
					curr_constraints[constraint] = true
					curr_constraint_list[#curr_constraint_list + 1] = constraint
					local island = link_bodies(body_a, body_b)

					if island and not island.constraint_set[constraint] then
						island.constraint_set[constraint] = true
						island.constraints[#island.constraints + 1] = constraint
						island.needs_constraint_refresh = true
					end
				end
			end
		end
	end

	for i = 1, #prev_constraint_list do
		local constraint = prev_constraint_list[i]

		if prev_constraints[constraint] and curr_constraints[constraint] == nil then
			local island = body_island[constraint.Body0] or body_island[constraint.Body1]

			if island and island.constraint_set[constraint] then
				remove_constraint_from_island(island, constraint)
			end
		end
	end

	spare_constraints = prev_constraints
	spare_constraint_list = prev_constraint_list
	prev_constraints = curr_constraints
	prev_constraint_list = curr_constraint_list
	local island_count = #active_islands

	for i = island_count, 1, -1 do
		local island = active_islands[i]

		if island.dirty then split_island(island) end
	end

	for i = 1, #active_islands do
		local island = active_islands[i]

		if island.needs_constraint_refresh then
			island.needs_constraint_refresh = nil
			refresh_constraint_summary(island)
		end
	end

	return active_islands
end

local prepare_wakes = 0

local function wake_dynamic_body(body, awake_dynamic_bodies, newly_awoken_bodies)
	if not is_dynamic_body(body) then return false end

	if body:GetAwake() then return false end

	body:Wake()
	prepare_wakes = prepare_wakes + 1
	awake_dynamic_bodies[#awake_dynamic_bodies + 1] = body
	newly_awoken_bodies[#newly_awoken_bodies + 1] = body
	return true
end

local function prepare_island(island, stamp, newly_awoken_bodies)
	local woke_any = false
	local dynamic_bodies = island.dynamic_bodies
	local awake_dynamic_bodies = island.awake_dynamic_bodies
	local active_dynamic_count = 0
	list.clear(awake_dynamic_bodies)
	island.awake_dynamic_bodies = awake_dynamic_bodies

	for body_index = 1, #dynamic_bodies do
		local body = dynamic_bodies[body_index]

		if body:GetAwake() then
			awake_dynamic_bodies[#awake_dynamic_bodies + 1] = body
			active_dynamic_count = active_dynamic_count + 1
		end
	end

	island.active_dynamic_count = active_dynamic_count
	island.sleeping = active_dynamic_count == 0

	for body_index = 1, #(island.bodies or {}) do
		local body = island.bodies[body_index]

		if is_anchor_body(body) and is_body_transform_moving(body) then
			moved_anchor_seen[body] = stamp
		end
	end

	for body_index = 1, #dynamic_bodies do
		local body = dynamic_bodies[body_index]

		if not body:GetAwake() and body:GetGrounded() then
			local ground_body = body.GroundBody

			if
				ground_body and
				ground_body ~= body and
				(
					is_body_transform_moving(ground_body) or
					(
						is_dynamic_body(ground_body) and
						ground_body:GetAwake()
					)
				)
			then
				if wake_dynamic_body(body, awake_dynamic_bodies, newly_awoken_bodies) then
					stats:Count("wake_ground")
					active_dynamic_count = active_dynamic_count + 1
					woke_any = true
				end
			end
		end
	end

	for pair_index = 1, #(island.pairs or {}) do
		local pair = island.pairs[pair_index]
		local body_a = pair.entry_a.body
		local body_b = pair.entry_b.body

		if
			is_dynamic_body(body_a) and
			not body_a:GetAwake()
			and
			moved_anchor_seen[body_b] == stamp
		then
			if wake_dynamic_body(body_a, awake_dynamic_bodies, newly_awoken_bodies) then
				stats:Count("wake_anchor")
				active_dynamic_count = active_dynamic_count + 1
				woke_any = true
			end
		end

		if
			is_dynamic_body(body_b) and
			not body_b:GetAwake()
			and
			moved_anchor_seen[body_a] == stamp
		then
			if wake_dynamic_body(body_b, awake_dynamic_bodies, newly_awoken_bodies) then
				stats:Count("wake_anchor")
				active_dynamic_count = active_dynamic_count + 1
				woke_any = true
			end
		end
	end

	if active_dynamic_count > 0 and island.has_constraints then
		for body_index = 1, #(island.constraint_dynamic_bodies or {}) do
			local body = island.constraint_dynamic_bodies[body_index]

			if wake_dynamic_body(body, awake_dynamic_bodies, newly_awoken_bodies) then
				stats:Count("wake_constraint")
				active_dynamic_count = active_dynamic_count + 1
				woke_any = true
			end
		end
	end

	island.active_dynamic_count = active_dynamic_count
	island.sleeping = active_dynamic_count == 0
	return woke_any
end

function islands.PrepareSimulationIslands(
	simulation_islands,
	newly_awoken_bodies,
	activity_epoch,
	synced_bodies,
	active_bodies
)
	newly_awoken_bodies = newly_awoken_bodies or {}
	list.clear(newly_awoken_bodies)
	local woke_any = false
	prepare_stamp = prepare_stamp + 1
	local stamp = prepare_stamp
	prepare_wakes = 0

	if prepared_epoch ~= activity_epoch then
		list.clear(awake_islands)

		for island_index = 1, #(simulation_islands or {}) do
			local island = simulation_islands[island_index]
			island.pending = nil

			if prepare_island(island, stamp, newly_awoken_bodies) then woke_any = true end

			if island.active_dynamic_count > 0 then
				awake_islands[#awake_islands + 1] = island
			end
		end

		list.clear(pending_islands)
		prepared_epoch = activity_epoch + prepare_wakes
		return woke_any, newly_awoken_bodies
	end

	for i = 1, 2 do
		local bodies = i == 1 and synced_bodies or active_bodies

		for body_index = 1, #bodies do
			local body = bodies[body_index]

			if is_anchor_body(body) and is_body_transform_moving(body) then
				moved_anchor_seen[body] = stamp
				local set = anchor_islands[body]

				if set then
					for island in pairs(set) do
						touch_island(island)
					end
				end
			end
		end
	end

	for i = 1, #awake_islands do
		touch_island(awake_islands[i])
	end

	list.clear(awake_islands)
	local index = 1

	while index <= #pending_islands do
		local island = pending_islands[index]
		island.pending = nil
		index = index + 1

		if island_pos[island] then
			if prepare_island(island, stamp, newly_awoken_bodies) then woke_any = true end

			if island.active_dynamic_count > 0 then
				awake_islands[#awake_islands + 1] = island
			end
		end
	end

	list.clear(pending_islands)
	prepared_epoch = activity_epoch + prepare_wakes
	return woke_any, newly_awoken_bodies
end

function islands.GetAwakeIslands()
	return awake_islands
end

function islands.FinalizeSimulationIslands(simulation_islands)
	local slept_any = false

	for island_index = 1, #(simulation_islands or {}) do
		local island = simulation_islands[island_index]

		if island.has_constraints then
			local dynamic_bodies = island.dynamic_bodies
			local has_awake_dynamic_body = false
			local can_sleep_island = #dynamic_bodies > 0

			for body_index = 1, #dynamic_bodies do
				local body = dynamic_bodies[body_index]

				if body:GetAwake() then has_awake_dynamic_body = true end

				if not body:CanSleepNow() then
					can_sleep_island = false

					break
				end
			end

			if has_awake_dynamic_body and can_sleep_island then
				for body_index = 1, #dynamic_bodies do
					local body = dynamic_bodies[body_index]

					if body:GetAwake() then body:Sleep() end
				end

				if island.awake_dynamic_bodies then list.clear(island.awake_dynamic_bodies) end

				island.active_dynamic_count = 0
				island.sleeping = true
				slept_any = true
			end
		end
	end

	return slept_any
end

function islands.IsConstrainedBody(body)
	local island = body_island[body]
	return island ~= nil and island.has_constraints == true
end

function islands.IsSleepingIsland(island)
	return island and island.sleeping == true or false
end

local function detach_body_from_island(island, body)
	remove_member(island, body)
	local pair_keys = island.pair_keys

	for i = #pair_keys, 1, -1 do
		local key = pair_keys[i]
		local link = island.pair_links[key]

		if link.a == body or link.b == body then
			island.pair_links[key] = nil
			remove_pair_slot(island, key)
			island.dirty = true
		end
	end

	local constraints = island.constraints

	for i = #constraints, 1, -1 do
		local constraint = constraints[i]

		if constraint.Body0 == body or constraint.Body1 == body then
			remove_constraint_from_island(island, constraint)
			prev_constraints[constraint] = nil
		end
	end
end

function islands.RemoveConstraint(constraint)
	local island = body_island[constraint.Body0] or body_island[constraint.Body1]

	if island and island.constraint_set[constraint] then
		remove_constraint_from_island(island, constraint)
	end

	prev_constraints[constraint] = nil
end

function islands.RemoveBody(body)
	if not body then return end

	needs_body_scan = true
	body_island[body] = nil

	for i = #active_islands, 1, -1 do
		local island = active_islands[i]

		if island.body_set[body] then
			detach_body_from_island(island, body)

			if #island.dynamic_bodies == 0 then destroy_island(island) end
		end
	end
end

function islands.ResetState()
	for i = 1, #active_islands do
		island_pos[active_islands[i]] = nil
	end

	list.clear(active_islands)
	body_island = table.weak("k")
	prev_pair_links = {}
	prev_pair_link_keys = {}
	prev_constraints = {}
	prev_constraint_list = {}
	spare_pair_links = {}
	spare_pair_link_keys = {}
	spare_constraints = {}
	spare_constraint_list = {}
	next_body_rank = 0
	needs_body_scan = true
	anchor_islands = table.weak("k")
	list.clear(pending_islands)
	list.clear(awake_islands)
	prepared_epoch = -1
end

islands.ResetState()
return islands
