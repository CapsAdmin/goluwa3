-- scenes of the games an npc can act out, see components/choreography.lua. The parts of the longer ones are picked so that
-- they work with nobody else on the stage
local Vec3 = import("goluwa/structs/vec3.lua")
local cutscenes = {}
local EMP_TOOL = "models/alyx_emptool_prop.mdl"
local CHAIR = "models/props_combine/breenchair.mdl"
cutscenes.breen = {
	-- standing, with the hands doing the talking
	{Scene = "citadel/br_synapse", Title = "doctor freeman, at the moment of synapse"},
	{Scene = "citadel/br_synapse02", Title = "i will be far away from here"},
	{Scene = "citadel/br_mock01", Title = "are you still with us?"},
	{Scene = "citadel/br_mock05", Title = "your own annihilation"},
	{Scene = "citadel/br_mock07", Title = "that was pointless"},
	{Scene = "citadel/br_mock13", Title = "your boundless energy"},
	-- the speeches over the monitors, with the most in the face and the head
	{Scene = "citadel/br_create", Title = "what have you created?"},
	{Scene = "citadel/br_mentors", Title = "your mentors are to blame"},
	{Scene = "citadel/br_freemanatlast", Title = "doctor freeman, at last"},
	{Scene = "citadel/br_circum", Title = "under other circumstances"},
	-- he sees gordon on the screen, jumps up and goes to the console
	{
		Scene = "k_lab/teleport04",
		Title = "what's the meaning of this?",
		Seat = {Model = CHAIR, Roll = Vec3(0, 0, 0.55), RollFrom = 1.3, RollTo = 2.3},
		Marks = {mark_breen_interface_1 = Vec3(1.5, 0, -1.5)},
	},
	-- this pose sits further back than the one above
	{
		Scene = "breencast/welcome",
		Title = "welcome to city 17",
		Idle = "sitpose",
		Seat = {Model = CHAIR, Offset = Vec3(0, 0, 0.4)},
	},
	-- acted with the whole body: at mossman, at alyx and for the guards
	{Scene = "citadel/breenoffice03", Title = "thanks to you, judith", From = 8.2, To = 19.9},
	{Scene = "citadel/breenoffice03", Title = "you have your mother's eyes", From = 52.7, To = 67.3},
	{Scene = "citadel/breenoffice04", Title = "guards!", From = 13.3, To = 19.3},
	-- walks while he talks
	{
		Scene = "citadel/breenoffice03b",
		Title = "how about it, doctor freeman?",
		From = 9.1,
		To = 28.8,
		Marks = {mark_breen_10c = Vec3(-2, 0, -1)},
	},
	-- panics at the console and runs
	{
		Scene = "citadel/br_controlroom",
		Title = "a host body?!",
		From = 28.6,
		To = 48,
		Marks = {mark_breen_plead_2 = Vec3(3.5, 0, 1)},
	},
}
cutscenes.mossman = {
	-- shows gordon around the lab, walking ahead of him in some
	{
		Scene = "eli_lab/mosstour01",
		Title = "i'll take you to eli",
		To = 8.4,
		Marks = {mark_mo_walk_to_lab2 = Vec3(-1.5, 0, -1.5)},
	},
	{Scene = "eli_lab/mosstour03", Title = "string based portals", Marks = {mark_mo_walk_to_lab3 = Vec3(2, 0, -1)}},
	{Scene = "eli_lab/mosstour04", Title = "i sound like a post-doc", To = 11.7},
	{Scene = "eli_lab/mosstour05", Title = "the xen relay"},
	{Scene = "k_lab/teleport03", Title = "something is drawing him away"},
	-- talks with eli, argues with alyx
	{
		Scene = "eli_lab/labtalk01",
		Title = "it's been a real honor",
		From = 46.8,
		To = 57,
		Marks = {mark_mo_out_lab1 = Vec3(-1.5, 0, -1)},
	},
	{
		Scene = "eli_lab/labtalk04",
		Title = "you misunderstand me, alyx",
		From = 16.5,
		To = 32,
		Marks = {mark_mo_alyxfight3 = Vec3(1, 0, -1.5)},
	},
	-- is caught at nova prospekt
	{
		Scene = "novaprospekt/np_teleport02",
		Title = "caught at nova prospekt",
		From = 2,
		To = 18.4,
		Marks = {mark_mossman_sec_window_1 = Vec3(2, 0, 0)},
	},
	{Scene = "novaprospekt/np_teleport03", Title = "i protected your father", From = 0.9, To = 30.5},
	{Scene = "novaprospekt/np_teleport04", Title = "never, until now", From = 12.4, To = 30},
	{Scene = "novaprospekt/np_teleport07", Title = "i'm sorry, alyx", To = 6},
	-- pleads with breen on the screen
	{Scene = "novaprospekt/np_conference01b", Title = "this is not about feelings", From = 40.5, To = 53},
	-- the citadel
	{
		Scene = "citadel/breenoffice01",
		Title = "don't struggle",
		From = 12,
		To = 31,
		Marks = {mark_moss_1a = Vec3(1.5, 0, -0.5), mark_moss_1c = Vec3(0, 0, -1)},
	},
	{
		Scene = "citadel/breenoffice03",
		Title = "the bargain for eli's life",
		To = 7.4,
		Marks = {mark_moss_3 = Vec3(1, 0, -1)},
	},
	{
		Scene = "citadel/breenoffice03b",
		Title = "it isn't necessary!",
		From = 4.2,
		To = 17.5,
		Marks = {mark_moss_3 = Vec3(1, 0, -1)},
	},
	-- turns on him with alyx's tool
	{Scene = "citadel/breenoffice04", Title = "we're stopping you", From = 6.9, To = 19, Held = EMP_TOOL},
	{
		Scene = "citadel/breenoffice04",
		Title = "don't!",
		From = 26.3,
		To = 39.24,
		Held = EMP_TOOL,
		Marks = {mark_moss_9 = Vec3(2.5, 0, 0)},
	},
	-- helps eli out of the pod
	{Scene = "citadel/breenoffice05", Title = "there's no time, alyx", From = 3.1, To = 24.75},
}

-- the ones below have more in the face than anything before them, and are for a face alone (components/scene_face.lua)
cutscenes.mossman2 = {
	{Scene = "episode_1/core/core_mossman_scene", Title = "the message from the borealis"},
}
cutscenes.alyx = {
	-- half-life 2
	{Scene = "eli_lab/labtalk03", Title = "you made it so quickly!", From = 4, To = 25},
	{Scene = "eli_lab/labtalk04", Title = "are you blaming me?", From = 14, To = 26.5},
	{Scene = "citadel/breenoffice03", Title = "held in front of her father", From = 32, To = 43.5},
	{Scene = "citadel/breenoffice03", Title = "how dare you even mention her!", From = 55, To = 77.5},
	{Scene = "citadel/breenoffice05", Title = "i'm not saying goodbye"},
	-- episode one
	{Scene = "episode_1/intro/ep1_intro_01", Title = "finds gordon alive", From = 24, To = 38.5},
	{Scene = "episode_1/intro/ep1_intro_03b", Title = "trying to reach her dad"},
	{Scene = "episode_1/al_citadel_corecomplete", Title = "at the window of the core", From = 4, To = 28},
	{Scene = "episode_1/al_stalkertrain_02", Title = "stalkers", From = 14.5, To = 39},
	{Scene = "episode_1/al_stalkertrain_02", Title = "the worst is over, or not", From = 54, To = 81},
	{Scene = "episode_1/c17/al_tunnel_01", Title = "catches her breath"},
	{Scene = "episode_1/c17/al_gship_holyterror", Title = "holy terror"},
	-- episode two
	{Scene = "outland_01/intro_alyx_hunter", Title = "the hunter"},
	{Scene = "outland_11/silo_entry_01", Title = "in her father's arms", From = 5.5, To = 25},
	{Scene = "outland_11/silo_entry_01", Title = "dad!", From = 33, To = 55},
	{Scene = "outland_11/silo_entry_04", Title = "the borealis is real?", From = 46.5, To = 56},
	{Scene = "outland_11/silo_entry_04", Title = "lean into me, dad", From = 179.5, To = 204},
	{Scene = "outtro/alyx_eli_goodbye", Title = "we did it", From = 16.5, To = 37},
	{Scene = "outtro/hangar", Title = "the advisors", From = 53, To = 78},
	{Scene = "outtro/hangar", Title = "loses her father", From = 79, To = 117.5},
	{Scene = "outtro/hangar", Title = "holds him", From = 124.5, To = 154.5},
}

for actor, scenes in pairs(cutscenes) do
	for _, scene in ipairs(scenes) do
		scene.Actor = actor
	end
end

return cutscenes
