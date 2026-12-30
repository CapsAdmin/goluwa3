local files = import("lua/body/garment_files.lua")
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

-- in centimeters, from and to for a slot are of that
garment_controls.List = {
	{key = "fit", low = -0.4, high = 4},
	{key = "length", low = -12, high = 25, slots = {legs = {-55, 10}}},
	{key = "sleeves", low = -10, high = 6},
}

local function get_places(garment, key)
	local own = places[key](files.GetGarment(garment))
	local base = places[key](files.Garments:Read(files.GetGarmentName(garment)))
	return own, base
end

-- the controls that a garment has, each as {key, low, high}
function garment_controls.Get(garment)
	local out = {}
	local base = files.Garments:Read(files.GetGarmentName(garment))

	for _, info in ipairs(garment_controls.List) do
		local first = places[info.key](base)[1]

		if first then
			local range = info.slots and info.slots[base.slot] or {info.low, info.high}
			local low, high = range[1], range[2]
			-- how far it can go until it is at its lowest
			local room = (first[1][first[2]] - first[4]) * 100

			if first[3] > 0 then
				low = math.max(low, -room)
			else
				high = math.min(high, room)
			end

			out[#out + 1] = {key = info.key, low = low, high = high}
		end
	end

	return out
end

function garment_controls.GetValue(garment, key)
	if type(garment) ~= "table" then return 0 end

	local own, base = get_places(garment, key)

	if not (own[1] and base[1]) then return 0 end

	return (own[1][1][own[1][2]] - base[1][1][base[1][2]]) * own[1][3] * 100
end

-- a garment (garment_files.GetGarment) that is like another one but for a control
function garment_controls.Change(garment, key, value)
	local name = files.GetGarmentName(garment)
	local changed = {base = name, data = table.copy(files.GetGarment(garment))}
	local own, base = get_places(changed, key)

	for i, place in ipairs(own) do
		if base[i] then
			local plain = base[i][1][base[i][2]]
			-- one that starts lower than that stays there
			place[1][place[2]] = value == 0 and
				plain or
				math.max(plain + value * 0.01 * place[3], math.min(plain, place[4]))
		end
	end

	if
		table.serialize_sorted(changed.data) == table.serialize_sorted(files.Garments:Read(name))
	then
		return name
	end

	return changed
end

return garment_controls
