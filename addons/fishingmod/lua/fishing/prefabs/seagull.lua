local birds = import("lua/birds/birds.lua")
local gull = import("lua/seagulls/species.lua")
local fishing = import("lua/fishing.lua")
-- the catches that are food; everything else on a line is junk to a gull
local EDIBLE = {fishing_dumb_fish = true}

-- any bait, on a hook or off it, and a fish, caught or still on the line, but nothing else from the water, and never
-- the hook; what is not fishing gear is food or not by its name
local function catch(entity)
	if entity.fishing_hook then return false end

	local item = entity.fishing_item

	if not item then return nil end

	local class = item:GetClass()
	local info = fishing.GetInfo(class)
	return info ~= nil and (info.Kind == "bait" or EDIBLE[class] == true)
end

-- the gull that turns up where people fish: the same bird, grown used to people and their bait, so bold that people
-- hardly scare it, always hungry again soon, and off with whatever it gets
birds.Register(
	birds.Derive(
		gull,
		{
			Name = "seagull",
			Prefab = "fishing_seagull",
			Category = "fishing",
			Spawnable = true,
			Health = 100,
			-- it carries off a fish the size of itself
			CarryMass = 15,
			MaxFoodMass = 30,
			CarryDistance = {12, 30},
			-- someone has to all but tread on it
			ScareDistance = {1.2, 0.6},
			Diet = {Accepts = catch},
			-- grown birds and the young of the year, never a chick, which could not have flown here
			RollAge = function()
				local roll = math.random()

				if roll < 0.25 then return math.randomf(0.3, 0.95) end

				if roll < 0.4 then return math.randomf(1, 3.4) end

				return math.randomf(3.5, 25)
			end,
			Traits = function(bird, r)
				local traits = gull.Traits(bird, r)
				traits.boldness = 0.7 + 0.3 * r(0, 1)
				return traits
			end,
			-- taken off a hook it comes free of the line, and a fish dies in its bill
			OnGrab = function(bird, entity)
				local item = entity.fishing_item

				if not item then return end

				if item.Hook ~= "" then item:Detach() end

				if item:GetKind() == "fish" then item:Kill() end
			end,
			-- fish die all around where people fish; only a gun still frightens it
			Npc = {HungerGrowth = 1 / 90, Noises = {gunshot = "fear"}},
		}
	)
)
return "fishing_seagull"
