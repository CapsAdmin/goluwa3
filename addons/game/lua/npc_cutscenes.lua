-- scenes of the games an npc can act out, see components/choreography.lua. The parts of the longer ones are picked so that
-- they work with nobody else on the stage
local Vec3 = import("goluwa/structs/vec3.lua")
local cutscenes = {}
local CHAIR = "models/props_combine/breenchair.mdl"
cutscenes.breen = {
	-- standing, with the hands doing the talking
	{Scene = "citadel/br_synapse"},
	{Scene = "citadel/br_synapse02"},
	{Scene = "citadel/br_mock01"},
	{Scene = "citadel/br_mock05"},
	{Scene = "citadel/br_mock07"},
	{Scene = "citadel/br_mock13"},
	-- the speeches over the monitors, with the most in the face and the head
	{Scene = "citadel/br_create"},
	{Scene = "citadel/br_mentors"},
	{Scene = "citadel/br_freemanatlast"},
	{Scene = "citadel/br_circum"},
	-- he sees gordon on the screen, jumps up and goes to the console
	{
		Scene = "k_lab/teleport04",
		Seat = {Model = CHAIR, Roll = Vec3(0, 0, 0.55), RollFrom = 1.3, RollTo = 2.3},
		Marks = {mark_breen_interface_1 = Vec3(1.5, 0, -1.5)},
	},
	-- this pose sits further back than the one above
	{
		Scene = "breencast/welcome",
		Idle = "sitpose",
		Seat = {Model = CHAIR, Offset = Vec3(0, 0, 0.4)},
	},
	-- acted with the whole body: at mossman, at alyx and for the guards
	{Scene = "citadel/breenoffice03", From = 8.2, To = 19.9},
	{Scene = "citadel/breenoffice03", From = 52.7, To = 67.3},
	{Scene = "citadel/breenoffice04", From = 13.3, To = 19.3},
	-- walks while he talks
	{
		Scene = "citadel/breenoffice03b",
		From = 9.1,
		To = 28.8,
		Marks = {mark_breen_10c = Vec3(-2, 0, -1)},
	},
	-- panics at the console and runs
	{
		Scene = "citadel/br_controlroom",
		From = 28.6,
		To = 48,
		Marks = {mark_breen_plead_2 = Vec3(3.5, 0, 1)},
	},
}

for _, scene in ipairs(cutscenes.breen) do
	scene.Actor = "breen"
end

return cutscenes
