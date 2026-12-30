local data_files = import("goluwa/data_files.lua")
local files = import("lua/body/garment_files.lua")
local garment_check = import("lua/body/garment_check.lua")
-- which garments go together: each is worn as one thing (slot in its file), one at a time, and that says what is over what
local wardrobe = {}
-- from the inside out
wardrobe.Slots = {"under", "shoes", "legs", "top", "tie", "jacket", "neck"}
-- worn instead of a garment
wardrobe.Nothing = "nothing"
local PLACES = {}

for i, slot in ipairs(wardrobe.Slots) do
	PLACES[slot] = i
end

function wardrobe.GetSlot(garment)
	return files.GetGarment(garment).slot or "top"
end

-- does it lie on whatever is worn, on any body
local function fits_all(slot)
	return slot == "neck" or slot == "tie"
end

-- the garment for each slot out of some
function wardrobe.GetWorn(layers)
	local worn = {}

	for _, garment in ipairs(layers) do
		local slot = wardrobe.GetSlot(garment)
		worn[slot] = worn[slot] or garment
	end

	return worn
end

-- the garments of Change that can be worn: those there is no file of, or not for that slot, are left out, and so is wearing
-- nothing where something has to be. They can come from another player
function wardrobe.Clean(layers, garments)
	local out = {}

	if type(garments) ~= "table" then return out end

	for _, slot in ipairs(wardrobe.Slots) do
		local garment = garments[slot]

		if garment == wardrobe.Nothing then
			if slot ~= "shoes" and slot ~= "legs" then out[slot] = garment end
		elseif type(garment) == "table" then
			if garment_check.IsValid(garment, slot) then out[slot] = garment end
		elseif
			data_files.IsName(garment) and
			files.Garments:TryRead(garment) and
			wardrobe.GetSlot(garment) == slot
		then
			out[slot] = garment
		end
	end

	local worn = wardrobe.GetWorn(wardrobe.Change(layers, out))

	if not worn.under and not worn.top then
		for _, slot in ipairs{"under", "top"} do
			if out[slot] == wardrobe.Nothing then out[slot] = nil end
		end
	end

	return out
end

-- garments from the inside out with others in some of the slots: {[slot] = garment or wardrobe.Nothing}
function wardrobe.Change(layers, garments)
	if not next(garments) then return table.copy(layers) end

	local out, places = {}, {}

	local function add(garment, slot)
		out[#out + 1] = garment
		-- those of one slot stay in the order they had
		places[garment] = PLACES[slot] + #out * 0.001
	end

	for _, garment in ipairs(layers) do
		local slot = wardrobe.GetSlot(garment)

		if garments[slot] == nil then add(garment, slot) end
	end

	for _, slot in ipairs(wardrobe.Slots) do
		local garment = garments[slot]

		if garment and garment ~= wardrobe.Nothing then add(garment, slot) end
	end

	table.sort(out, function(a, b)
		return places[a] < places[b]
	end)

	return out
end

-- the outfits that someone can be dressed in, not a body that wears nothing
function wardrobe.GetOutfits()
	local names = {}

	for _, name in ipairs(files.GetNames(files.Outfits)) do
		if files.Outfits:Read(name).layers[1] then names[#names + 1] = name end
	end

	table.sort(names)
	return names
end

-- an outfit that has a garment and is cut on a body, or on any if that does not matter for the garment, first if it does
function wardrobe.FindWearer(garment, body, default_body, first)
	local names = wardrobe.GetOutfits()
	local any = fits_all(wardrobe.GetSlot(garment))
	table.insert(names, 1, first)

	for _, name in ipairs(names) do
		local data = files.Outfits:Read(name)

		if
			(
				any or
				(
					data.body or
					default_body
				) == body
			)
			and
			table.has_value(data.layers, garment)
		then
			return name
		end
	end
end

-- what a slot can have for clothes that are cut on a body: the garments of all outfits that are. worn is what the others have,
-- since something has to be worn around the chest, on the legs and the feet
function wardrobe.GetChoices(slot, body, default_body, worn)
	local names, seen = {}, {}

	for _, outfit in ipairs(wardrobe.GetOutfits()) do
		local data = files.Outfits:Read(outfit)

		if fits_all(slot) or (data.body or default_body) == body then
			for _, garment in ipairs(data.layers) do
				if not seen[garment] and wardrobe.GetSlot(garment) == slot then
					seen[garment] = true
					names[#names + 1] = garment
				end
			end
		end
	end

	table.sort(names)

	if
		slot == "jacket" or
		slot == "neck" or
		slot == "tie" or
		slot == "under" and
		worn.top or
		slot == "top" and
		worn.under
	then
		table.insert(names, 1, wardrobe.Nothing)
	end

	return names
end

return wardrobe
