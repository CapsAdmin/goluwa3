return {
	Combo = {"sweep", "arc", "lift"},
	Heavy = "strike",
	Crouch = "nova",
	CrouchHeavy = "ward",
	Special = "beam",
	ComboWindow = 0.6,
	Hold = "light",
	Poses = {
		arc_left = {
			aim = {0.3, 0},
			hand = {-0.08, 0.02, 0.06, 0.25, 0, 0.95},
			head = {0.3},
			pelvis = {-0.03, -0.03, 0.03, 0.3},
			torso = 0.05,
		},
		cast_forward = {
			aim = {0, 0},
			hand = {-0.02, 0.1, -0.2, -0.85, 0, 0},
			head = {0.3},
			pelvis = {0, -0.05, -0.08, 0},
			torso = -0.15,
		},
		follow_left = {
			aim = {0.25, 0},
			hand = {-0.06, 0.04, -0.12, -0.5, 0, 0.75},
			head = {0.3},
			pelvis = {-0.02, -0.03, -0.05, 0.25},
			torso = -0.05,
		},
		follow_right = {
			aim = {-0.25, 0},
			hand = {0.06, 0.06, -0.12, -0.45, 0, -0.75},
			head = {0.3},
			pelvis = {0.02, -0.02, -0.05, -0.25},
			torso = -0.05,
		},
		lift_low = {
			aim = {-0.2, -0.1},
			hand = {0.06, -0.06, -0.05, -1.75, 0, -0.35},
			head = {0.3},
			pelvis = {0.03, -0.1, 0.02, -0.25},
			torso = -0.2,
		},
		lift_high = {
			aim = {0.05, 0.1},
			hand = {0, 0.24, -0.1, 0.15, 0, 0.1},
			head = {0.3},
			pelvis = {0, 0.02, -0.05, 0.15},
			torso = 0.2,
		},
		-- the staff held up in front, leaning towards the target, the weight behind it
		poured = {
			aim = {0.12, 0},
			hand = {0, 0.1, -0.2, -0.4, 0, 0.05},
			head = {0.4},
			pelvis = {0.02, -0.08, 0.02, 0.15},
			torso = -0.1,
		},
		-- the staff thrown up out of the ground, the chest open
		burst = {
			aim = {0, 0.12},
			hand = {0.06, 0.3, -0.12, 0.1, 0, -0.25},
			head = {0.4},
			pelvis = {0, 0.03, -0.03, 0},
			torso = 0.22,
		},
		-- as planted, but down on it with the whole weight
		driven = {
			aim = {0, -0.08},
			hand = {-0.04, -0.16, -0.1, -0.05, 0, 0},
			head = {0.4},
			pelvis = {0, -0.16, 0, 0},
			torso = -0.2,
		},
		planted = {
			aim = {0, 0},
			hand = {-0.04, -0.1, -0.06, 0, 0, 0},
			head = {0.5},
			pelvis = {0, -0.05, 0, 0},
			torso = -0.08,
		},
		raised = {
			aim = {0, 0},
			hand = {-0.04, 0.16, -0.06, 0.05, 0, 0},
			head = {0.5},
			pelvis = {0, 0.01, 0, 0},
			torso = 0.1,
		},
		-- the staff driven at the ground, its head towards what it strikes
		struck = {
			aim = {0, -0.1},
			hand = {-0.02, -0.06, -0.24, -0.55, 0, 0},
			head = {0.4},
			pelvis = {0, -0.1, -0.08, 0},
			torso = -0.25,
		},
		sweep_right = {
			aim = {-0.3, 0},
			hand = {0.08, 0.02, 0.08, 0.35, 0, -0.95},
			head = {0.3},
			pelvis = {0.03, -0.03, 0.04, -0.3},
			torso = 0.1,
		},
	},
	Gestures = {
		beam = {
			Duration = 1,
			Keys = {
				{0.26, "raised", ease = "out"},
				{0.42, "poured", ease = "in"},
				{0.62, "poured"},
			},
		},
		nova = {
			Duration = 1,
			Keys = {
				{0.1, "raised", ease = "out"},
				{0.2, "driven", ease = "in"},
				{0.48, "driven"},
				{0.6, "burst", ease = "in"},
				{0.76, "burst"},
			},
		},
		arc = {
			Duration = 0.75,
			Keys = {
				{0.19, "arc_left", ease = "out"},
				{0.31, "cast_forward", ease = "in"},
				{0.43, "follow_right", ease = "out"},
			},
		},
		lift = {
			Duration = 0.85,
			Keys = {
				{0.21, "lift_low", ease = "out"},
				{0.33, "cast_forward", ease = "in"},
				{0.46, "lift_high", ease = "out"},
				{0.56, "lift_high"},
			},
		},
		strike = {
			Duration = 1,
			Keys = {
				{0.3, "raised", ease = "out"},
				{0.42, "raised"},
				{0.52, "struck", ease = "in"},
				{0.72, "struck"},
			},
		},
		sweep = {
			Duration = 0.75,
			Keys = {
				{0.19, "sweep_right", ease = "out"},
				{0.31, "cast_forward", ease = "in"},
				{0.43, "follow_left", ease = "out"},
			},
		},
		ward = {
			Duration = 0.8,
			Keys = {
				{0.24, "raised", ease = "out"},
				{0.34, "planted", ease = "in"},
				{0.55, "planted"},
			},
		},
	},
	Moves = {
		beam = {
			Duration = 1,
			Stamina = 0,
			Cancel = 0.8,
			-- it pours for as long as the button is held
			Channel = 0.5,
			Free = true,
			Blend = 0.22,
			Overlays = {{0, 1, "beam", FadeIn = 0.2, FadeOut = 0.3}},
			Events = {
				{At = 0.4, Type = "spell", Spell = "beam", From = {0.15, 0.4, 0.7}},
			},
		},
		nova = {
			Duration = 1,
			Stamina = 0,
			Cancel = 0.8,
			Free = true,
			Blend = 0.22,
			Overlays = {{0, 1, "nova", FadeIn = 0.1, FadeOut = 0.24}},
			-- it bursts 0.4 s after it was cast, as the staff comes up again
			Events = {
				{
					At = 0.2,
					Type = "spell",
					Spell = "nova",
					Target = "self",
					From = {0.12, 0.1, 0.35},
				},
			},
		},
		arc = {
			Duration = 0.75,
			Stamina = 0,
			Cancel = 0.7,
			Free = true,
			Blend = 0.22,
			Overlays = {{0, 1, "arc", FadeIn = 0.19, FadeOut = 0.3}},
			Events = {
				{
					At = 0.41,
					Type = "spell",
					Spell = "projectile",
					From = {0.05, 0.25, 1.1},
					Bow = {-1, 0.25},
				},
			},
		},
		lift = {
			Duration = 0.85,
			Stamina = 0,
			Cancel = 0.75,
			Free = true,
			Blend = 0.22,
			Overlays = {{0, 1, "lift", FadeIn = 0.21, FadeOut = 0.28}},
			Events = {
				{
					At = 0.4,
					Type = "spell",
					Spell = "projectile",
					From = {0.08, 0.5, 0.9},
					Bow = {0.35, 1},
				},
			},
		},
		strike = {
			Duration = 1,
			Stamina = 0,
			Cancel = 0.8,
			Free = true,
			Blend = 0.22,
			Overlays = {{0, 1, "strike", FadeIn = 0.24, FadeOut = 0.28}},
			Events = {
				{At = 0.4, Type = "spell", Spell = "strike", From = {0.12, 0.45, 0.35}},
			},
		},
		sweep = {
			Duration = 0.75,
			Stamina = 0,
			Cancel = 0.7,
			Free = true,
			Blend = 0.22,
			Overlays = {{0, 1, "sweep", FadeIn = 0.19, FadeOut = 0.3}},
			Events = {
				{
					At = 0.41,
					Type = "spell",
					Spell = "projectile",
					From = {0.2, 0.25, 1.1},
					Bow = {1, 0.25},
				},
			},
		},
		ward = {
			Duration = 0.8,
			Stamina = 0,
			Free = true,
			Blend = 0.22,
			Overlays = {{0, 1, "ward", FadeIn = 0.24, FadeOut = 0.25}},
			Events = {
				{
					At = 0.43,
					Type = "spell",
					Spell = "projectile",
					Target = "self",
					From = {0.12, 0.38, 0.35},
				},
			},
		},
	},
}
