-- scenes of the games an npc can act out, see components/choreography.lua. The parts of the longer ones are picked so that
-- they work with nobody else on the stage
local Vec3 = import("goluwa/structs/vec3.lua")
local cutscenes = {}
local EMP_TOOL = "models/alyx_emptool_prop.mdl"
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
cutscenes.mossman = {
	-- shows gordon around the lab, walking ahead of him in some
	{
		Scene = "eli_lab/mosstour01",
		To = 8.4,
		Marks = {mark_mo_walk_to_lab2 = Vec3(-1.5, 0, -1.5)},
	},
	{Scene = "eli_lab/mosstour03", Marks = {mark_mo_walk_to_lab3 = Vec3(2, 0, -1)}},
	{Scene = "eli_lab/mosstour04", To = 11.7},
	{Scene = "eli_lab/mosstour05"},
	{Scene = "k_lab/teleport03"},
	-- talks with eli, argues with alyx
	{
		Scene = "eli_lab/labtalk01",
		From = 46.8,
		To = 57,
		Marks = {mark_mo_out_lab1 = Vec3(-1.5, 0, -1)},
	},
	{
		Scene = "eli_lab/labtalk04",
		From = 16.5,
		To = 32,
		Marks = {mark_mo_alyxfight3 = Vec3(1, 0, -1.5)},
	},
	-- is caught at nova prospekt
	{
		Scene = "novaprospekt/np_teleport02",
		From = 2,
		To = 18.4,
		Marks = {mark_mossman_sec_window_1 = Vec3(2, 0, 0)},
	},
	{Scene = "novaprospekt/np_teleport03", From = 0.9, To = 30.5},
	{Scene = "novaprospekt/np_teleport04", From = 12.4, To = 30},
	{Scene = "novaprospekt/np_teleport07", To = 6},
	-- pleads with breen on the screen
	{Scene = "novaprospekt/np_conference01b", From = 40.5, To = 53},
	-- the citadel
	{
		Scene = "citadel/breenoffice01",
		From = 12,
		To = 31,
		Marks = {mark_moss_1a = Vec3(1.5, 0, -0.5), mark_moss_1c = Vec3(0, 0, -1)},
	},
	{
		Scene = "citadel/breenoffice03",
		To = 7.4,
		Marks = {mark_moss_3 = Vec3(1, 0, -1)},
	},
	{
		Scene = "citadel/breenoffice03b",
		From = 4.2,
		To = 17.5,
		Marks = {mark_moss_3 = Vec3(1, 0, -1)},
	},
	-- turns on him with alyx's tool
	{Scene = "citadel/breenoffice04", From = 6.9, To = 19, Held = EMP_TOOL},
	{
		Scene = "citadel/breenoffice04",
		From = 26.3,
		To = 39.24,
		Held = EMP_TOOL,
		Marks = {mark_moss_9 = Vec3(2.5, 0, 0)},
	},
	-- helps eli out of the pod
	{Scene = "citadel/breenoffice05", From = 3.1, To = 24.75},
}

for actor, scenes in pairs(cutscenes) do
	for _, scene in ipairs(scenes) do
		scene.Actor = actor
	end
end

return cutscenes
