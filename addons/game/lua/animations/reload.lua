-- reloading, one for each way of holding a gun: weapon:GetReloadAnimation() picks by the weapon's Stance. A Source model
-- that has the Layer's clip plays it on its upper body and the weapon goes with the hand. Any other body, such as the
-- eye, is posed by the keys, which were measured from those clips:
--   HandKeys     how the weapon is moved and turned (see aim_pose.GetHand)
--   OffhandKeys  t, where the left hand is from the grip in the weapon's own frame, and how much it is there
-- Layer.Keys are t and where in the clip that is. Repeat is about how long one round takes in an action that repeats
local function reload(def)
	def.Kind = "action"
	def.Group = "reload"
	def.FadeIn = 0.15
	def.Exit = 0.2
	def.FadeOnRewind = true
	return def
end

local LINEAR = {{0, 0}, {1, 1, ease = "linear"}}
local long_gun = reload{
	Layer = {Clip = "reload_smg1_original", Keys = LINEAR},
	HandKeys = {
		{0, 0, 0, 0, 0, 0, 0},
		{0.1, 0.03, -0.06, 0.04, -0.15, 0.2, 0},
		{0.25, -0.02, -0.08, 0.02, 0.15, 0.5, -0.05},
		{0.5, -0.01, -0.08, 0.04, 0.25, 0.5, -0.1},
		{0.8, 0.02, -0.07, 0.02, 0.18, 0.35, 0},
		{1, 0, 0, 0, 0, 0, 0},
	},
	OffhandKeys = {
		{0, -0.03, 0.02, -0.2, 0},
		{0.1, -0.12, -0.1, -0.2, 1},
		{0.22, -0.38, -0.12, -0.08, 1},
		{0.32, -0.36, -0.08, 0, 1},
		{0.5, -0.02, -0.06, -0.16, 1},
		{0.6, -0.09, 0.02, -0.17, 1},
		{0.7, -0.06, 0.08, -0.08, 1},
		{0.8, -0.07, 0.04, -0.07, 1},
		{0.9, -0.14, -0.02, -0.12, 1},
		{1, -0.03, 0.02, -0.2, 0},
	},
}
return {
	reload_pistol = reload{
		Layer = {Clip = "reload_pistol_original", Keys = LINEAR},
		HandKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.2, 0.02, -0.05, 0.08, 0.6, -0.1, -0.25},
			{0.32, 0.03, -0.08, 0.1, 0.6, -0.1, -0.5},
			{0.5, 0.03, -0.03, 0.05, 0, 0.05, -0.95},
			{0.8, 0.03, 0, 0.04, 0, 0, -0.9},
			{1, 0, 0, 0, 0, 0, 0},
		},
		OffhandKeys = {
			{0, -0.05, -0.1, 0.03, 0},
			{0.12, -0.2, -0.16, 0.18, 1},
			{0.3, -0.27, -0.12, 0.28, 1},
			{0.42, -0.14, -0.24, 0.12, 1},
			{0.52, 0, -0.14, 0.01, 1},
			{0.68, 0.01, -0.16, 0.02, 1},
			{0.8, 0, -0.08, 0.01, 1},
			{0.9, -0.05, -0.08, 0.02, 1},
			{1, -0.05, -0.1, 0.03, 0},
		},
	},
	reload_revolver = reload{
		Layer = {Clip = "reload_revolver_original", Keys = LINEAR},
		HandKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.2, 0.06, 0.02, 0.02, 0.4, 0.15, 0},
			{0.35, 0, -0.15, 0.2, -0.8, 0.1, 0.3},
			{0.5, 0, -0.15, 0.2, -0.9, 0.1, 0.4},
			{0.8, 0.03, -0.14, 0.18, -0.6, 0.3, 0.4},
			{0.9, 0, 0.04, -0.02, 0.2, 0, 0},
			{1, 0, 0, 0, 0, 0, 0},
		},
		OffhandKeys = {
			{0, -0.04, -0.04, 0.04, 0},
			{0.1, -0.06, -0.1, 0.05, 1},
			{0.22, -0.36, -0.24, 0.28, 1},
			{0.35, -0.3, -0.16, 0.08, 1},
			{0.5, -0.2, 0.08, -0.02, 1},
			{0.6, -0.08, 0.07, 0.02, 1},
			{0.7, -0.11, 0.03, 0, 1},
			{0.8, -0.09, 0.01, 0, 1},
			{0.9, -0.05, -0.06, 0.05, 1},
			{1, -0.04, -0.04, 0.04, 0},
		},
	},
	reload_smg1 = long_gun,
	reload_ar2 = table.copy(long_gun),
	reload_crossbow = table.copy(long_gun),
	-- rounds put in one at a time for as long as it takes: the left hand goes between the belt and the gun
	reload_shell = reload{
		Repeat = 0.5,
		Layer = {
			Clip = "reload_shotgun_original",
			Keys = {{0, 0.2}, {0.5, 0.33}, {0.7, 0.4}, {1, 0.2}},
		},
		HandKeys = {
			{0, 0.02, 0.04, 0, -0.55, 0, 0},
			{0.6, 0.02, 0.06, -0.02, -0.65, 0, 0},
			{1, 0.02, 0.04, 0, -0.55, 0, 0},
		},
		OffhandKeys = {
			{0, -0.2, -0.24, 0.14, 1},
			{0.5, -0.04, -0.03, -0.11, 1},
			{0.7, -0.03, 0.01, -0.14, 1},
			{1, -0.2, -0.24, 0.14, 1},
		},
	},
	-- a gun in each hand: both are dipped
	reload_dual = reload{
		Layer = {Clip = "reload_dual_original", Keys = LINEAR},
		HandKeys = {
			{0, 0, 0, 0, 0, 0, 0},
			{0.2, 0, -0.14, 0.1, -0.7, 0, 0},
			{0.75, 0, -0.14, 0.1, -0.7, 0, 0},
			{1, 0, 0, 0, 0, 0, 0},
		},
	},
}
