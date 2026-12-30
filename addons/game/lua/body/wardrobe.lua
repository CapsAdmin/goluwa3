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

-- garments from the inside out, by the slot of each, in whatever order they were listed. Those of one slot stay in the order they had
function wardrobe.Sort(layers)
	local entries, out = {}, {}

	for i, garment in ipairs(layers) do
		entries[i] = {garment = garment, place = PLACES[wardrobe.GetSlot(garment)], index = i}
	end

	table.sort(entries, function(a, b)
		if a.place ~= b.place then return a.place < b.place end

		return a.index < b.index
	end)

	for i, entry in ipairs(entries) do
		out[i] = entry.garment
	end

	return out
end

-- garments with others in some of the slots, from the inside out: {[slot] = garment or wardrobe.Nothing}
function wardrobe.Change(layers, garments)
	local out = {}

	for _, garment in ipairs(layers) do
		if garments[wardrobe.GetSlot(garment)] == nil then
			out[#out + 1] = garment
		end
	end

	for _, slot in ipairs(wardrobe.Slots) do
		local garment = garments[slot]

		if garment and garment ~= wardrobe.Nothing then out[#out + 1] = garment end
	end

	return wardrobe.Sort(out)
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

	-- one that was saved in the character editor is of no outfit, and says what it was cut on
	for _, name in ipairs(files.GetNames(files.Garments)) do
		local data = not seen[name] and files.Garments:Read(name)

		if
			data and
			data.body and
			(
				fits_all(slot) or
				data.body == body
			)
			and
			(
				data.slot or
				"top"
			) == slot
		then
			names[#names + 1] = name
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
