-- the acting of half-life alyx: clips with a recorded face, and which voices go with them. Nothing in the game says how the mouth moves for
-- a line, it is recorded with the rest of the face in the clip of the character.
-- Voices are {name, when it starts in the clip}, from the scenes of the game and checked by how the jaw goes with how loud it is.
-- From and To are for the parts where they do, and where there is something to see
local performances = {}
performances.gman = {
	{
		Clip = "gman_void_01_enter",
		Title = "out of the dark",
		From = 3,
		To = 9,
		Voices = {{"04_00700", 3.88}},
	},
	{
		Clip = "gman_void_01_alt",
		Title = "what he is, and what she sees",
		To = 20.7,
		Voices = {{"04_00202", 1.16}, {"04_00203", 14.53}},
	},
	{
		Clip = "gman_void_02_alt",
		Title = "a hint of what comes",
		To = 17,
		Voices = {{"04_00204", 2}},
	},
	{
		Clip = "gman_void_03_alt",
		Title = "wishes and their limits",
		Voices = {{"04_00205", 1.82}, {"04_00206", 14}},
	},
	{Clip = "gman_void_04_alt", Title = "an offer", To = 12, Voices = {{"04_00207", 3.33}}},
	{
		Clip = "gman_prev_hire_end_v02",
		Title = "about the one before her",
		From = 27.5,
		To = 62,
		Voices = {
			{"04_00302", 28.3},
			{"04_00303", 38.8},
			{"04_00304", 46.2},
			{"04_00306", 53.5},
		},
	},
}
performances.eli = {
	{
		Clip = "eli_endscene_01",
		Title = "wakes somebody up",
		Voices = {
			{"02_01600", 0.13},
			{"02_01601", 4.9},
			{"02_01602", 7.69},
			{"02_01603", 23.12},
			{"02_01604", 26.74},
			{"02_01605", 28.15},
		},
	},
	{
		Clip = "eli_rescue_v2_fall_to_dialog",
		Title = "after the fall",
		From = 26,
		To = 71,
		Voices = {
			{"02_01510", 26.66},
			{"02_01511", 33.5},
			{"02_01512", 42.44},
			{"02_01513", 51.63},
			{"02_01514", 65.2},
		},
	},
	{
		Clip = "eli_hallway_eli_choreo",
		Title = "hurt",
		From = 12,
		To = 30,
		Voices = {{"02_01107", 12.73}, {"02_01300", 22.5}, {"02_01301", 26.5}},
	},
	{Clip = "eli_rescue_nag_1_anim", Title = "hangs on", Voices = {{"02_01503", 0.01}}},
	{
		Clip = "eli_rescue_nag_2_anim",
		Title = "still hangs on",
		Voices = {{"02_01500", 0.04}, {"02_01504", 1.33}},
	},
	{Clip = "eli_rescue_nag_3_anim", Title = "barely hangs on", Voices = {{"02_01506", 0.03}}},
}
performances.olga = {
	{
		Clip = "olga_laundry_final_main_and_exit_face_only",
		Title = "behind the window",
		Voices = {{"13_00114", 0.08}, {"13_00102", 0.54}, {"13_00103", 9.83}},
	},
	{
		Clip = "olga_alley_final_full_enter_main_exit",
		Title = "in the alley",
		Voices = {{"13_00112", 1.74}, {"13_00105", 2.38}, {"13_00106", 5.27}, {"13_00107", 13.81}},
	},
	{
		Clip = "olga_laundry_final_approach_window_face_only",
		Title = "comes to the window",
		Voices = {{"13_00110", 4}},
	},
}
performances.larry = {
	{
		Clip = "larry_hanging_idle_01",
		Title = "upside down",
		To = 121,
		Voices = {
			{"12_00005", 0},
			{"12_00003", 3.9},
			{"12_00001", 15.13},
			{"12_50004", 24.75},
			{"12_50001", 38.17},
			{"12_00002", 47.94},
			{"12_50000", 62.43},
			{"12_50003", 74.08},
			{"12_50002", 90.42},
			{"12_50018", 104.53},
		},
	},
	{
		Clip = "larry_drop_01",
		Title = "back on the ground",
		Voices = {
			{"12_00027", 1.63},
			{"12_00028", 8.22},
			{"12_00029", 10.1},
			{"12_00030", 14.06},
			{"12_00031", 16.52},
			{"12_00032", 19.73},
			{"12_00033", 21.74},
		},
	},
	{
		Clip = "larry_coughtalk_01_alt",
		Title = "do not cough",
		Voices = {{"12_00041", 0.67}, {"12_00509", 5.36}, {"12_00511", 10.55}},
	},
}

for actor, list in pairs(performances) do
	for _, performance in ipairs(list) do
		performance.Actor = actor
	end
end

return performances
