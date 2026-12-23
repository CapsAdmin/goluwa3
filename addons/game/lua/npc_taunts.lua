local taunts = {}
-- subtitles for voice lines whose own transcript is wrong
taunts.Captions = {
	["vo/citadel/br_oheli09.wav"] = "...intersect... Impossible to describe with our limited vocabulary!",
	["vo/citadel/br_gravgun.wav"] = "What's this? Oh, put it over there.",
	["vo/citadel/br_laugh01.wav"] = "*laughter*",
	["vo/citadel/br_playgame_c.wav"] = "Maybe you'll do it for one of them.",
	["vo/citadel/br_guest_f.wav"] = "If I'd known you were going to come straight up to my office, I wouldn't have bothered hunting you in the first place.",
}
-- a taunt is one voice line or several said in a row
taunts.breen = {
	Greet = {
		{"vo/citadel/br_guest_a.wav"},
		{"vo/k_lab/br_thereheis.wav"},
		{"vo/citadel/br_guest_f.wav"},
		{"vo/citadel/br_mock01.wav"},
	},
	Hurt = {
		{"vo/citadel/br_mock05.wav"},
		{"vo/citadel/br_mock13.wav"},
		{"vo/novaprospekt/br_leeway01.wav"},
		{"vo/novaprospekt/br_loyalties.wav"},
		{"vo/breencast/br_instinct08.wav"},
		{"vo/citadel/br_rabble_b.wav"},
	},
	Miss = {
		{"vo/citadel/br_mock04.wav"},
		{"vo/citadel/br_mock06.wav"},
		{"vo/citadel/br_mock07.wav"},
		{"vo/citadel/br_laugh01.wav"},
	},
	Idle = {
		{"vo/citadel/br_mock04.wav"},
		{"vo/citadel/br_bidder_a.wav"},
		{"vo/citadel/br_mock06.wav"},
		{"vo/citadel/br_laugh01.wav"},
	},
	Revive = {
		{"vo/citadel/br_mock07.wav"},
		{"vo/citadel/br_mock09.wav"},
		{"vo/citadel/br_laugh01.wav"},
	},
	Physgun = {{"vo/citadel/br_gravgun.wav"}},
	Crowd = {{"vo/citadel/br_nothingtosay_a.wav", "vo/citadel/br_nothingtosay_b.wav"}},
	Rare = {
		{
			"vo/citadel/br_gift_a.wav",
			"vo/citadel/br_gift_b.wav",
			"vo/citadel/br_gift_c.wav",
		},
		{"vo/citadel/br_playgame_c.wav"},
		{"vo/citadel/br_oheli09.wav"},
	},
}
return taunts
