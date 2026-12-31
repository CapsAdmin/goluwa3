local synth = import("goluwa/audio/synth.lua")
local generated = import("goluwa/audio/generated.lua")
local sounds = import("lua/sounds.lua")
-- the voices of the blades. Steel is recordings layered as they play (LAYERS), what an element adds is made whole by
-- goluwa/audio/synth.lua the first time the game runs and read from the disk cache after that. Nothing about the steel is
-- tuned to a chord or glitters, that is for the elements. It only rings when it hits something: in a swing it sounds like
-- a bell, and a tone that falls for the weight of a hit sounds like a kick drum
local blade_sounds = {}
blade_sounds.Recipes = {}
blade_sounds.Paths = {}
blade_sounds.Sounds = {}
-- how far the pitch of every layer strays on its own
local VARY = 0.05
-- dB SPL at 1 m of a sound played at volume 1. A plain swing plays at about 0.6 and a plain hit at about 0.9
local LEVELS = {
	swing_sword = 100,
	swing_greatsword = 101,
	swing_rapier = 100,
	swing_reaper = 101,
	swing_shovel = 100,
	cast = 98,
	hit = 103,
	hit_heavy = 104.5,
	draw = 98,
	charge = 100,
	dash = 100,
	crescent = 101,
	spin = 101,
	pierce = 104,
	rise = 101,
	slam = 109,
	finish = 109,
	block = 104,
	parry = 106.5,
	guard_break = 109,
	holy_chord = 106,
	lightning_strike = 106,
	wind_gust = 106,
	water_burst = 106,
	dark_chord = 106,
	-- the loudness measure takes hiss for louder than it is, so what tech plays needs more
	tech_swing = 104.5,
	tech_hit = 107.5,
	tech_crash = 110,
}

for _, element in ipairs{"fire", "ice", "poison", "holy", "lightning", "wind", "water", "dark"} do
	LEVELS[element .. "_swing"] = 100
	LEVELS[element .. "_hit"] = 103
end

-- tuned ones are always played at their own pitch, for they have to fit each other
local function add(name, variants, seconds, make, tuned)
	blade_sounds.Recipes[name] = {
		Variants = variants,
		Seconds = seconds,
		Make = make,
		Tuned = tuned,
		Level = assert(LEVELS[name], name),
	}
end

-- steel is recordings that are layered as they play, every layer at a pitch of its own, so no two hits are the same mix.
-- What is made here for them is only textures without a note: air, tearing and crumbling
local function texture(name, variants, seconds, make)
	blade_sounds.Recipes[name] = {Variants = variants, Seconds = seconds, Make = make}
end

for name, air in pairs{
	rapier = {Scale = 4.2, Peak = 0.055, Decay = 0.055, Release = 0.12, Q = 0.95},
	sword = {Scale = 1.15, Peak = 0.095, Decay = 0.095, Release = 0.19},
	reaper = {Scale = 0.72, Peak = 0.13, Decay = 0.12, Release = 0.23},
	shovel = {Scale = 0.4, Peak = 0.13, Decay = 0.12, Release = 0.22},
	greatsword = {Scale = 0.24, Peak = 0.15, Decay = 0.16, Release = 0.26},
} do
	texture(
		"air_" .. name,
		3,
		air.Peak + air.Release * 5,
		function(s)
			local side = s:Random(-1, 1) > 0 and 0.2 or -0.2
			s:Gust{
				Scale = air.Scale,
				Peak = air.Peak,
				Decay = air.Decay,
				Release = air.Release,
				Q = air.Q,
				From = 180 * air.Scale,
				Through = 2300 * air.Scale * s:Random(0.93, 1.07),
				To = 180 * air.Scale,
				Pan = {-side, side},
			}
			return s:Finish{}
		end
	)
end

-- the edge arrives in a few uneven scrapes and then goes through, torn into pieces that overlap and sink
local function tear(s, scrapes, contact, length, pitch)
	local edge = {Attack = 0.0015, Spread = 0.35, Gain = -2}

	for i = 1, scrapes do
		edge[i] = {
			contact * (
				i - 1 + s:Random(0, 0.7)
			) / scrapes,
			1500 * 4 ^ s:Random(0, 1),
			s:Random(0.004, 0.011),
			s:Random(-7, 0),
		}
	end

	s:Bursts(edge)
	local cut = {At = 0.012, Attack = 0.007, Fall = 0.4}
	local t = 0

	while t < length do
		local x = t / length
		cut[#cut + 1] = {
			t,
			pitch * 2 ^ (
				-1.3 * x + s:Random(-0.5, 0.5)
			),
			s:Random(0.018, 0.04) * (
				1 + x
			),
			s:Random(-5, 0) - 13 * x,
		}
		t = t + s:Random(0.01, 0.026)
	end

	s:Bursts(cut)
end

texture("tear", 5, 0.7, function(s)
	tear(s, 4, 0.028, 0.12, 2200)
	return s:Finish{}
end)

texture(
	"tear_heavy",
	4,
	1,
	function(s)
		tear(s, 5, 0.04, 0.2, 1500)
		return s:Finish{}
	end
)

-- the ground giving way under a blow
texture(
	"ground",
	3,
	1.2,
	function(s)
		s:Bursts{
			Attack = 0.006,
			Spread = 0.05,
			Fall = 0.5,
			{0, 72, 0.16, 0},
			{0.06, 45, 0.2, -3},
			{0.004, 180, 0.09, -5},
		}
		return s:Finish{HighPass = 24}
	end
)

texture(
	"crumble",
	4,
	0.9,
	function(s)
		s:Crackle{
			Time = 0.09,
			Count = 34,
			Early = 1.3,
			Low = 350,
			High = 3200,
			Length = {1.5, 11},
			Gain = 0,
		}
		s:Crackle{
			At = 0.03,
			Time = 0.7,
			Count = 90,
			Early = 2.2,
			Low = 1200,
			High = 6000,
			Length = {0.3, 2.2},
			Gain = -9,
		}
		return s:Finish{}
	end
)

-- hard thin pieces that burst apart and land one after the other
texture(
	"shatter",
	4,
	1.3,
	function(s)
		s:Crackle{
			Time = 0.06,
			Count = 60,
			Early = 1.2,
			Low = 1400,
			High = 7500,
			Length = {1.2, 9},
			Gain = 0,
		}
		s:Crackle{
			At = 0.05,
			Time = 0.95,
			Count = 70,
			Early = 2,
			Low = 2600,
			High = 9000,
			Length = {0.8, 6},
			Gain = -8,
		}
		return s:Finish{}
	end
)

local function recording(name, options)
	options.Paths = {"sounds/jrpg/" .. name .. ".wav"}
	return options
end

local function steel(options)
	options.Paths = {
		"sounds/jrpg/sword_impact/4.wav",
		"sounds/jrpg/sword_impact/5.wav",
		"sounds/jrpg/sword_impact/6.wav",
	}
	return options
end

-- steel on steel that is let ring, from where in the recordings it meets
local function clang(options)
	options.Paths = {
		"sounds/jrpg/sword_impact/1.wav",
		"sounds/jrpg/sword_impact/2.wav",
		"sounds/jrpg/sword_impact/3.wav",
		"sounds/jrpg/sword_impact/8.wav",
	}
	options.Start = 0.08
	options.FadeIn = 0.004
	return options
end

-- Gain is in dB below Level, for sounds of the same loudness. Start is where in the file it begins (0 to 1), which is how
-- the loudest moment of a long one comes in time, FadeIn (seconds) softens that
local LAYERS = {
	swing_rapier = {
		recording("woosh/1", {}),
		{Texture = "air_rapier", Gain = -7},
	},
	-- a spell as it leaves the staff, it starts at its loudest
	cast = {recording("magic/magic_cast", {})},
	swing_sword = {
		recording("woosh/6", {}),
		{Texture = "air_sword", Gain = -7},
	},
	swing_reaper = {
		recording("woosh/6", {Pitch = 0.76}),
		{Texture = "air_reaper", Gain = -7},
	},
	swing_shovel = {
		recording("woosh/3", {Pitch = 1.28, Start = 0.24, FadeIn = 0.1}),
		{Texture = "air_shovel", Gain = -7},
	},
	swing_greatsword = {
		recording("woosh/3", {Start = 0.24, FadeIn = 0.12}),
		{Texture = "air_greatsword", Gain = -7},
	},
	hit = {
		recording("impact/1", {}),
		steel{Gain = -1},
		{Texture = "tear", Gain = -8},
	},
	hit_heavy = {
		recording("impact/1", {Pitch = 0.82}),
		recording("impact/1", {Pitch = 0.6, Gain = -3}),
		steel{Pitch = 0.88, Gain = -1},
		{Texture = "tear_heavy", Gain = -8},
	},
	draw = {
		recording("woosh/1", {Pitch = 0.9}),
		recording("woosh/6", {Pitch = 0.7, Gain = -7}),
		{Texture = "air_rapier", Pitch = 0.75, Gain = -8},
	},
	-- the slow start of the greatsword's, up to where it holds
	charge = {
		recording("woosh/3", {Pitch = 0.85, FadeIn = 0.1}),
		{Texture = "air_sword", Pitch = 0.4, Gain = -9},
	},
	dash = {
		recording("woosh/6", {Pitch = 1.22}),
		recording("woosh/3", {Pitch = 1.7, Start = 0.3, FadeIn = 0.08, Gain = -6}),
		{Texture = "air_sword", Pitch = 1.3, Gain = -8},
	},
	pierce = {
		recording("woosh/1", {Pitch = 1.35, Start = 0.08}),
		recording("woosh/6", {Pitch = 1.6, Start = 0.05, Gain = -4}),
		{Texture = "air_rapier", Gain = -8},
	},
	-- one turn, the clip plays it three times
	spin = {
		recording("woosh/6", {Pitch = 0.88}),
		recording("woosh/3", {Pitch = 1.3, Start = 0.28, FadeIn = 0.12, Gain = -6}),
	},
	rise = {
		recording("woosh/3", {Pitch = 1.2, Start = 0.24, FadeIn = 0.1}),
		recording("woosh/1", {Pitch = 0.75, Gain = -5}),
		{Texture = "air_sword", Pitch = 0.8, Gain = -8},
	},
	crescent = {
		recording("woosh/6", {Pitch = 1.15}),
		recording("woosh/3", {Pitch = 0.95, Start = 0.32, FadeIn = 0.1, Gain = -2}),
		{Texture = "air_sword", Pitch = 0.65, Gain = -8},
	},
	slam = {
		recording("impact/1", {Pitch = 0.62}),
		recording("impact/1", {Pitch = 0.42, Gain = -1}),
		steel{Pitch = 0.72, Gain = -5},
		recording("woosh/3", {Pitch = 0.75, Start = 0.43, Gain = -7}),
		{Texture = "ground", Gain = -5},
	},
	finish = {
		recording("impact/1", {Pitch = 0.75}),
		recording("impact/1", {Pitch = 0.5, Gain = -2}),
		steel{Pitch = 0.86},
		recording("woosh/3", {Pitch = 0.85, Start = 0.43, Gain = -5}),
		{Texture = "tear_heavy", Gain = -7},
		{Texture = "ground", Gain = -8},
		{Texture = "crumble", Gain = -11},
	},
	-- a dull body behind the clang, nothing is cut
	block = {
		clang{},
		recording("impact/1", {Pitch = 0.8, Gain = -3}),
	},
	-- bright and short, with a ring that hangs on
	parry = {
		clang{Pitch = 1.3},
		steel{Pitch = 1.45, Gain = -4},
		recording("sword_ring/1", {Pitch = 1.25, Start = 0.38, FadeIn = 0.004, Gain = -5}),
		recording("woosh/1", {Pitch = 1.4, Gain = -9}),
	},
	guard_break = {
		clang{Pitch = 0.72},
		recording("impact/1", {Pitch = 0.6}),
		recording("impact/1", {Pitch = 0.42, Gain = -2}),
		{Texture = "shatter", Gain = -5},
		{Texture = "tear_heavy", Gain = -8},
		{Texture = "ground", Gain = -8},
	},
}

-- fire: a low soft roar with things that snap in it, over the dry sound of the blade
add(
	"fire_swing",
	4,
	1.2,
	function(s)
		local side = s:Random(-1, 1) > 0 and 0.4 or -0.4
		s:Whoosh{
			Time = 0.75,
			From = 90,
			Through = s:Random(300, 420),
			To = 110,
			Q = 0.7,
			Sharpness = 1.1,
			Peak = 0.3,
			Flutter = 0.8,
			Pan = {-side, side},
		}
		s:Whoosh{
			At = 0.03,
			Time = 0.5,
			From = 500,
			Through = s:Random(1300, 1900),
			To = 400,
			Q = 0.6,
			Peak = 0.25,
			Flutter = 0.9,
			Gain = -11,
		}
		s:Crackle{
			At = 0.1,
			Time = 0.7,
			Count = 26,
			Early = 1.4,
			Low = 900,
			High = 5000,
			Length = {0.4, 4},
			Gain = -14,
		}
		s:Reverb{T60 = {0.4, 0.4, 0.2}, Gain = -20}
		return s:Finish{Drive = 1.3}
	end
)

add(
	"fire_hit",
	4,
	1.9,
	function(s)
		s:Thump{From = 120, To = 42, Decay = 0.16, Drop = 0.06, Dirt = 0.8}
		s:Whoosh{
			Time = 1,
			From = 260,
			Through = s:Random(380, 560),
			To = 90,
			Q = 0.6,
			Sharpness = 1.1,
			Peak = 0.12,
			Flutter = 0.85,
			Gain = -2,
		}
		-- what it touches sizzles
		s:Whoosh{
			At = 0.05,
			Time = 1.2,
			From = 3500,
			Through = s:Random(5200, 6800),
			To = 4200,
			Q = 0.7,
			Sharpness = 1.6,
			Peak = 0.15,
			Flutter = 0.6,
			Gain = -17,
		}
		s:Crackle{
			At = 0.05,
			Time = 1.3,
			Count = 70,
			Early = 1.7,
			Low = 1200,
			High = 7000,
			Length = {0.3, 4},
			Gain = -11,
		}
		s:Reverb{T60 = {0.6, 0.5, 0.25}, Gain = -18}
		return s:Finish{Drive = 1.5}
	end
)

-- ice: air so cold it hisses, with frost that ticks and splits in it. No ringing, that would be a bell
add(
	"ice_swing",
	4,
	1.2,
	function(s)
		local side = s:Random(-1, 1) > 0 and 0.4 or -0.4
		s:Whoosh{
			Time = 0.6,
			From = 2600,
			Through = s:Random(5200, 7000),
			To = 3200,
			Q = 0.6,
			Sharpness = 1.4,
			Peak = 0.3,
			Flutter = 0.35,
			Pan = {-side, side},
		}
		s:Crackle{
			At = 0.08,
			Time = 0.75,
			Count = 60,
			Early = 1.3,
			Low = 3500,
			High = 13000,
			Length = {0.15, 1},
			Gain = -8,
		}
		s:Reverb{T60 = {0.3, 0.5, 0.5}, Gain = -19}
		return s:Finish{}
	end
)

add(
	"ice_hit",
	4,
	1.7,
	function(s)
		-- it splits, then the pieces come down
		s:Crackle{
			Time = 0.05,
			Count = 30,
			Early = 1.2,
			Low = 1800,
			High = 9000,
			Length = {0.4, 4},
			Gain = 1,
		}
		s:Thump{From = 200, To = 70, Decay = 0.08, Drop = 0.03, Dirt = 0.7, Gain = -4}
		s:Crackle{
			At = 0.09,
			Time = 0.12,
			Count = 34,
			Early = 1.2,
			Low = 2500,
			High = 10000,
			Length = {0.3, 2.5},
			Gain = -5,
		}
		s:Crackle{
			At = 0.15,
			Time = 1,
			Count = 90,
			Early = 1.8,
			Low = 4000,
			High = 14000,
			Length = {0.15, 1.4},
			Gain = -9,
		}
		s:Whoosh{
			At = 0.02,
			Time = 0.9,
			From = 6000,
			Through = s:Random(4200, 5400),
			To = 2600,
			Q = 0.6,
			Sharpness = 1.4,
			Peak = 0.08,
			Flutter = 0.4,
			Gain = -12,
		}
		s:Reverb{T60 = {0.5, 0.7, 0.5}, Gain = -16}
		return s:Finish{Drive = 1.4}
	end
)

-- poison: acid. Something thick that slaps and bubbles, under the hiss of what it eats
add(
	"poison_swing",
	4,
	1.3,
	function(s)
		local side = s:Random(-1, 1) > 0 and 0.4 or -0.4
		s:Whoosh{
			Time = 0.5,
			From = 160,
			Through = s:Random(520, 760),
			To = 200,
			Q = 1.4,
			Sharpness = 1.4,
			Peak = 0.35,
			Flutter = 0.95,
			Pan = {-side, side},
		}
		s:Bubbles{
			At = 0.06,
			Time = 0.55,
			Count = 22,
			Early = 1.2,
			Low = 260,
			High = 1500,
			Gain = -7,
		}
		s:Whoosh{
			At = 0.05,
			Time = 0.85,
			From = 5200,
			Through = s:Random(6500, 8000),
			To = 4600,
			Q = 0.7,
			Sharpness = 1.1,
			Peak = 0.25,
			Flutter = 0.7,
			Gain = -11,
		}
		s:Reverb{T60 = {0.3, 0.4, 0.3}, Gain = -21}
		return s:Finish{Drive = 1.2}
	end
)

add(
	"poison_hit",
	4,
	2.4,
	function(s)
		-- the slap
		s:Thump{
			From = s:Random(190, 240),
			To = 62,
			Drop = 0.035,
			Decay = 0.075,
			Dirt = 0.9,
			Drive = 2.4,
			Gain = -1,
		}
		s:Crackle{
			Time = 0.07,
			Count = 40,
			Early = 1.4,
			Low = 350,
			High = 2600,
			Length = {2, 11},
			Q = 2.2,
			Gain = 1,
		}
		-- what it threw up landing
		s:Crackle{
			At = 0.14,
			Time = 0.6,
			Count = 26,
			Early = 1.2,
			Low = 500,
			High = 2400,
			Length = {2, 9},
			Q = 2.6,
			Gain = -9,
		}
		s:Bubbles{
			At = 0.04,
			Time = 1.2,
			Count = 38,
			Early = 1.5,
			Low = 170,
			High = 1300,
			Gain = -6,
		}
		-- it eats
		s:Whoosh{
			At = 0.03,
			Time = 1.9,
			From = 7500,
			Through = s:Random(6000, 7200),
			To = 4200,
			Q = 0.6,
			Sharpness = 0.9,
			Peak = 0.1,
			Flutter = 0.55,
			Gain = -5,
		}
		s:Crackle{
			At = 0.08,
			Time = 1.6,
			Count = 420,
			Early = 1.5,
			Low = 3500,
			High = 12000,
			Length = {0.15, 1.2},
			Gain = -10,
		}
		s:Reverb{T60 = {0.45, 0.5, 0.35}, Gain = -19}
		return s:Finish{Drive = 1.4, Fade = 0.3}
	end
)

-- holy: a choir in a church. Everything it sings is out of one chord, so hits that overlap are music
do
	local C4, E4, G4, B4 = 261.63, 329.63, 392, 493.88
	local C5, D5, E5, G5, B5, E6 = 523.25, 587.33, 659.26, 783.99, 987.77, 1318.51
	local HIT = {C5, D5, E5, G5}
	local CHORD = {C5, D5, E5, G5, B5, E6}
	local BASE = {C4, G4}
	local CHURCH = {1.7, 1.5, 0.8}
	local AIRY = {{900, -6, 0.6}, {2500, 5}}

	-- a few beats of a wing
	local function flutter(s, at, gain)
		for i = 0, 4 do
			s:Whoosh{
				At = at + i * s:Random(0.075, 0.09),
				Time = 0.08,
				From = 380,
				Through = s:Random(700, 1100),
				To = 420,
				Q = 0.8,
				Sharpness = 1.6,
				Flutter = 0.3,
				Gain = gain - i * 2.5,
			}
		end
	end

	add(
		"holy_swing",
		4,
		1.4,
		function(s)
			local low = s:Pick({0, 1}) > 0.5
			s:Whoosh{
				Time = 0.6,
				From = 900,
				Through = s:Random(3200, 4400),
				To = 1300,
				Q = 0.6,
				Sharpness = 1.3,
				Peak = 0.4,
				Flutter = 0.2,
				Gain = -2,
			}
			s:Choir{
				Notes = low and {C4, G4} or {E4, B4},
				Time = 0.5,
				Attack = 0.16,
				Release = 0.3,
				Breath = 1,
				Gain = -5,
			}
			s:Reverb{T60 = CHURCH, Predelay = 0.03, Scale = 2.5, Gain = -5}
			s:Equalize{{850, -4, 0.7}}
			return s:Finish{Fade = 0.25}
		end,
		true
	)

	add(
		"holy_hit",
		5,
		1.9,
		function(s)
			s:Struck{
				Frequency = HIT[math.floor(s:Random(1, 4.999))],
				Ratios = synth.GLASS,
				Decay = 0.8,
				Strike = 1.2,
				Bright = 0.4,
				Gain = -9,
			}
			s:Thump{From = 150, To = 70, Drop = 0.03, Decay = 0.07, Gain = -9}
			s:Choir{
				Notes = HIT,
				Time = 0.75,
				Attack = 0.07,
				Release = 0.55,
				Breath = 0.9,
				Gain = -2,
			}
			flutter(s, 0.12, -13)
			s:Reverb{T60 = CHURCH, Predelay = 0.03, Scale = 2.5, Gain = -2}
			s:Equalize(AIRY)
			return s:Finish{Fade = 0.25}
		end,
		true
	)

	add(
		"holy_chord",
		3,
		3.1,
		function(s)
			s:Thump{From = 120, To = 48, Drop = 0.05, Decay = 0.22, Gain = -6}
			s:Choir{
				Notes = BASE,
				Time = 1.6,
				Attack = 0.14,
				Release = 1,
				Breath = 0.9,
				Gain = -4,
			}
			s:Choir{
				Notes = CHORD,
				Time = 1.5,
				Attack = 0.12,
				Release = 0.95,
				Breath = 0.9,
				Gain = -1,
			}
			s:Shimmer{
				Notes = CHORD,
				Time = 0.7,
				Count = 16,
				Early = 1.8,
				Low = 900,
				High = 3500,
				Ring = {0.1, 0.6},
				Gain = -16,
			}
			flutter(s, 0.25, -14)
			s:Reverb{T60 = {2.1, 1.8, 0.9}, Predelay = 0.035, Scale = 3, Gain = -1}
			s:Equalize(AIRY)
			return s:Finish{Drive = 1.1, Fade = 0.25}
		end,
		true
	)
end

-- lightning from right next to it. What small arcs do is a dense sizzle: single clicks with a body to them are pebbles
do
	local function sizzle(s, at, time, gain, early)
		s:Crackle{
			At = at,
			Time = time,
			Count = math.floor(1500 * time),
			Early = early,
			Low = 4500,
			High = 11000,
			Length = {0.4, 3},
			Q = 0.7,
			Gain = gain,
		}
	end

	add(
		"lightning_swing",
		5,
		0.8,
		function(s)
			local at = 0

			-- it catches, lets go and catches again
			for _ = 1, 4 do
				local time = s:Random(0.04, 0.16)
				sizzle(s, at, time, s:Random(-8, 0), 1.2)
				at = at + time + s:Random(0.01, 0.05)
			end

			s:Whoosh{
				Time = 0.5,
				From = 3500,
				Through = s:Random(6500, 8500),
				To = 4000,
				Q = 0.7,
				Sharpness = 1.2,
				Peak = 0.35,
				Flutter = 0.9,
				Gain = -9,
			}
			return s:Finish{Drive = 1.5, Level = 0.15}
		end
	)

	-- as big as a fight, not as a sky, and out in the open: no room and nothing with a pitch, that is a thing dropped on a floor
	add(
		"lightning_hit",
		5,
		0.8,
		function(s)
			s:Thunder{
				Distance = 2.5,
				Height = 26,
				Air = 14,
				Boom = 0.014,
				Gap = {0.008, 0.045},
				High = 6,
				Low = -5,
				Ring = 0.1,
				Strokes = 6,
				Tail = -17,
				Time = 0.75,
			}
			sizzle(s, 0.03, 0.3, -18, 1.6)
			return s:Finish{Drive = 1.8, Fade = 0.4}
		end
	)

	add(
		"lightning_strike",
		4,
		1.9,
		function(s)
			s:Thunder{
				Distance = 5,
				Height = 130,
				Air = 32,
				Boom = 0.025,
				Branches = 20,
				Gap = {0.015, 0.07},
				High = 5,
				Low = -2,
				Ring = 0.25,
				Strokes = 6,
				Tail = -15,
				Time = 1.85,
			}
			return s:Finish{Drive = 2, Fade = 0.4, HighPass = 35}
		end
	)
end

-- air and nothing else: no thump, no tone. It comes in gusts, so every layer is torn up by its Flutter
do
	-- leaves that brush past each other
	local function rustle(s, at, time, gain)
		s:Crackle{
			At = at,
			Time = time,
			Count = math.floor(900 * time),
			Early = 1.4,
			Low = 2500,
			High = 8000,
			Length = {1, 9},
			Q = 0.8,
			Gain = gain,
		}
	end

	add(
		"wind_swing",
		5,
		1,
		function(s)
			local side = s:Random(-1, 1) > 0 and 0.5 or -0.5
			s:Whoosh{
				Time = 0.6,
				From = 350,
				Through = s:Random(1500, 2200),
				To = 500,
				Q = 0.7,
				Sharpness = 1.3,
				Peak = 0.35,
				Flutter = 0.7,
				Pan = {-side, side},
			}
			s:Whoosh{
				At = 0.05,
				Time = 0.8,
				From = 2500,
				Through = s:Random(4500, 6500),
				To = 1800,
				Q = 0.6,
				Sharpness = 1.2,
				Peak = 0.3,
				Flutter = 0.9,
				Pan = {-side, side},
				Gain = -9,
			}
			return s:Finish{Drive = 1.1, Level = 0.6}
		end
	)

	add(
		"wind_hit",
		5,
		1.2,
		function(s)
			-- it slaps, the cuts that follow hiss past to either side, and it blows on
			s:Whoosh{
				Time = 0.22,
				From = 900,
				Through = s:Random(420, 600),
				To = 160,
				Q = 0.5,
				Sharpness = 1.2,
				Peak = 0.1,
				Flutter = 0.4,
			}
			local at, side = 0.02, s:Random(-1, 1) > 0 and 0.6 or -0.6

			for _ = 1, 3 do
				s:Whoosh{
					At = at,
					Time = s:Random(0.13, 0.2),
					From = 2500,
					Through = s:Random(6000, 9500),
					To = 3000,
					Q = 0.9,
					Sharpness = 2,
					Peak = 0.35,
					Flutter = 0.4,
					Pan = {-side, side},
					Gain = s:Random(-9, -5),
				}
				at, side = at + s:Random(0.05, 0.09), -side
			end

			s:Whoosh{
				At = 0.04,
				Time = 0.95,
				From = 500,
				Through = s:Random(900, 1400),
				To = 300,
				Q = 0.6,
				Sharpness = 1.2,
				Peak = 0.2,
				Flutter = 0.9,
				Gain = -6,
			}
			rustle(s, 0.08, 0.7, -17)
			return s:Finish{Drive = 1.4, Fade = 0.4}
		end
	)

	add(
		"wind_gust",
		4,
		1.6,
		function(s)
			s:Whoosh{
				Time = 0.35,
				From = 700,
				Through = s:Random(300, 420),
				To = 90,
				Q = 0.5,
				Sharpness = 1.1,
				Peak = 0.1,
				Flutter = 0.5,
			}
			-- the whirl goes around the one who hears it, higher the faster it turns
			local at, side = 0.05, 0.6

			for i = 1, 5 do
				s:Whoosh{
					At = at,
					Time = s:Random(0.32, 0.45),
					From = 450,
					Through = s:Random(1000, 1500) * (1 + 0.12 * i),
					To = 400,
					Q = 1.1,
					Sharpness = 1.4,
					Peak = 0.45,
					Flutter = 0.7,
					Pan = {-side, side},
					Gain = -2 - i * 2.2,
				}
				at, side = at + s:Random(0.11, 0.17), -side
			end

			s:Whoosh{
				At = 0.05,
				Time = 1.3,
				From = 1800,
				Through = s:Random(3500, 5000),
				To = 1200,
				Q = 0.5,
				Sharpness = 1.1,
				Peak = 0.25,
				Flutter = 0.9,
				Gain = -10,
			}
			rustle(s, 0.1, 1.1, -17)
			return s:Finish{Drive = 1.4, Fade = 0.4}
		end
	)
end

-- water is a soft rush, with drops that come in over milliseconds and ring dull, and a few bubbles in it. Short bright drops
-- crackle like fire or pebbles, and louder bubbles are slime
do
	local function drops(s, at, time, early, low, high, gain)
		s:Crackle{
			At = at,
			Time = time,
			Count = math.floor(1100 * time),
			Early = early,
			Low = low,
			High = high,
			Length = {6, 26},
			Attack = 5,
			Q = 0.7,
			Gain = gain,
		}
	end

	add(
		"water_swing",
		5,
		1,
		function(s)
			local side = s:Random(-1, 1) > 0 and 0.4 or -0.4
			s:Whoosh{
				Time = 0.55,
				From = 260,
				Through = s:Random(700, 1000),
				To = 300,
				Q = 0.6,
				Sharpness = 1.4,
				Peak = 0.35,
				Flutter = 0.5,
				Pan = {-side, side},
			}
			drops(s, 0.08, 0.55, 1.2, 450, 2600, -6)
			s:Bubbles{
				At = 0.08,
				Time = 0.5,
				Count = 14,
				Early = 1.1,
				Low = 400,
				High = 1500,
				Gain = -17,
			}
			s:Equalize{{4000, -9}}
			return s:Finish{Drive = 1, Level = 0.5}
		end
	)

	add(
		"water_hit",
		5,
		1.1,
		function(s)
			-- the slap, the sheet it throws up, and what comes down
			s:Whoosh{
				Time = 0.24,
				From = 900,
				Through = s:Random(380, 560),
				To = 200,
				Q = 0.4,
				Sharpness = 1.2,
				Peak = 0.1,
				Flutter = 0.4,
			}
			s:Whoosh{
				At = 0.02,
				Time = 0.6,
				From = 900,
				Through = s:Random(1300, 1900),
				To = 700,
				Q = 0.4,
				Sharpness = 1.2,
				Peak = 0.18,
				Flutter = 0.6,
				Gain = -3,
			}
			drops(s, 0.01, 0.45, 1.5, 350, 2600, -4)
			drops(s, 0.25, 0.6, 1.2, 600, 3000, -15)
			s:Bubbles{
				At = 0.03,
				Time = 0.5,
				Count = 22,
				Early = 1.5,
				Low = 280,
				High = 1500,
				Gain = -12,
			}
			s:Equalize{{4000, -9}}
			return s:Finish{Drive = 1.1, Fade = 0.4}
		end
	)

	add(
		"water_burst",
		4,
		1.9,
		function(s)
			s:Whoosh{
				Time = 0.45,
				From = 600,
				Through = s:Random(200, 290),
				To = 110,
				Q = 0.4,
				Sharpness = 1.1,
				Peak = 0.1,
				Flutter = 0.4,
			}
			-- the column goes up
			s:Whoosh{
				At = 0.02,
				Time = 1.1,
				From = 500,
				Through = s:Random(1000, 1500),
				To = 600,
				Q = 0.4,
				Sharpness = 1.2,
				Peak = 0.22,
				Flutter = 0.6,
				Gain = -1,
			}
			drops(s, 0.01, 0.8, 1.4, 260, 2300, -3)
			-- and comes down
			drops(s, 0.5, 1.1, 1.1, 500, 2900, -11)
			s:Bubbles{
				At = 0.05,
				Time = 1.1,
				Count = 45,
				Early = 1.3,
				Low = 200,
				High = 1300,
				Gain = -12,
			}
			s:Equalize{{4000, -9}}
			return s:Finish{Drive = 1.2, Fade = 0.4}
		end
	)
end

-- dark is a stab of voices on notes next to each other, over at once, and what it leaves in the air: tones on no scale that
-- slowly bend away from each other
do
	local C2, FS2, C3, CS3, FS3, G3 = 65.41, 92.5, 130.81, 138.59, 185, 196
	local B3, C4, CS4, FS4 = 246.94, 261.63, 277.18, 369.99
	local DULL = {{300, -2, 0.7}, {3800, -7}}

	local function stab(s, notes, time, gain)
		s:Choir{
			Notes = notes,
			Time = time,
			Attack = 0.012,
			Release = time * 0.6,
			Breath = 0.55,
			Singers = 4,
			Gain = gain,
		}
	end

	local function linger(s, at, time, gain)
		local base = s:Random(290, 430)
		s:Air{
			At = at,
			Time = time,
			Notes = {base, base * 1.063, base * 1.47},
			Overtones = 2,
			Bandwidth = 5,
			Glide = -s:Random(0.1, 0.2),
			Peak = 0.16,
			Gain = gain,
		}
		s:Air{
			At = at + time * 0.1,
			Time = time * 0.9,
			Notes = {base * 2.83, base * 3.02},
			Overtones = 1,
			Bandwidth = 4,
			Glide = s:Random(0.05, 0.12),
			Peak = 0.35,
			Gain = gain - 6,
		}
	end

	add(
		"dark_swing",
		5,
		1.1,
		function(s)
			stab(s, s:Random(0, 1) > 0.5 and {C4, CS4} or {FS3, G3}, 0.12, -11)
			s:Equalize(DULL)
			s:Whoosh{
				Time = 0.5,
				From = 200,
				Through = s:Random(480, 700),
				To = 160,
				Q = 0.8,
				Sharpness = 1.5,
				Peak = 0.4,
				Flutter = 0.7,
			}
			linger(s, 0.1, 0.95, -13)
			s:Reverb{T60 = {0.6, 0.7, 0.4}, Gain = -14}
			return s:Finish{Drive = 1.2, Fade = 0.4}
		end,
		true
	)

	add(
		"dark_hit",
		5,
		1.9,
		function(s)
			stab(s, s:Random(0, 1) > 0.5 and {C3, FS3, B3, C4} or {CS3, G3, C4, CS4}, 0.13, -6)
			s:Thump{From = 170, To = 55, Drop = 0.03, Decay = 0.07, Dirt = 0.6, Gain = 0}
			s:Equalize(DULL)
			linger(s, 0.04, 1.7, -15)
			s:Reverb{T60 = {0.8, 1.1, 0.6}, Gain = -12}
			return s:Finish{Drive = 1.5, Fade = 0.45}
		end,
		true
	)

	add(
		"dark_chord",
		4,
		3.2,
		function(s)
			stab(s, {C2, FS2, C3, CS3, G3, B3, C4, FS4}, 0.2, -5)
			s:Thump{From = 130, To = 38, Drop = 0.05, Decay = 0.2, Dirt = 0.7, Gain = 0}
			s:Equalize(DULL)
			linger(s, 0.05, 3, -13)
			-- somebody far down, more air than voice
			s:Choir{
				At = 0.15,
				Notes = {C3, CS3},
				Time = 2.4,
				Attack = 0.7,
				Release = 1.4,
				Breath = 1,
				Singers = 3,
				Bright = 0.7,
				Gain = -17,
			}
			s:Reverb{T60 = {1.2, 1.6, 0.8}, Gain = -11}
			return s:Finish{Drive = 1.6, Fade = 0.5}
		end,
		true
	)
end

-- tech is a program played as if it were a sound: sections of code, tables and packed data, all the way up in pitch, that hang
-- and stop dead. No notes
do
	-- lets the lows through less, and takes the edge off the very top
	local BRIGHT = {{350, -4, 0.7}, {12000, -4}}

	add(
		"tech_swing",
		5,
		0.45,
		function(s)
			s:Whoosh{
				Time = 0.38,
				From = 900,
				Through = s:Random(3500, 5000),
				To = 1200,
				Q = 0.7,
				Sharpness = 1.6,
				Peak = 0.4,
				Flutter = 0.6,
			}
			s:Data{Time = 0.34, Section = {0.002, 0.03}, Gaps = 0.45, Gain = -5}
			s:Equalize(BRIGHT)
			return s:Finish{Drive = 1.1, Fade = 0.2, Level = 0.35}
		end
	)

	add(
		"tech_hit",
		6,
		0.45,
		function(s)
			s:Thump{From = 190, To = 52, Drop = 0.014, Decay = 0.035, Dirt = 0.7, Gain = -4}
			s:Data{Time = 0.05, Section = {0.002, 0.008}, Gaps = 0, Decay = 0.02, Gain = 0}
			s:Data{Time = 0.32, Section = {0.003, 0.04}, Gaps = 0.22, Decay = 0.17, Gain = 0}

			if s:Random(0, 1) < 0.7 then
				s:Stutter{
					At = s:Random(0.05, 0.12),
					Length = s:Random(0.009, 0.028),
					Count = math.floor(s:Random(4, 8)),
				}
			end

			s:Equalize(BRIGHT)
			return s:Finish{Drive = 1.5, Fade = 0.12}
		end
	)

	add(
		"tech_crash",
		4,
		0.95,
		function(s)
			s:Thump{From = 150, To = 36, Drop = 0.035, Decay = 0.1, Dirt = 0.7, Gain = -1}
			s:Data{Time = 0.08, Section = {0.002, 0.01}, Gaps = 0, Decay = 0.04, Gain = 0}
			s:Data{Time = 0.6, Section = {0.004, 0.07}, Gaps = 0.15, Decay = 0.36, Gain = 1}
			s:Stutter{At = s:Random(0.16, 0.22), Length = s:Random(0.02, 0.045), Count = 5}
			-- what is still in the buffer
			s:Data{
				At = 0.66,
				Time = 0.18,
				Section = {0.002, 0.02},
				Gaps = 0.5,
				Decay = 0.08,
				Gain = -9,
			}
			s:Equalize(BRIGHT)
			return s:Finish{Drive = 1.6, Fade = 0.08}
		end
	)
end

local index = 0
local names = {}

for name in pairs(blade_sounds.Recipes) do
	names[#names + 1] = name
end

table.sort(names)

for _, name in ipairs(names) do
	local recipe = blade_sounds.Recipes[name]
	local paths = {}

	for variant = 1, recipe.Variants do
		index = index + 1
		paths[variant] = generated.Register(
			("generated/blades/%s_%d.lua"):format(name, variant),
			{
				seed = #name * 131 + variant * 977 + index,
				channels = 2,
				sample_rate = synth.SAMPLE_RATE,
				sources = {generated.SourceOf(add), generated.SourceOf(synth.New)},
				make = function(seed)
					return recipe.Make(synth.New(recipe.Seconds, seed))
				end,
			}
		)
	end

	blade_sounds.Paths[name] = paths
	recipe.Ready = {}
end

for name, layers in pairs(LAYERS) do
	for _, layer in ipairs(layers) do
		layer.Paths = layer.Paths or blade_sounds.Recipes[layer.Texture].Ready
		layer.Volume = 10 ^ ((layer.Gain or 0) / 20)
	end

	blade_sounds.Sounds[name] = {Level = LEVELS[name], Layers = layers}
end

for name, recipe in pairs(blade_sounds.Recipes) do
	if recipe.Level then
		blade_sounds.Sounds[name] = {
			Level = recipe.Level,
			Tuned = recipe.Tuned,
			Layers = {{Paths = recipe.Ready, Volume = 1, Vary = 0}},
		}
	end
end

if AUDIO and CLIENT then
	for _, layers in pairs(LAYERS) do
		for _, layer in ipairs(layers) do
			for _, path in ipairs(layer.Paths) do
				sounds.Preload(path)
			end
		end
	end

	-- one of each first, so that there is something to hear soon the first time
	for variant = 1, 8 do
		for _, name in ipairs(names) do
			local path = blade_sounds.Paths[name][variant]

			if path then
				generated.Queue(path, function()
					local key = path:sub(#"sound/" + 1)
					sounds.Preload(key)
					local ready = blade_sounds.Recipes[name].Ready
					ready[#ready + 1] = key
				end)
			end
		end
	end
end

local function pick(layer)
	local paths = layer.Paths
	local index = math.random(#paths)

	if index == layer.last then index = index % #paths + 1 end

	layer.last = index
	return paths[index]
end

-- seconds from the start of a sound to where the last of its layers is loudest
function blade_sounds.GetPeakTime(name)
	local peak = 0

	for _, layer in ipairs(blade_sounds.Sounds[name].Layers) do
		for _, path in ipairs(layer.Paths) do
			peak = math.max(peak, sounds.GetPeakTime(path, layer.Start) / (layer.Pitch or 1))
		end
	end

	return peak
end

-- with a lead every layer is loudest in that many seconds, and not started right away
function blade_sounds.Play(name, position, volume, pitch, lead)
	if volume == 0 then return end

	local sound = blade_sounds.Sounds[name]
	volume = (volume or 1) * sounds.SPLToVolume(sound.Level)

	if sound.Tuned or not pitch then pitch = 1 end

	for _, layer in ipairs(sound.Layers) do
		-- a texture that is still being made has no paths yet
		if layer.Paths[1] then
			local vary = layer.Vary or VARY
			local path = pick(layer)
			local layer_volume = volume * layer.Volume
			local layer_pitch = pitch * (layer.Pitch or 1) * math.randomf(1 - vary, 1 + vary)

			if lead then
				sounds.PlayAhead(path, lead, position, layer_volume, layer_pitch, layer.Start, layer.FadeIn)
			else
				sounds.Play(path, position, layer_volume, layer_pitch, layer.Start, layer.FadeIn)
			end
		end
	end
end

return blade_sounds
