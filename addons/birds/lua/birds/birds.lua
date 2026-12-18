local event = import("goluwa/event.lua")
local prefab = import("goluwa/entities/prefab.lua")
local npcs = import("lua/npcs.lua")
local brain = import("lua/birds/brain.lua")
local species_list = import("lua/birds/species.lua")
local sounds = import("lua/sounds.lua")
import("lua/components/bird.lua")
import("lua/components/bird_nest.lua")
local birds = {Species = species_list}
local generated = import("goluwa/audio/generated.lua")
local pending = {}

-- one buffer a frame is made, or read back from the disk cache, so the calls are ready a second or so after load
-- without a hitch
local function synthesize()
	local job = list.remove(pending)

	if not job then return event.destroy_tag end

	local calls, key = job[1], job[2]
	sounds.Preload(key)
	calls.Ready[key] = true
end

local function queue_calls(calls)
	if calls.queued then return end

	calls.queued = true
	local sources = {generated.SourceOf(calls.Synthesize)}

	for _, kinds in ipairs{calls.Kinds, calls.Effects} do
		for kind, info in pairs(kinds) do
			for variant = 1, info.variants do
				local key = calls.GetKey(kind, variant)
				generated.Register(
					key,
					{
						sample_rate = calls.SampleRate,
						sources = sources,
						make = function()
							return calls.Synthesize(kind, variant)
						end,
					}
				)
				pending[#pending + 1] = {calls, key}
			end
		end
	end

	event.AddListener("Update", "birds_synthesize", synthesize)
end

local BIRD_DRIVES = {Energy = true, Upkeep = true, Thirst = true, Heat = true, Wet = true}

-- a species is a table of what makes it that kind of bird: its body and voice (species.body, species.calls), how
-- big and heavy it is, how its traits and ages are rolled, what it eats, the numbers its brain goes by and its npc
-- definition for the wings motor. it becomes a spawnable prefab and an npc of its name
function birds.Register(species)
	local name = species.Name
	species.food_cache = setmetatable({}, {__mode = "k"})
	species.hard_cache = setmetatable({}, {__mode = "k"})
	species_list[name] = species
	local npc = species.Npc
	prefab.Register(
			species.Prefab,
			{
				info = {
					Category = species.Category or "npcs",
					Label = name,
					Spawnable = species.Spawnable or false,
				},
				-- an age in years (under the species' chick age is a chick that cannot fly yet), or below zero to roll one
				inputs = {
					{
						Name = "Age",
						Type = "number",
						Default = -1,
						Targets = {{Node = "root", Component = "bird", Property = "Age"}},
					},
				},
				entities = {
					{
						guid = "root",
						components = {
							bird = {Species = name},
							health = {Health = species.Health, MaxHealth = species.Health},
							ai_controller = {
								Kind = name,
								Motor = "wings",
								Faction = "wild",
								FearCap = npc.FearCap,
								AngerCap = npc.AngerCap,
								HungerCap = npc.HungerCap,
								LoyaltyCap = 0,
							},
						},
					},
				},
			}
		).builtin = true
	npc.Motor = "wings"
	npc.WalkSpeed, npc.RunSpeed, npc.CruiseSpeed = species.WalkSpeed, species.RunSpeed, species.CruiseSpeed
	npc.IsFood = function(entity)
		return brain.IsFood(species, entity)
	end
	npc.Drives = npc.Drives or BIRD_DRIVES
	npc.Prefab = species.Prefab
	npc.Behave = brain.Behave
	npcs.Register(name, npc)

	if CLIENT and AUDIO then queue_calls(species.calls) end

	return species
end

-- a species made from another with some of its fields changed; a table of named fields (the npc definition, the
-- diet) is merged into the base's, while a list or anything else replaces it
function birds.Derive(base, changes)
	local species = {}

	for key, value in pairs(base) do
		species[key] = value
	end

	-- its own npc definition, which registering fills in
	species.Npc = table.copy(base.Npc)

	for key, value in pairs(changes) do
		local old = species[key]

		if type(value) == "table" and type(old) == "table" and value[1] == nil then
			local merged = table.shallow_copy(old)

			for k, v in pairs(value) do
				merged[k] = v
			end

			species[key] = merged
		else
			species[key] = value
		end
	end

	return species
end

return birds
