local synth = import("goluwa/audio/synth.lua")
local generated = import("goluwa/audio/generated.lua")
local sounds = import("lua/sounds.lua")
-- the voices of the blades, made by goluwa/audio/synth.lua the first time the game runs and read from the disk cache after
-- that. Every one is a few dry layers: the air it moves, the steel that is struck and the weight below. Nothing in them is
-- tuned to a chord or glitters, that is for what an element adds. Steel only rings
-- when it hits something: in a swing it sounds like a bell
local blade_sounds = {}
blade_sounds.Recipes = {}
blade_sounds.Paths = {}
local ready = {}
local last = {}
-- dB SPL at 1 m of a sound played at volume 1. A plain swing plays at about 0.6 and a plain hit at about 0.9
local LEVELS = {
	swing_sword = 100,
	swing_greatsword = 101,
	swing_rapier = 100,
	swing_reaper = 101,
	swing_shovel = 100,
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

add(
	"swing_sword",
	4,
	1.2,
	function(s)
		local side = s:Random(-1, 1) > 0 and 0.45 or -0.45
		s:Whoosh{
			Time = 0.4,
			From = 240,
			Through = s:Random(1200, 1700),
			To = 380,
			Q = 0.8,
			Sharpness = 1.7,
			Peak = 0.4,
			Pan = {-side, side},
		}
		s:Whoosh{
			At = 0.03,
			Time = 0.34,
			From = 1700,
			Through = s:Random(7500, 9500),
			To = 2400,
			Sharpness = 2.4,
			Pan = {-side, side},
			Gain = -8,
		}
		s:Reverb{T60 = {0.4, 0.5, 0.3}, Gain = -20}
		return s:Finish{Drive = 1.1}
	end
)

add(
	"swing_greatsword",
	3,
	1.5,
	function(s)
		local side = s:Random(-1, 1) > 0 and 0.4 or -0.4
		s:Whoosh{
			Time = 0.62,
			From = 70,
			Through = s:Random(330, 460),
			To = 95,
			Q = 0.7,
			Sharpness = 1.5,
			Peak = 0.45,
			Flutter = 0.55,
			Pan = {-side, side},
		}
		s:Whoosh{
			At = 0.08,
			Time = 0.46,
			From = 500,
			Through = s:Random(2300, 3100),
			To = 700,
			Sharpness = 2,
			Pan = {-side, side},
			Gain = -7,
		}
		s:Crackle{
			At = 0.1,
			Time = 0.8,
			Count = 110,
			Early = 1.3,
			Low = 700,
			High = 6000,
			Length = {0.3, 3},
			Gain = -15,
		}
		s:Reverb{T60 = {0.55, 0.6, 0.3}, Gain = -19}
		return s:Finish{Drive = 1.4}
	end
)

add(
	"swing_rapier",
	4,
	0.95,
	function(s)
		s:Whoosh{
			Time = 0.22,
			From = 900,
			Through = s:Random(4200, 5600),
			To = 1400,
			Q = 1.2,
			Sharpness = 2,
			Peak = 0.35,
			Flutter = 0.15,
		}
		s:Whoosh{
			At = 0.01,
			Time = 0.18,
			From = 5000,
			Through = 13000,
			To = 6000,
			Sharpness = 2,
			Gain = -7,
		}
		s:Reverb{T60 = {0.3, 0.45, 0.35}, Gain = -20}
		return s:Finish{}
	end
)

add(
	"swing_reaper",
	3,
	1.5,
	function(s)
		local side = s:Random(-1, 1) > 0 and 0.6 or -0.6
		s:Whoosh{
			Time = 0.55,
			From = 150,
			Through = s:Random(800, 1050),
			To = 190,
			Q = 1.6,
			Sharpness = 1.5,
			Flutter = 0.5,
			Pan = {-side, side},
		}
		s:Whoosh{
			At = 0.05,
			Time = 0.42,
			From = 1200,
			Through = 5200,
			To = 900,
			Q = 1.8,
			Sharpness = 2.2,
			Gain = -9,
		}
		s:Reverb{T60 = {0.7, 0.9, 0.4}, Gain = -17}
		return s:Finish{Drive = 1.1}
	end
)

add(
	"swing_shovel",
	3,
	1.2,
	function(s)
		s:Whoosh{
			Time = 0.5,
			From = 110,
			Through = s:Random(520, 700),
			To = 150,
			Q = 0.9,
			Sharpness = 1.6,
			Flutter = 0.7,
		}
		s:Whoosh{
			At = 0.06,
			Time = 0.36,
			From = 900,
			Through = 3300,
			To = 1100,
			Sharpness = 2,
			Flutter = 0.6,
			Gain = -9,
		}
		s:Reverb{T60 = {0.45, 0.5, 0.25}, Gain = -20}
		return s:Finish{Drive = 1.2}
	end
)

add(
	"hit",
	5,
	1.4,
	function(s)
		s:Crackle{
			Time = 0.018,
			Count = 16,
			Early = 1.5,
			Low = 1500,
			High = 7000,
			Length = {0.5, 3.5},
			Gain = 1,
		}
		s:Thump{
			From = s:Random(170, 220),
			To = 52,
			Drop = 0.03,
			Decay = 0.1,
			Dirt = 0.75,
			Drive = 2.6,
			Gain = -1,
		}
		s:Whoosh{
			Time = 0.24,
			From = 7000,
			Through = s:Random(2600, 3600),
			To = 450,
			Peak = 0.05,
			Sharpness = 1.1,
			Q = 0.7,
			Gain = -3,
		}
		s:Struck{
			At = 0.002,
			Frequency = {850, 1300},
			Decay = 0.45,
			Strike = 1.3,
			Bright = 0.85,
			Bend = 0.02,
			Gain = -11,
		}
		s:Crackle{
			At = 0.02,
			Time = 0.75,
			Count = 110,
			Early = 2.8,
			Low = 2400,
			High = 11000,
			Length = {0.15, 1.2},
			Gain = -13,
		}
		s:Reverb{T60 = {0.45, 0.6, 0.35}, Gain = -18}
		return s:Finish{Drive = 1.6}
	end
)

add(
	"hit_heavy",
	4,
	2,
	function(s)
		s:Crackle{
			Time = 0.03,
			Count = 26,
			Early = 1.4,
			Low = 700,
			High = 5500,
			Length = {1, 7},
			Gain = 1,
		}
		s:Thump{
			From = s:Random(130, 165),
			To = 36,
			Drop = 0.05,
			Decay = 0.2,
			Dirt = 0.8,
			Drive = 3.2,
			Gain = 2,
		}
		s:Whoosh{
			Time = 0.5,
			From = 4500,
			Through = s:Random(1500, 2100),
			To = 200,
			Peak = 0.04,
			Sharpness = 1.2,
			Q = 0.6,
			Gain = -2,
		}
		s:Struck{
			At = 0.003,
			Frequency = {260, 340},
			Ratios = synth.PLATE,
			Decay = 0.78,
			Strike = 2.5,
			Bright = 0.86,
			Gain = -9,
		}
		s:Struck{
			At = 0.006,
			Frequency = {900, 1150},
			Decay = 0.54,
			Strike = 1.2,
			Bright = 0.85,
			Gain = -14,
		}
		s:Crackle{
			At = 0.03,
			Time = 1.1,
			Count = 170,
			Early = 2.6,
			Low = 1500,
			High = 10000,
			Length = {0.2, 2},
			Gain = -13,
		}
		s:Reverb{T60 = {0.75, 0.85, 0.4}, Gain = -17}
		return s:Finish{Drive = 2}
	end
)

add(
	"slam",
	3,
	2.8,
	function(s)
		s:Thump{
			From = 115,
			To = 30,
			Drop = 0.07,
			Decay = 0.34,
			Dirt = 0.85,
			Drive = 3.5,
			Gain = 3,
		}
		s:Thump{
			At = 0.075,
			From = 80,
			To = 27,
			Drop = 0.1,
			Decay = 0.5,
			Dirt = 0.9,
			Drive = 2,
			Gain = -3,
		}
		s:Crackle{
			Time = 0.05,
			Count = 34,
			Early = 1.3,
			Low = 400,
			High = 4000,
			Length = {1.5, 11},
			Gain = 0,
		}
		s:Whoosh{
			Time = 1.3,
			From = 3000,
			Through = s:Random(850, 1100),
			To = 90,
			Peak = 0.02,
			Sharpness = 1.6,
			Q = 0.55,
			Flutter = 0.6,
			Gain = -2,
		}
		-- what it threw up coming down again
		s:Crackle{
			At = 0.18,
			Time = 1.5,
			Count = 130,
			Early = 1.5,
			Low = 170,
			High = 1700,
			Length = {3, 18},
			Q = 1.1,
			Gain = -9,
		}
		s:Struck{
			At = 0.004,
			Frequency = {150, 190},
			Ratios = synth.PLATE,
			Decay = 1.08,
			Strike = 4,
			Bright = 0.85,
			Gain = -8,
		}
		s:Crackle{
			At = 0.03,
			Time = 1.2,
			Count = 160,
			Early = 2.2,
			Low = 1800,
			High = 9000,
			Length = {0.2, 1.8},
			Gain = -15,
		}
		s:Reverb{T60 = {1.1, 1.1, 0.45}, Predelay = 0.025, Scale = 2, Gain = -16}
		return s:Finish{Drive = 2.2, HighPass = 24}
	end
)

add(
	"crescent",
	3,
	1.9,
	function(s)
		s:Thump{From = 230, To = 60, Drop = 0.05, Decay = 0.14, Dirt = 0.6, Gain = -5}
		s:Whoosh{
			Time = 0.95,
			From = 700,
			Through = s:Random(2700, 3600),
			To = 260,
			Peak = 0.1,
			Sharpness = 1.3,
			Q = 0.9,
			Flutter = 0.35,
		}
		s:Whoosh{
			Time = 0.8,
			From = 5000,
			Through = 11000,
			To = 2200,
			Peak = 0.08,
			Sharpness = 1.6,
			Gain = -7,
		}
		s:Reverb{T60 = {0.7, 0.95, 0.5}, Scale = 2, Gain = -16}
		return s:Finish{Drive = 1.4}
	end
)

add(
	"spin",
	2,
	1.8,
	function(s)
		for i = 0, 2 do
			local at = i * 0.17
			s:Whoosh{
				At = at,
				Time = 0.36,
				From = 180,
				Through = s:Random(900, 1300) + i * 250,
				To = 300,
				Q = 0.8,
				Sharpness = 1.8,
				Pan = {-0.8, 0.8},
				Gain = -2 + i,
			}
			s:Whoosh{
				At = at + 0.02,
				Time = 0.3,
				From = 1500,
				Through = 6500 + i * 900,
				To = 2000,
				Sharpness = 2.4,
				Pan = {0.8, -0.8},
				Gain = -10 + i,
			}
		end

		s:Reverb{T60 = {0.55, 0.7, 0.4}, Gain = -18}
		return s:Finish{Drive = 1.3}
	end
)

add(
	"pierce",
	3,
	1.3,
	function(s)
		s:Crackle{
			Time = 0.008,
			Count = 8,
			Low = 3500,
			High = 10000,
			Length = {0.3, 1.5},
			Gain = 0,
		}
		s:Whoosh{
			Time = 0.3,
			From = 1500,
			Through = s:Random(8500, 11500),
			To = 1800,
			Peak = 0.12,
			Sharpness = 1.4,
			Q = 1.2,
		}
		s:Thump{From = 260, To = 75, Drop = 0.025, Decay = 0.07, Dirt = 0.6, Gain = -5}
		s:Reverb{T60 = {0.4, 0.65, 0.45}, Gain = -18}
		return s:Finish{Drive = 1.3}
	end
)

add(
	"charge",
	2,
	1.7,
	function(s)
		-- a decay played backwards draws everything in
		local swell = synth.New(0.6, s.random[0] % 65536)
		swell:Crackle{Time = 0.45, Count = 70, Early = 2, Low = 1500, High = 8000, Gain = -14}
		swell:Reverse()
		s:Mix(swell)
		s:Whoosh{
			Time = 0.72,
			From = 110,
			Through = 2600,
			To = 700,
			Peak = 0.84,
			Sharpness = 2.2,
			Q = 1,
			Flutter = 0.5,
			Gain = -3,
		}
		-- and then it holds
		s:Thump{At = 0.6, From = 150, To = 60, Decay = 0.12, Dirt = 0.5, Gain = -7}
		s:Reverb{T60 = {0.6, 0.8, 0.45}, Gain = -17}
		return s:Finish{Drive = 1.3}
	end
)

add(
	"dash",
	3,
	1.1,
	function(s)
		s:Thump{From = 200, To = 58, Drop = 0.04, Decay = 0.09, Dirt = 0.8, Gain = -4}
		s:Whoosh{
			Time = 0.4,
			From = 350,
			Through = s:Random(2600, 3500),
			To = 500,
			Peak = 0.2,
			Sharpness = 1.6,
			Q = 0.8,
			Pan = {-0.5, 0.5},
		}
		s:Whoosh{
			Time = 0.3,
			From = 3000,
			Through = 9000,
			To = 4000,
			Peak = 0.2,
			Sharpness = 2,
			Gain = -8,
		}
		s:Reverb{T60 = {0.4, 0.55, 0.35}, Gain = -18}
		return s:Finish{Drive = 1.3}
	end
)

add(
	"rise",
	2,
	1.7,
	function(s)
		s:Thump{From = 160, To = 46, Drop = 0.05, Decay = 0.16, Dirt = 0.7, Gain = -2}
		s:Whoosh{
			Time = 0.75,
			From = 220,
			Through = s:Random(1700, 2300),
			To = 5200,
			Peak = 0.3,
			Sharpness = 1.4,
			Q = 0.9,
			Flutter = 0.4,
		}
		s:Crackle{
			At = 0.02,
			Time = 0.8,
			Count = 80,
			Early = 1.8,
			Low = 2000,
			High = 9000,
			Length = {0.2, 1.5},
			Gain = -16,
		}
		s:Reverb{T60 = {0.65, 0.85, 0.45}, Scale = 2, Gain = -17}
		return s:Finish{Drive = 1.4}
	end
)

add(
	"finish",
	3,
	3.4,
	function(s)
		s:Crackle{
			Time = 0.05,
			Count = 40,
			Early = 1.3,
			Low = 700,
			High = 7000,
			Length = {1, 8},
			Gain = 2,
		}
		s:Thump{
			From = 145,
			To = 29,
			Drop = 0.08,
			Decay = 0.42,
			Dirt = 0.85,
			Drive = 3.6,
			Gain = 3,
		}
		s:Whoosh{
			Time = 1.5,
			From = 6000,
			Through = s:Random(1700, 2300),
			To = 120,
			Peak = 0.02,
			Sharpness = 1.5,
			Q = 0.55,
			Flutter = 0.5,
			Gain = 0,
		}

		for i = 1, 5 do
			s:Whoosh{
				At = 0.02 + i * 0.045,
				Time = 0.2,
				From = 1500,
				Through = s:Random(4000, 8500),
				To = 1500,
				Q = 1.3,
				Sharpness = 2.2,
				Pan = {s:Random(-0.9, 0.9), s:Random(-0.9, 0.9)},
				Gain = -8,
			}
		end

		s:Struck{
			Frequency = {210, 260},
			Ratios = synth.PLATE,
			Decay = 1.44,
			Strike = 3,
			Bright = 0.87,
			Gain = -8,
		}
		s:Struck{
			At = 0.01,
			Frequency = {980, 1240},
			Decay = 0.96,
			Strike = 1.2,
			Bright = 0.85,
			Gain = -11,
		}
		s:Crackle{
			At = 0.05,
			Time = 1.8,
			Count = 300,
			Early = 2.2,
			Low = 1500,
			High = 11000,
			Length = {0.2, 1.8},
			Gain = -12,
		}
		s:Reverb{T60 = {1.3, 1.4, 0.6}, Predelay = 0.02, Scale = 2.5, Gain = -15}
		return s:Finish{Drive = 2.2, HighPass = 24, Fade = 0.4}
	end
)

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

add(
	"draw",
	3,
	1.9,
	function(s)
		-- along the sheath and the edge out of it
		s:Whoosh{
			Time = 0.26,
			From = 2600,
			Through = s:Random(6500, 8000),
			To = 9000,
			Peak = 0.75,
			Sharpness = 0.8,
			Q = 4,
			Flutter = 0.8,
			Gain = -4,
		}
		s:Whoosh{
			Time = 0.3,
			From = 500,
			Through = 1900,
			To = 1200,
			Peak = 0.7,
			Sharpness = 1.2,
			Q = 1,
			Flutter = 0.7,
			Gain = -8,
		}
		s:Thump{At = 0.2, From = 120, To = 48, Decay = 0.14, Dirt = 0.6, Gain = -9}
		s:Whoosh{
			At = 0.16,
			Time = 0.6,
			From = 130,
			Through = 1500,
			To = 420,
			Peak = 0.25,
			Sharpness = 1.6,
			Flutter = 0.5,
			Gain = -8,
		}
		s:Reverb{T60 = {0.5, 0.75, 0.45}, Gain = -18}
		return s:Finish{Drive = 1.2}
	end
)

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
	ready[name] = {}
end

if AUDIO and CLIENT then
	-- one of each first, so that there is something to hear soon the first time
	for variant = 1, 8 do
		for _, name in ipairs(names) do
			local path = blade_sounds.Paths[name][variant]

			if path then
				generated.Queue(path, function()
					local key = path:sub(#"sound/" + 1)
					sounds.Preload(key)
					ready[name][#ready[name] + 1] = key
				end)
			end
		end
	end
end

function blade_sounds.Play(name, position, volume, pitch)
	local list = ready[name]

	if #list == 0 then return end

	local pick = math.random(#list)

	if list[pick] == last[name] then pick = pick % #list + 1 end

	last[name] = list[pick]
	local recipe = blade_sounds.Recipes[name]

	if recipe.Tuned then pitch = 1 end

	sounds.Play(list[pick], position, (volume or 1) * sounds.SPLToVolume(recipe.Level), pitch)
end

return blade_sounds
