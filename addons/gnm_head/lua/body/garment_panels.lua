local abs, min, max, pi = math.abs, math.min, math.max, math.pi
-- moves the panels of sewn cloth along with the solid that a garment also has. The controls of garment_controls.lua and what is dragged only
-- know the numbers of that solid: how much wider, longer and deeper it is than in the file it was made out of is put onto the
-- panels here. Where a point goes only depends on where it is in that file, so everything goes back to exactly there
local garment_panels = {}
-- about where the hip is on a body, and how long a thigh and an upper arm are. Heights of panels are turned into how far down a limb they are
local HIP, THIGH, UPPER_ARM = 0.97, 0.445, 0.26
-- how far down the arm the top of a sleeve is, as in draping.lua
local ARM_TOP = 0.05
-- how much longer a quarter of what is around the trunk or a leg gets, for how much further out it is
local QUARTER = pi / 2
-- the same for half a sleeve. Less than all around (pi), as its top is sewn into an armhole that gets less longer
local SLEEVE = 2
-- what is this close to a hem or a cuff goes all the way along with it, what is above that less and less
local NEAR = 0.05
-- how much of a cloth can be taken away between that and where it stays as it is
local MOST = 0.9
-- trousers are held at the waist, so they get wider from this far below it on, and across the crotch over this height
local WAIST, CROTCH = 0.1, 0.09
-- how much longer something with a band around the hips can get
local MOST_BANDED = 0.1
-- how much wider something with lapels can get
local MOST_OPEN = 0.025
local SAME = 1e-7

local function lerp_list(list, at)
	if at <= list[1][1] then return list[1][2] end

	for i = 2, #list do
		local a, b = list[i - 1], list[i]

		if at <= b[1] then
			return a[2] + (b[2] - a[2]) * (at - a[1]) / max(b[1] - a[1], 1e-9)
		end
	end

	return list[#list][2]
end

local function find_step(list, kind)
	for _, step in ipairs(list or {}) do
		if step.kind == kind and not step.off then return step end
	end
end

local function get_edge(panel, name)
	for _, edge in ipairs(panel.edges or {}) do
		if edge.name == name then return edge.points end
	end
end

-- x of an edge by the height, from the lowest up
local function get_side(points)
	local list = {}

	for i, p in ipairs(points) do
		list[i] = {p[2], abs(p[1])}
	end

	table.sort(list, function(a, b)
		return a[1] < b[1]
	end)

	return list
end

local function get_heights(points)
	local low, high = math.huge, -math.huge

	for _, p in ipairs(points) do
		low, high = min(low, p[2]), max(high, p[2])
	end

	return low, high
end

-- how much further out one of the solids is, by how far down it is: a list of {at, how much}. limbs has where each limb starts
local function get_widths(base, own, limbs)
	local out, gap = {}, 0

	for i, step in ipairs(base or {}) do
		local other = own and own[i]

		if other and other.kind == step.kind then
			if step.kind == "over" then
				gap = (other.gap or 0) - (step.gap or 0)
			elseif step.stations and other.stations and #step.stations == #other.stations then
				local from, start = 3, 0

				if step.kind == "limb" then from, start = 4, limbs[step.limb] end

				if start and (step.kind == "limb" or step.kind == "profile") then
					for k, station in ipairs(step.stations) do
						local sum = 0

						for n = from, 5 do
							sum = sum + (other.stations[k][n] - station[n]) / (6 - from)
						end

						out[#out + 1] = {start + station[1], sum}
					end
				end
			end
		end
	end

	if not out[1] then return {{0, gap}} end

	table.sort(out, function(a, b)
		return a[1] < b[1]
	end)

	return out
end

-- how a piece is different from the one it was made out of, in meters
local function get_change(base, own)
	local out = {
		trunk = get_widths(base.trunk, own.trunk, {}),
		arm = get_widths(base.arm, own.arm, {upper_arm = 0, lower_arm = UPPER_ARM}),
		leg = get_widths(base.leg, own.leg, {thigh = 0, shin = THIGH}),
		hem = 0,
		cuff = 0,
		collar = 0,
	}
	local halves, own_halves = find_step(base.steps, "halves"), find_step(own.steps, "halves")
	local hem, own_hem = find_step(base.steps, "hem"), find_step(own.steps, "hem")

	if halves and own_halves and halves.bottom and own_halves.bottom then
		out.hem = own_halves.bottom - halves.bottom
	elseif hem and own_hem and hem.y and own_hem.y then
		out.hem = own_hem.y - hem.y
	end

	local cuff, own_cuff = find_step(base.arm, "cuff"), find_step(own.arm, "cuff")

	if cuff and own_cuff and cuff.at and own_cuff.at then
		out.cuff = cuff.at - own_cuff.at
	end

	local collar, own_collar = find_step(base.trunk, "collar"), find_step(own.trunk, "collar")

	if collar and own_collar and collar.top and own_collar.top then
		out.collar = own_collar.top - collar.top
	end

	local neckline, own_neckline = find_step(base.steps, "neckline"), find_step(own.steps, "neckline")

	if neckline and own_neckline then
		out.neckline = {}

		for _, key in ipairs{"front", "side", "back"} do
			out.neckline[key] = (own_neckline[key] or 0) - (neckline[key] or 0)
		end
	end

	return out
end

-- what the panels of a cloth are: the lowest and the highest place that a hem, or a cuff, moves
local function get_layout(sewn)
	local out = {hem = -math.huge, stays = math.huge, by_name = {}}

	for _, panel in ipairs(sewn.panels or {}) do
		out.by_name[panel.name] = panel
		local armhole, hem = get_edge(panel, "armhole"), get_edge(panel, "hem")

		if armhole then
			local side, cutaway = get_edge(panel, "side"), get_edge(panel, "cutaway")
			local _, high = get_heights(hem)
			out.hem = max(out.hem, high)
			out.armpit = side[#side][2]
			out.shoulder = armhole[#armhole][2]
			out.stays = min(out.stays, (get_heights(armhole)))

			if cutaway then
				local _, top = get_heights(cutaway)
				out.stays = min(out.stays, top)
			end
		elseif get_edge(panel, "cap_front") then
			local _, high = get_heights(hem)
			out.sleeve = {hem = high, stays = (get_heights(get_edge(panel, "cap_front")))}
		elseif get_edge(panel, "rise") then
			local _, high = get_heights(hem)
			local _, crotch = get_heights(get_edge(panel, "inside"))
			out.hem = max(out.hem, high)
			out.stays = min(out.stays, crotch)
		end
	end

	return out
end

local function get_near(info)
	return min(NEAR, (info.stays - info.hem) * 0.3)
end

local function get_room(info)
	return (info.stays - info.hem - get_near(info)) * MOST
end

-- where a height goes when a hem goes up or down
local function move_height(info, by, y)
	if by == 0 or y >= info.stays then return y end

	by = min(by, get_room(info))
	local from = info.hem + get_near(info)
	return y + by * min((info.stays - y) / (info.stays - from), 1)
end

-- where the front of an open cloth is at a height: what is on this side of that does not get wider
local function get_opening(panel, y)
	local out = 0

	for _, name in ipairs{"opening", "cutaway"} do
		local points = get_edge(panel, name)

		if points then
			local low, high = get_heights(points)

			if y >= low - 1e-6 and y <= high + 1e-6 then
				out = max(out, lerp_list(get_side(points), y))
			end
		end
	end

	return out
end

-- returns a function(x, y) for where a place of a panel goes
local function get_mover(panel, layout, change)
	if not panel or not panel.edges then return end

	if panel.on == "arm" then
		local info = layout.sleeve

		if not info then return end

		local under = get_edge(panel, "cap_front") and get_side(get_edge(panel, "under_front"))
		-- it is sewn into an armhole, which gets longer with the trunk
		local armhole = lerp_list(change.trunk, layout.armpit or 0) * QUARTER
		return function(x, y)
			local to = move_height(info, change.cuff, y)

			if not under then return x, to end

			local wider = lerp_list(change.arm, ARM_TOP - min(to, info.stays)) * SLEEVE
			local down = min(max((info.stays - to) / 0.1, 0), 1)
			wider = wider + (armhole - wider) * 0.7 * (1 - down)
			local before = lerp_list(under, min(y, info.stays))
			local by = lerp_list(under, min(to, info.stays)) - before + wider
			return x + by * x / before, to
		end
	end

	if panel.on == "leg_front" or panel.on == "leg_back" then
		local outside, inside, rise = get_side(get_edge(panel, "outside")),
		get_side(get_edge(panel, "inside")),
		get_side(get_edge(panel, "rise"))
		local crotch, waist = inside[#inside][1], (get_heights(get_edge(panel, "waist")))
		return function(x, y)
			local to = move_height(layout, change.hem, y)
			local leg = lerp_list(change.leg, HIP - min(to, crotch)) * QUARTER
			local by, before

			if x >= 0 then
				before = lerp_list(outside, y)
				local up = min(max((to - crotch) / CROTCH, 0), 1)
				local wider = leg + (lerp_list(change.trunk, to) * QUARTER - leg) * up
				by = lerp_list(outside, to) - before + wider * min(max((waist - to) / WAIST, 0), 1)
			elseif y <= crotch then
				before = lerp_list(inside, y)
				by = lerp_list(inside, to) - before + leg
			else
				before = lerp_list(rise, y)
				by = leg * max(1 - (y - crotch) / CROTCH, 0) ^ 2
			end

			return x + by * x / before, to
		end
	end

	if panel.on ~= "front" and panel.on ~= "back" then return end

	local side = get_edge(panel, "side")
	side = side and get_side(side)
	local neck = get_edge(panel, "armhole") and
		not get_edge(panel, "opening")
		and
		change.neckline and
		get_edge(panel, "neck")
	local shoulder = neck and get_edge(panel, "shoulder")

	local function is_on_neck(x, y)
		for _, p in ipairs(neck) do
			if abs(p[1] - x) < SAME and abs(p[2] - y) < SAME then return true end
		end
	end

	return function(x, y)
		local out, way = abs(x), x < 0 and -1 or 1
		local to = move_height(layout, change.hem, y)

		if side then
			local top = side[#side][1]
			local before = lerp_list(side, y)
			local opening = min(get_opening(panel, y), before - 1e-3)
			local wider = lerp_list(change.trunk, min(to, top)) * QUARTER

			-- less and less up to the end of the shoulder, which stays
			if to > top and layout.shoulder then
				wider = wider * max(1 - (to - top) / (layout.shoulder - top), 0) ^ 2
			end

			out = out + (
					lerp_list(side, to) - before + wider
				) * max((abs(x) - opening) / (before - opening), 0)
		end

		if neck and is_on_neck(x, y) then
			local first, last = shoulder[1], shoulder[#shoulder]
			local slope = (last[2] - first[2]) / (last[1] - first[1])
			-- not further than the shoulder is long
			local wider = min(change.neckline.side, first[1] - last[1] - 0.02)
			local share = min(abs(x) / last[1], 1)
			out = out + wider * share
			to = to - (
					panel.on == "front" and
					change.neckline.front or
					change.neckline.back
				) * (
					1 - share * share
				) + slope * wider * share * share
		end

		return out * way, to
	end
end

-- calls call(table, x key, y key, mover) for each place on the panels of a cloth. An x key can be missing
local function each_place(sewn, plain, get, call)
	for i, panel in ipairs(sewn.panels or {}) do
		local from = plain.panels[i]
		local move = from and get(from.name)

		if move then
			for k, edge in ipairs(panel.edges or {}) do
				for n, p in ipairs(edge.points) do
					call(p, 1, 2, from.edges[k] and from.edges[k].points[n], move)
				end
			end

			for k, info in ipairs(panel.fuller or {}) do
				call(info.at, 1, 2, from.fuller and from.fuller[k] and from.fuller[k].at, move)
			end

			for _, key in ipairs{"pushed", "pushed_from"} do
				if panel[key] then call(panel, nil, key, from, move) end
			end
		end
	end

	for i, line in ipairs(sewn.lines or {}) do
		local from = (plain.lines or {})[i]
		local move = from and get(from.panel)

		for k, p in ipairs(move and line.points or {}) do
			call(p, 1, 2, from.points and from.points[k], move)
		end
	end

	for i, stud in ipairs(sewn.studs or {}) do
		local from = (plain.studs or {})[i]
		local move = from and not from.degrees and get(from.panel)

		if move then call(stud, "at", "y", from, move) end
	end

	for i, patch in ipairs(sewn.patches or {}) do
		local from = (plain.patches or {})[i]
		local move = from and from.at and not from.degrees and get(from.panel)

		if move then call(patch.at, 1, 2, from.at, move) end
	end
end

local function is_same(a, b)
	return table.serialize_sorted(a) == table.serialize_sorted(b)
end

-- a patch that is higher than this, as the one that the buttons of a shirt are on, gets longer with the cloth
local LONG_PATCH = 0.2

local function move_piece(piece, plain, before)
	local sewn, from = piece.sewn, plain.sewn
	local change = get_change(plain, piece)
	-- if nothing was moved yet then nothing has to be taken back
	local old = not is_same(before.sewn.panels, from.panels) and
		get_change(plain, before) or
		get_change(plain, plain)
	local layout = get_layout(from)
	local movers, old_movers = {}, {}

	local function get(name)
		movers[name] = movers[name] or get_mover(layout.by_name[name], layout, change)
		old_movers[name] = old_movers[name] or get_mover(layout.by_name[name], layout, old)
		return movers[name] and {movers[name], old_movers[name]}
	end

	-- number goes by how much further it is moved now than it was
	local function put(object, key, now, was, original)
		local value = object[key] + now - was
		object[key] = abs(value - original) < SAME and original or value
	end

	for i, patch in ipairs(sewn.patches or {}) do
		local other = (from.patches or {})[i]
		local move = other and other.at and other.size and not other.degrees and get(other.panel)

		if move and other.size[2] > LONG_PATCH then
			local x, y, half = other.at[1], other.at[2], other.size[2] / 2

			local function get_height(move)
				local _, top = move(x, y + half)
				local _, bottom = move(x, y - half)
				return top - bottom, (top + bottom) / 2
			end

			local height, middle = get_height(move[1])
			local old_height, old_middle = get_height(move[2])
			put(patch.size, 2, height, old_height, other.size[2])
			-- each_place moves its middle
			local _, own = move[1](x, y)
			local _, old_own = move[2](x, y)
			patch.at[2] = patch.at[2] + (middle - own) - (old_middle - old_own)
		end
	end

	each_place(
		sewn,
		from,
		get,
		function(object, x_key, y_key, original, move)
			if not original then return end

			local x, y = x_key and original[x_key] or 0, original[y_key]
			local new_x, new_y = move[1](x, y)
			local old_x, old_y = move[2](x, y)

			if x_key then put(object, x_key, new_x, old_x, x) end

			put(object, y_key, new_y, old_y, y)
		end
	)

	for i, panel in ipairs(sewn.panels or {}) do
		local other = from.panels[i]

		if other and other.around and other.around[1]:find("%.neck$") then
			put(panel, "height", change.collar, old.collar, other.height)
		end
	end

	local line, plain_line = sewn.tuck and sewn.tuck.line, from.tuck and from.tuck.line

	if line and plain_line and #line == #plain_line then
		-- it stays where it is on the cloth, but has to reach over all of it
		local last, original = line[#line], plain_line[#plain_line]

		local function get_wider(change)
			return max(lerp_list(change.trunk, original[2]), 0) * QUARTER
		end

		put(last, 1, get_wider(change), get_wider(old), original[1])
		put(last, 2, min(change.hem, 0), min(old.hem, 0), original[2])
	end

	return change.collar, get_change(plain, before).collar
end

local WIDTHS = {"trunk", "arm", "leg"}

-- calls call(numbers, key) for each number of the steps that says how wide something is, always in the same order
local function each_width(list, call)
	for _, step in ipairs(list or {}) do
		if step.kind == "over" then
			if step.gap then call(step, "gap") end
		elseif step.stations and (step.kind == "limb" or step.kind == "profile") then
			for _, station in ipairs(step.stations) do
				for k = step.kind == "limb" and 4 or 3, 5 do
					call(station, k)
				end
			end
		end
	end
end

-- remembers how much wider the solid of a piece is than it was made, for GetPlain
local function set_wider(piece, plain)
	local wider, any = {}, false

	for _, name in ipairs(WIDTHS) do
		local before, list = {}, {}

		each_width(plain[name], function(numbers, key)
			before[#before + 1] = numbers[key]
		end)

		each_width(piece[name], function(numbers, key)
			local by = numbers[key] - (before[#list + 1] or numbers[key])
			list[#list + 1] = abs(by) < SAME and 0 or by
			any = any or list[#list] ~= 0
		end)

		if #list == #before then wider[name] = list end
	end

	piece.sewn.wider = any and wider or nil
end

-- a piece with the solid as it was made. Only the panels of sewn cloth are wider: the cloth does not go as far out as the solid everywhere, and
-- that is what lapels lie on, what is worn over it and what is left out of the skin below it
function garment_panels.GetPlain(piece)
	local wider = piece.sewn and piece.sewn.wider

	if not wider or not next(wider) then return piece end

	local out = table.shallow_copy(piece)

	for _, name in ipairs(WIDTHS) do
		local list, count = wider[name], 0

		each_width(piece[name], function()
			count = count + 1
		end)

		-- steps were added or taken away since
		if list and #list == count then
			local i = 0
			out[name] = table.copy(piece[name])

			each_width(out[name], function(numbers, key)
				i = i + 1
				numbers[key] = numbers[key] - list[i]
			end)
		end
	end

	return out
end

-- data is a garment whose solids were changed, before what it was until then and base the one that both were made out of
function garment_panels.Move(data, base, before)
	local higher, was_higher

	for i, piece in ipairs(data.pieces) do
		local plain, last = base.pieces[i], before.pieces[i]

		if plain and last and plain.kind == piece.kind and last.kind == piece.kind then
			if piece.kind == "shell" and piece.sewn and plain.sewn and last.sewn then
				higher, was_higher = move_piece(piece, plain, last)
				set_wider(piece, plain)
			elseif higher and piece.kind == "shirt_collar" and piece.fold then
				-- it is folded over higher up
				if is_same(last.fold, plain.fold) then was_higher = 0 end

				for k, p in ipairs(piece.fold) do
					if plain.fold[k] then
						local value = p[2] + higher - was_higher
						p[2] = abs(value - plain.fold[k][2]) < SAME and plain.fold[k][2] or value
					end
				end
			end
		end
	end
end

local function get_sewn(data)
	for _, piece in ipairs(data.pieces) do
		if piece.kind == "shell" and piece.sewn then return piece.sewn end
	end
end

-- how much shorter the length or the sleeves of a garment can be made, in meters. Nil if nothing is in the way
function garment_panels.GetRoom(data, key)
	local sewn = get_sewn(data)

	if not sewn then return end

	local layout = get_layout(sewn)

	if key == "sleeves" then return layout.sleeve and get_room(layout.sleeve) end

	if key == "length" and layout.hem > 0 then return get_room(layout) end
end

-- how much longer a garment can be made, in meters. A band at the hem holds on to the hips, so that the cloth above it folds instead of
-- going further down. Nil if nothing is in the way
function garment_panels.GetMostLength(data)
	for _, seam in ipairs((get_sewn(data) or {}).seams or {}) do
		for _, edge in ipairs(seam) do
			if edge == "front.hem" or edge == "back.hem" then return MOST_BANDED end
		end
	end
end

-- how much wider a garment can be made, in meters. The front of one that is open stands off the body further on, and the lapels go
-- into it
function garment_panels.GetMostWidth(data)
	for _, piece in ipairs(data.pieces) do
		if piece.kind == "lapels" and get_sewn(data) then return MOST_OPEN end
	end
end

-- whether the panels of a garment have what a control moves
function garment_panels.HasControl(data, key)
	local sewn = get_sewn(data)

	if not sewn then return true end

	-- one that is tucked in all the way around ends where the trousers begin
	if key == "length" then return not (sewn.tuck and sewn.tuck.around) end

	-- the neck of an open collar is where that is folded
	if key == "neckline" then
		for _, panel in ipairs(sewn.panels) do
			if get_edge(panel, "armhole") and get_edge(panel, "opening") then
				return false
			end
		end
	end

	return true
end

return garment_panels
