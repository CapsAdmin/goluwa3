local files = import("lua/body/garment_files.lua")
local garment_panels = import("lua/body/garment_panels.lua")
-- a few simple things that can be changed of any garment without knowing what it is made of: each moves some of its numbers by the same
-- length from where the garment that it was made out of has them
local garment_controls = {}

local function each_step(data, lists, call)
	for _, piece in ipairs(data.pieces) do
		if piece.kind == "shell" then
			for _, list in ipairs(lists) do
				for _, step in ipairs(piece[list] or {}) do
					call(step, piece)
				end
			end
		end
	end
end

-- what a control moves, as {table, key, which way, the lowest it can be}
local places = {}

function places.fit(data)
	local out, gaps = {}, {}

	if data.slot == "shoes" or data.slot == "tie" or data.slot == "neck" then
		return out
	end

	each_step(data, {"trunk", "arm", "leg"}, function(step)
		-- where the numbers of a station are that say how wide it is
		local from, to = 3, 5

		if step.kind == "limb" then from = 4 end

		if step.kind == "limb" or step.kind == "profile" then
			for _, station in ipairs(step.stations or {}) do
				for i = from, to do
					out[#out + 1] = {station, i, 1, 0.01}
				end
			end
		elseif step.kind == "over" and step.gap then
			gaps[#gaps + 1] = {step, "gap", 1, 0.0005}
		end
	end)

	-- the first one tells how far it is, which these cannot when they are at their lowest
	for _, place in ipairs(gaps) do
		out[#out + 1] = place
	end

	return out
end

function places.length(data)
	local out = {}
	local bottoms = {}

	-- a long coat ends where what hangs from it does
	for _, piece in ipairs(data.pieces) do
		if piece.kind == "skirt" and piece.length then
			out[#out + 1] = {piece, "length", 1, 0.1}
		end
	end

	if out[1] then return out end

	-- one that is open in front ends where that does
	each_step(data, {"steps"}, function(step, piece)
		if step.kind == "halves" and step.bottom then
			bottoms[piece] = step.bottom
			out[#out + 1] = {step, "bottom", -1, 0.03}
		end
	end)

	each_step(data, {"steps"}, function(step, piece)
		if
			step.kind == "hem" and
			step.y and
			(
				not bottoms[piece] or
				bottoms[piece] == step.y
			)
		then
			out[#out + 1] = {step, "y", -1, 0.03}
		end
	end)

	return out
end

function places.sleeves(data)
	local out = {}

	each_step(data, {"arm"}, function(step)
		if step.kind == "cuff" and step.at then
			out[#out + 1] = {step, "at", 1, 0.04}
		end
	end)

	return out
end

-- the hole for the neck
function places.neckline(data)
	local out = {}

	each_step(data, {"steps"}, function(step)
		if step.kind == "neckline" then
			-- it goes down in front more than it gets wider
			for key, share in pairs{front = 1, side = 0.45, back = 0.2} do
				if step[key] then
					table.insert(out, key == "front" and 1 or #out + 1, {step, key, share, 0.06})
				end
			end
		end
	end)

	return out
end

function places.collar(data)
	local out = {}

	each_step(data, {"trunk", "steps"}, function(step)
		if step.kind == "collar" and step.top then
			table.insert(out, 1, {step, "top", 1, 1.5})
		elseif step.kind == "top" and step.y and data.slot ~= "legs" then
			out[#out + 1] = {step, "y", 1, 1.5}
		end
	end)

	return out[1] and out[1][1].kind == "collar" and out or {}
end

-- in centimeters, from and to for a slot are of that
garment_controls.List = {
	{key = "fit", low = -0.4, high = 4},
	{key = "length", low = -12, high = 25, slots = {legs = {-55, 10}}},
	{key = "sleeves", low = -10, high = 6},
	{key = "neckline", low = -3, high = 10},
	{key = "collar", low = -3, high = 2},
}

local function find_places(data, key)
	return garment_panels.HasControl(data, key) and places[key](data) or {}
end

local function get_places(garment, key)
	local own = find_places(files.GetGarment(garment), key)
	local base = find_places(files.Garments:Read(files.GetGarmentName(garment)), key)
	return own, base
end

-- the controls that a garment has, each as {key, low, high}
function garment_controls.Get(garment)
	local out = {}
	local base = files.Garments:Read(files.GetGarmentName(garment))

	for _, info in ipairs(garment_controls.List) do
		local first = find_places(base, info.key)[1]

		-- it can have been taken away from this one (garment_construction.lua)
		if first and find_places(files.GetGarment(garment), info.key)[1] then
			local range = info.slots and info.slots[base.slot] or {info.low, info.high}
			local low, high = range[1], range[2]
			-- how far it can go until it is at its lowest
			local room = (first[1][first[2]] - first[4]) * 100 / math.abs(first[3])

			if first[3] > 0 then
				low = math.max(low, -room)
			else
				high = math.min(high, room)
			end

			-- the skirt of a long coat is no panel
			local panel_room = first[1].kind ~= "skirt" and garment_panels.GetRoom(base, info.key)

			if panel_room then low = math.max(low, -panel_room * 100) end

			local most = info.key == "length" and
				garment_panels.GetMostLength(base) or
				info.key == "fit" and
				garment_panels.GetMostWidth(base)

			if most then high = math.min(high, most * 100) end

			out[#out + 1] = {key = info.key, low = low, high = high}
		end
	end

	return out
end

function garment_controls.GetValue(garment, key)
	if type(garment) ~= "table" then return 0 end

	local own, base = get_places(garment, key)

	if not (own[1] and base[1]) then return 0 end

	return (own[1][1][own[1][2]] - base[1][1][base[1][2]]) / own[1][3] * 100
end

-- a garment that was made out of one of that name, which is only the name if nothing is different
function garment_controls.Make(name, data)
	local changed = {base = name, data = data}

	if
		table.serialize_sorted(changed.data) == table.serialize_sorted(files.Garments:Read(name))
	then
		return name
	end

	return changed
end

-- before is the garment that was changed
local function finish(changed, before)
	if before then
		garment_panels.Move(changed.data, files.Garments:Read(changed.base), files.GetGarment(before))
	end

	return garment_controls.Make(changed.base, changed.data)
end

-- the garment with another one of its shape's widths: get(limb, at) says how much wider it is than it was made, in centimeters, where limb is nil and
-- at a height for the trunk, and at is how far down the limb otherwise. The third argument is how much wider it was before
function garment_controls.ChangeWidths(garment, get)
	local changed = {
		base = files.GetGarmentName(garment),
		data = table.copy(files.GetGarment(garment)),
	}
	local base = garment_controls.GetStations(files.Garments:Read(changed.base))

	for i, station in ipairs(garment_controls.GetStations(changed.data)) do
		if base[i] then
			for k = station.from, 5 do
				local plain = base[i].numbers[k]
				local by = get(station.limb, station.numbers[1], (station.numbers[k] - plain) * 100)
				station.numbers[k] = math.abs(by) < 1e-4 and
					plain or
					math.max(plain + by * 0.01, math.min(plain, 0.01))
			end
		end
	end

	return finish(changed, garment)
end

-- where the numbers of a garment say how wide it is: {numbers, from, limb}, the widths are those from there to the fifth
function garment_controls.GetStations(data)
	local out = {}

	each_step(data, {"trunk", "arm", "leg"}, function(step)
		if step.stations and (step.kind == "limb" or step.kind == "profile") then
			for _, station in ipairs(step.stations) do
				out[#out + 1] = {
					numbers = station,
					from = step.kind == "limb" and 4 or 3,
					limb = step.kind == "limb" and step.limb or nil,
				}
			end
		end
	end)

	return out
end

local function get_hem(piece)
	for _, step in ipairs(piece.steps or {}) do
		if step.kind == "halves" and step.bottom then return step.bottom end
	end

	for _, step in ipairs(piece.steps or {}) do
		if step.kind == "hem" and step.y then return step.y end
	end
end

-- the hull around the trunk ends a bit below the hem, and has to go down with it
local function lower_trunk(data, base)
	for i, piece in ipairs(data.pieces) do
		local plain = base.pieces[i]
		local hem, plain_hem = get_hem(piece), plain and get_hem(plain)

		for k, step in ipairs(hem and plain_hem and piece.trunk or {}) do
			local plain_step = plain.trunk and plain.trunk[k]

			if
				step.kind == "profile" and
				step.stations and
				plain_step and
				plain_step.kind == "profile"
			then
				local y = plain_step.stations[1][1]

				if y <= plain_hem then
					step.stations[1][1] = math.min(y, y + hem - plain_hem)
				end
			end
		end
	end
end

-- the garment with what a control moves as it was made
function garment_controls.Reset(garment, key)
	local changed = {
		base = files.GetGarmentName(garment),
		data = table.copy(files.GetGarment(garment)),
	}
	local own, base = get_places(changed, key)

	-- with others in it there is nothing to go back to but the length that it was moved by
	if #own ~= #base then return garment_controls.Change(garment, key, 0) end

	for i, place in ipairs(own) do
		place[1][place[2]] = base[i][1][base[i][2]]
	end

	if key == "length" then
		lower_trunk(changed.data, files.Garments:Read(changed.base))
	end

	return finish(changed, garment)
end

function garment_controls.HasControl(garment, key)
	return find_places(files.GetGarment(garment), key)[1] ~= nil
end

-- what cloth a garment can be made of: that of the others that are of cloth. Nil for one that is not
function garment_controls.GetMaterials()
	if garment_controls.materials then return garment_controls.materials end

	local out, seen = {}, {}

	for _, name in ipairs(files.GetNames(files.Garments)) do
		local data = files.Garments:Read(name)

		if garment_controls.IsCloth(data) and not seen[data.material] then
			seen[data.material] = true
			out[#out + 1] = data.material
		end
	end

	table.sort(out)
	garment_controls.materials = out
	return out
end

function garment_controls.IsCloth(data)
	return data.material ~= nil and
		data.slot ~= "shoes" and
		data.slot ~= "tie" and
		data.slot ~= "neck"
end

function garment_controls.ChangeMaterial(garment, material)
	local changed = {
		base = files.GetGarmentName(garment),
		data = table.copy(files.GetGarment(garment)),
	}
	changed.data.material = material
	return finish(changed)
end

-- how much wider a garment can be made, in centimeters, nil if nothing is in the way
function garment_controls.GetMostWidth(garment)
	local most = garment_panels.GetMostWidth(files.Garments:Read(files.GetGarmentName(garment)))
	return most and most * 100
end

-- how much wider a garment is than it was made around a place, in centimeters
function garment_controls.GetWidth(garment, limb, at)
	local base = garment_controls.GetStations(files.Garments:Read(files.GetGarmentName(garment)))
	local nearest, width = math.huge, 0

	for i, station in ipairs(garment_controls.GetStations(files.GetGarment(garment))) do
		local far = math.abs(station.numbers[1] - at)

		if station.limb == limb and base[i] and far < nearest then
			nearest, width = far, (station.numbers[5] - base[i].numbers[5]) * 100
		end
	end

	return width
end

-- a garment (garment_files.GetGarment) that is like another one but for a control
function garment_controls.Change(garment, key, value)
	local name = files.GetGarmentName(garment)
	local changed = {base = name, data = table.copy(files.GetGarment(garment))}
	local own, base = get_places(changed, key)
	local before = garment_controls.GetValue(garment, key)

	-- where a number is that was only moved by this control
	local function get_moved(place, plain, by)
		-- one that starts lower than that stays there
		return by == 0 and
			plain or
			math.max(plain + by * 0.01 * place[3], math.min(plain, place[4]))
	end

	for i, place in ipairs(own) do
		local number = place[1][place[2]]
		local plain = base[i] and base[i][1][base[i][2]]

		if plain and math.abs(number - get_moved(place, plain, before)) < 1e-6 then
			place[1][place[2]] = get_moved(place, plain, value)
		else
			-- it was changed by itself as well, which stays
			place[1][place[2]] = get_moved(place, number, value - before)
		end
	end

	if key == "length" then lower_trunk(changed.data, files.Garments:Read(name)) end

	return finish(changed, garment)
end

return garment_controls
