local Vec3 = import("goluwa/structs/vec3.lua")
local birds = import("lua/birds/birds.lua")
local body = import("lua/seagulls/body.lua")
local calls = import("lua/seagulls/calls.lua")
-- a big white-headed gull: years of brown juvenile plumage, loud, bold around people, and fond of anything edible
return birds.Register{
	Name = "seagull (real)",
	Family = "gull",
	Prefab = "seagull_real",
	body = body,
	calls = calls,
	Radius = 0.11,
	Mass = 1,
	Health = 30,
	CruiseSpeed = 7,
	WalkSpeed = 0.5,
	RunSpeed = 1.5,
	-- the most it lifts in its bill and the most it pecks at where it lies
	CarryMass = 0.6,
	MaxFoodMass = 8,
	-- how near a person may come before it minds them, from the shyest bird to the boldest
	ScareDistance = {4, 1.2},
	-- how far it flies off with what it carries when it has no perch to take it to
	CarryDistance = {4, 10},
	-- how far a shell has to fall to crack, and how often it is dropped before the bird gives up on it
	CrackHeight = 2.5,
	MaxDrops = 5,
	NestSpacing = 2.5,
	-- how near a person may come to its nest or chicks before a parent goes for them
	DefendRange = {mother = 10, father = 6.5},
	Diet = {
		-- words in a model's name that make a rigid body food
		Food = {
			"melon",
			"banana",
			"orange",
			"apple",
			"bread",
			"burger",
			"hotdog",
			"hot_dog",
			"sandwich",
			"pizza",
			"chips",
			"fries",
			"fish",
			"meat",
			"sausage",
			"cheese",
			"egg",
			"cake",
			"cookie",
			"donut",
			"doughnut",
			"pie",
			"food",
			"popcorn",
			"carrot",
			"corn",
			"potato",
			"tomato",
			"lettuce",
			"cabbage",
			"bun",
			"bagel",
			"croissant",
			"taco",
			"kebab",
			"noodle",
			"shrimp",
			"crab",
			"squid",
			"chicken",
			"drumstick",
			"ham",
			"bacon",
			"steak",
			"fruit",
			"berry",
			"grape",
			"pear",
			"peach",
			"lemon",
			"cucumber",
			"pumpkin",
			"bait",
			"clam",
			"mussel",
			"oyster",
			"cockle",
			"whelk",
			"scallop",
			"snail",
			"walnut",
			"hazelnut",
			"coconut",
			"shellfish",
		},
		-- shells, nuts and eggs it cannot open with its bill, so it drops them from a height onto something hard
		Hard = {
			"clam",
			"mussel",
			"oyster",
			"crab",
			"cockle",
			"whelk",
			"scallop",
			"snail",
			"walnut",
			"hazelnut",
			"coconut",
			"egg",
			"shellfish",
		},
	},
	RollAge = function()
		local roll = math.random()

		if roll < 0.1 then return math.randomf(0.02, body.ChickAge * 0.95) end

		if roll < 0.3 then return math.randomf(0.3, 0.95) end

		if roll < 0.45 then return math.randomf(1, 2) end

		if roll < 0.6 then return math.randomf(2, 3.4) end

		return math.randomf(3.5, 25)
	end,
	-- r(a, b) is a number between a and b from the bird's seed, the same on every machine
	Traits = function(bird, r)
		local male = bird.Sex == "male"
		local age = bird.Age
		local size = (male and 1.06 or 0.93) * (age < 1 and 0.96 or 1) * r(0.96, 1.04)
		local traits = {
			age = age,
			male = male,
			size = size,
			stage = body.GetStage(age),
			streaked = r(0, 1) < 0.6,
			bill_length = (male and 1.06 or 0.95) * r(0.93, 1.07),
			bill_depth = (male and 1.08 or 0.94) * r(0.95, 1.05),
			head = (male and 1.04 or 0.97) * r(0.97, 1.03),
			leg = r(0.92, 1.08),
			wing = r(0.95, 1.05),
			neck = r(0.9, 1.1),
			girth = r(0.94, 1.08),
			side = r(0, 1) < 0.5 and "r" or "l",
			voice = (
					male and
					0.94 or
					1.06
				) * (
					age < 1 and
					1.25 or
					age < 3.5 and
					1.1 or
					1
				) / math.sqrt(size) * r(0.95, 1.05),
			boldness = r(0, 1) ^ 1.5,
			curiosity = r(0, 1),
			seed = r(0, 10),
		}

		-- a chick: small and round, a big head on a short neck, a stubby bill and wings that are only down
		if age < body.ChickAge then
			local grown = age / body.ChickAge
			traits.size = (0.35 + 0.45 * grown) * (male and 1.03 or 0.97)
			traits.bill_length = 0.5 + 0.25 * grown
			traits.bill_depth = 0.85
			traits.head = 1.35 - 0.2 * grown
			traits.leg = 1.05
			traits.wing = 0.18 + 0.22 * grown
			traits.neck = 0.55
			traits.girth = 1.18
			traits.length = 0.68 + 0.15 * grown
			traits.voice = 1.7 / math.sqrt(traits.size) * r(0.95, 1.05)
			traits.chick = true
		end

		return traits
	end,
	Npc = {
		Size = Vec3(0.22, 0.22, 0.22),
		FearCap = 1,
		AngerCap = 1,
		HungerCap = 1,
		HungerGrowth = 1 / 600,
		ScareDistance = 2.5,
		Attack = {Range = 0.5, MinDamage = 3, MaxDamage = 6, Interval = 0.6, Force = 1},
		MinSpeed = 0,
		MaxSpeed = 9,
		Agility = 1,
		WalkAcceleration = 10,
		WalkDamping = 8,
		StopDamping = 30,
		StopSpeed = 0.05,
		FlyAcceleration = 14,
		TurnAcceleration = 10,
		ObstacleAvoidance = true,
		FlyJitter = 0.6,
		FlyDamping = 0.3,
		WaterLift = 15,
		HeightMin = 0,
		HeightMax = 0.5,
		FieldOfView = 300,
		Align = 0,
		Cohesion = 0,
		Separation = 0,
		AttractMin = 1,
		AttractMax = 20,
		OriginFactor = 0,
	},
}
