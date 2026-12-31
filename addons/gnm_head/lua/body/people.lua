local Random = import("goluwa/math/random.lua")
local looks = import("lua/gnm/looks.lua")
local heads = import("lua/body/heads.lua")
local styles = import("lua/hair/styles.lua")
local wardrobe = import("lua/body/wardrobe.lua")
-- people who are not anyone in particular: a number always is the same one, with a face, a build, hair and clothes. They are only settings
-- of what the component dressed_body can be changed to
local people = {}
people.Most = looks.MostSeed
-- how many of them there are among the npcs. A body takes seconds to make the first time and is kept after that
people.Crowd = 24

local function clamp(x, low, high)
	return math.max(math.min(x, high), low)
end

-- from -1 to 1, mostly near 0
local function around(rng, spread)
	return (rng:Range(-1, 1) + rng:Range(-1, 1) + rng:Range(-1, 1)) / 3 * 1.7 * spread
end

local function pick(rng, list)
	local total = 0

	for _, entry in ipairs(list) do
		total = total + entry.often
	end

	local at = rng:Range(0, total)

	for _, entry in ipairs(list) do
		at = at - entry.often

		if at <= 0 then return entry end
	end

	return list[#list]
end

-- where the parents are from: how much their shape is like that of people there, the tone of the skin, of the hair and of the eyes, each from and to
local ORIGINS = {
	{
		often = 5,
		skin = {-0.8, 0.1},
		dark = {-0.9, 0.7},
		eyes = {-0.3, 1},
		red = 0.12,
		freckles = 0.6,
	},
	{
		often = 2,
		african = {0.7, 1},
		skin = {0.5, 0.95},
		dark = {0.8, 1},
		eyes = {-1, -0.4},
		is_curly = true,
	},
	{
		often = 2,
		asian = {0.7, 1},
		skin = {-0.5, 0.2},
		dark = {0.7, 1},
		eyes = {-0.9, -0.2},
	},
	{
		often = 2,
		african = {0.15, 0.45},
		skin = {0.15, 0.55},
		dark = {0.4, 0.95},
		eyes = {-0.8, 0.2},
		is_curly = true,
	},
	{
		often = 2,
		asian = {0.1, 0.4},
		skin = {0, 0.5},
		dark = {0.5, 1},
		eyes = {-0.8, 0.2},
	},
}

local function get_hair(rng, body, age, is_curly)
	local list = {}

	for _, style in ipairs(styles) do
		if
			(
				not style.body or
				style.body == body
			)
			and
			(
				not style.age or
				age >= style.age[1] and
				age <= style.age[2]
			)
			and
			(
				not style.curly or
				is_curly
			)
		then
			list[#list + 1] = style
		end
	end

	return pick(rng, list).name
end

local BEARDS = {
	{often = 6, name = "none"},
	{often = 1, name = "moustache"},
	{often = 1.5, name = "goatee"},
	{often = 3, name = "short"},
	{often = 1.5, name = "full"},
}

-- an outfit and what is worn instead of its garments. Clothes are cut on one of the bodies, but anyone can wear them
local function get_clothes(rng, body)
	local garments = {}
	local cut = rng:Range(0, 1) < 0.75 and body or body == "male" and "female" or "male"

	if rng:Range(0, 1) < 0.12 then garments.neck = "red_scarf" end

	if cut == "female" then
		if rng:Range(0, 1) < 0.55 then garments.top = "knit_sweater" end

		return "t_shirt_jeans", garments
	end

	if rng:Range(0, 1) < 0.6 then garments.legs = "charcoal_trousers" end

	if rng:Range(0, 1) < 0.4 then garments.shoes = "red_loafers" end

	local top = rng:Range(0, 1)

	if top < 0.4 then
		garments.top = "blue_shirt"

		if rng:Range(0, 1) < 0.25 and not garments.neck then
			garments.tie = "kleiner_tie"
		end
	elseif top < 0.6 then
		garments.top, garments.under = wardrobe.Nothing, "turtleneck"
	end

	local jacket = rng:Range(0, 1)

	if jacket < 0.25 then
		garments.jacket = "tweed_jacket"
	elseif jacket < 0.32 and garments.top == "blue_shirt" then
		garments.jacket = "lab_coat"
	end

	return "t_shirt", garments
end

local made = {}

-- the one of a number from 1 to Most: outfit, head, garments and build as dressing.Change has them. body can be left out, or
-- say what they have to be
function people.Get(seed, body)
	local key = seed .. (body or "")

	if made[key] then return made[key] end

	local rng = Random.New(seed * 7 + 13)
	-- each has numbers of its own, so that one that changes leaves the others as they are
	local figure, skin, hair, clothes = rng:Fork("figure"), rng:Fork("skin"), rng:Fork("hair"), rng:Fork("clothes")
	local eyes = rng:Fork("eyes")
	body = body or figure:Range(0, 1) < 0.5 and "male" or "female"
	local origin = pick(skin, ORIGINS)
	-- most are not old
	local age = figure:Range(0, 1) ^ 1.7
	local build = {
		body = body,
		[looks.Seed] = seed,
		age = age * 0.95,
		muscle = clamp(0.5 + around(figure, 0.45) - age * 0.15, 0.05, 1),
		weight = clamp(0.42 + around(figure, 0.5) + age * 0.1, 0.05, 1),
		african = origin.african and skin:Range(unpack(origin.african)) or nil,
		asian = origin.asian and skin:Range(unpack(origin.asian)) or nil,
		skin_tone = skin:Range(unpack(origin.skin)),
		eyes_color = eyes:Range(unpack(origin.eyes)),
	}

	if origin.freckles and skin:Range(0, 1) < 0.25 then
		build.skin_freckles = origin.freckles * skin:Range(0.3, 1)
	end

	build.hair = get_hair(hair, body, age, origin.is_curly)
	build.hair_dark = hair:Range(unpack(origin.dark))

	if origin.red and hair:Range(0, 1) < origin.red then
		build.hair_red, build.hair_dark = hair:Range(0.6, 1), hair:Range(-0.5, 0)
	end

	build.hair_grey = clamp((age - 0.35) * 1.9 + around(hair, 0.35), 0, 1)

	if body == "male" then build.beard = pick(hair, BEARDS).name end

	local outfit, garments = get_clothes(clothes, body)
	made[key] = {outfit = outfit, head = heads.Own, garments = garments, build = build}
	return made[key]
end

-- the outfit of a component dressed_body, or of what is saved of one, the person it starts from and what is different from the outfit
-- (dressing.Change), with that person in it
function people.GetChanges(from)
	local number = from.Person or 0
	local person = number > 0 and people.Get(math.min(math.floor(number), people.Most)) or {}

	-- empty is as it is without a change
	local function choose(own, other)
		return own ~= "" and own or other
	end

	return choose(from.Outfit, person.outfit) or "",
	person,
	{
		head = choose(from.Head, person.head),
		garments = table.merge(table.copy(person.garments or {}), from.Garments or {}),
		build = table.merge(table.copy(person.build or {}), from.Build or {}),
	}
end

local last

-- the number of the next one of the crowd, who is not there yet unless all are
function people.GetNext()
	last = (last or math.random(people.Crowd)) % people.Crowd + 1
	return last
end

return people
