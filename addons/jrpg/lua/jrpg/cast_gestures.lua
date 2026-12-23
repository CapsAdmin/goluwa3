local animations = import("lua/animations.lua")
-- how a spell is thrown, one after the other. Hand is the way the hand goes (x to the right, y up), which the
-- projectile bows out along. The keys are for the right hand and are mirrored for the left
local cast_gestures = {}
-- the phase the spell leaves the hand at
cast_gestures.RELEASE = 0.36
cast_gestures.List = {
	{
		Name = "cast_push",
		Hand = {x = 0.35, y = 0.75},
		AimKeys = {
			{0, 0, 0},
			{0.18, -0.45, 0, ease = "out"},
			{0.28, 0.06, 0.05, ease = "in"},
			{0.5, 0.06, 0.05},
			{1, 0, 0},
		},
		HandKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.18, 0.12, -0.08, 0.3, 0.6, -0.2, 0.3, ease = "out"},
			{0.28, -0.03, 0.04, -0.34, 1.1, 0, 0, ease = "in"},
			{0.5, -0.03, 0.05, -0.3, 1.15, 0, 0},
			{1, 0, 0, 0, 0, 0, 0},
		},
		OffhandKeys = {
			{0, -0.16, -0.1, 0.12, 0},
			{0.18, -0.16, -0.06, 0.06, 0.9, ease = "out"},
			{0.5, -0.13, -0.03, 0.04, 0.9},
			{0.85, -0.2, -0.2, 0.15, 0},
		},
		TorsoKeys = {{0, 0}, {0.18, 0.22, ease = "out"}, {0.28, -0.3, ease = "in"}, {0.5, -0.26}, {1, 0}},
		PelvisKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.18, 0.04, -0.06, 0.12, -0.4, 0, 0, ease = "out"},
			{0.28, 0, -0.13, -0.24, 0.3, 0, 0, ease = "in"},
			{0.5, 0, -0.12, -0.22, 0.28, 0, 0},
			{1, 0, 0, 0, 0, 0, 0},
		},
	},
	{
		Name = "cast_sweep",
		Hand = {x = 1, y = 0.25},
		AimKeys = {
			{0, 0, 0},
			{0.17, 0.95, 0.05, ease = "out"},
			{0.28, 0.1, 0.05, ease = "in"},
			{0.45, -0.85, 0.15, ease = "out"},
			{0.6, -0.8, 0.12},
			{1, 0, 0},
		},
		HandKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.17, -0.12, 0.02, 0.16, 0.1, 0.5, 0.9, ease = "out"},
			{0.28, 0, 0.05, -0.28, 0.4, -0.2, 0.2, ease = "in"},
			{0.45, 0.14, 0.08, -0.26, 0.4, -0.5, -0.6, ease = "out"},
			{0.6, 0.12, 0.06, -0.22, 0.4, -0.4, -0.6},
			{1, 0, 0, 0, 0, 0, 0},
		},
		TorsoKeys = {{0, 0}, {0.17, -0.1, ease = "out"}, {0.45, 0.12, ease = "out"}, {1, 0}},
		PelvisKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.17, -0.04, -0.1, 0.06, 0.45, 0, 0, ease = "out"},
			{0.45, 0.05, -0.06, -0.14, -0.35, 0, 0, ease = "out"},
			{0.6, 0.05, -0.05, -0.12, -0.32, 0, 0},
			{1, 0, 0, 0, 0, 0, 0},
		},
	},
	{
		Name = "cast_rise",
		Hand = {x = -0.4, y = 1},
		AimKeys = {
			{0, 0, 0},
			{0.17, -0.35, -0.9, ease = "out"},
			{0.28, 0, 0, ease = "in"},
			{0.45, 0.2, 1, ease = "out"},
			{0.6, 0.18, 0.95},
			{1, 0, 0},
		},
		HandKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.17, 0.1, -0.08, 0, 0.3, 0, -0.6, ease = "out"},
			{0.28, 0, 0, -0.3, 0.6, 0, -0.3, ease = "in"},
			{0.45, -0.04, 0.12, -0.24, 0.9, 0.1, 0, ease = "out"},
			{0.6, -0.04, 0.1, -0.2, 0.9, 0.1, 0},
			{1, 0, 0, 0, 0, 0, 0},
		},
		TorsoKeys = {{0, 0}, {0.17, -0.32, ease = "out"}, {0.45, 0.28, ease = "out"}, {0.6, 0.25}, {1, 0}},
		HeadKeys = {{0, 1}, {0.17, 0.3}, {0.6, 0.3}, {1, 1}},
		PelvisKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.17, 0.04, -0.2, 0.06, -0.3, 0, 0, ease = "out"},
			{0.45, 0, 0.02, -0.12, 0.25, 0, 0, ease = "out"},
			{0.6, 0, 0.01, -0.1, 0.22, 0, 0},
			{1, 0, 0, 0, 0, 0, 0},
		},
	},
}

-- the hand keys are mirrored by the side the weapon is in, these are not
local function mirror(keys, columns)
	local out = table.copy(keys)

	for _, key in ipairs(out) do
		for _, column in ipairs(columns) do
			if key[column] then key[column] = -key[column] end
		end
	end

	return out
end

local names = {}

for _, gesture in ipairs(cast_gestures.List) do
	local def = {
		Kind = "action",
		Group = "cast",
		AimKeys = gesture.AimKeys,
		HandKeys = gesture.HandKeys,
		OffhandKeys = gesture.OffhandKeys,
		TorsoKeys = gesture.TorsoKeys,
		HeadKeys = gesture.HeadKeys,
		PelvisKeys = gesture.PelvisKeys,
	}
	animations.Register(gesture.Name .. "_r", def)
	local left = table.shallow_copy(def)
	left.OffhandKeys = nil
	left.AimKeys = mirror(def.AimKeys, {2})
	left.PelvisKeys = mirror(def.PelvisKeys, {2, 5, 7})
	animations.Register(gesture.Name .. "_l", left)
	names[gesture.Name .. "_r"] = true
	names[gesture.Name .. "_l"] = true
end

function cast_gestures.Is(action)
	return names[action] == true
end

return cast_gestures
