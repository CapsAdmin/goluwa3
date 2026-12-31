local body = import("lua/body/body.lua")

-- some builds in plain clothes, which can be chosen as models
for name, build in pairs{
	person_male = {body = "male", muscle = 0.65},
	person_strong = {body = "male", muscle = 1, weight = 0.55},
	person_heavy = {body = "male", muscle = 0.45, weight = 0.95},
	person_thin = {body = "male", muscle = 0.25, weight = 0.1},
	person_female = {body = "female"},
} do
	body.AddPreset("characters", name, "dressed", {outfit = "t_shirt", build = build})
end
