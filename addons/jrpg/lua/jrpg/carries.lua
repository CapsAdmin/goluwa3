local Vec3 = import("goluwa/structs/vec3.lua")
local carry_pose = import("lua/carry_pose.lua")
-- how the weapons are carried by someone who runs, see carry_pose.Register
-- the arm stretched out behind, the blade trailing low
carry_pose.Register(
	"sword",
	{
		Hand = Vec3(0.2, -0.68, 0.8),
		Blade = Vec3(0.28, -0.2, 1),
		Palm = Vec3(0.1, -1, 0),
		Pole = Vec3(0.25, 0, 1),
		Spine = {-0.22, -0.4, 0},
		Head = {0.2, 0.36, 0},
		Follow = 0.6,
		Frequency = 11,
	}
)
-- light, further out to the side
carry_pose.Register(
	"rapier",
	{
		Hand = Vec3(0.44, -0.72, 0.6),
		Blade = Vec3(0.5, -0.28, 1),
		Palm = Vec3(0.2, -1, 0),
		Spine = {-0.14, -0.3, 0},
		Head = {0.12, 0.28, 0},
		Follow = 0.7,
		Frequency = 14,
		Damping = 0.35,
	}
)
carry_pose.Register(
	"club",
	{
		Hand = Vec3(0.24, -0.72, 0.38),
		Blade = Vec3(0.25, 0.1, 1),
		Palm = Vec3(0.1, -1, 0),
		Spine = {-0.12, -0.2, 0},
		Head = {0.1, 0.18, 0},
		Follow = 0.9,
		Frequency = 13,
	}
)
-- both hands at the hip, dragged behind
carry_pose.Register(
	"greatsword",
	{
		Hand = Vec3(-0.02, -0.82, 0.1),
		Blade = Vec3(0.5, -0.12, 1),
		Palm = Vec3(0, -1, -0.2),
		SupportPalm = Vec3(0.3, -1, 0),
		Pole = Vec3(0.8, 0, 1),
		Spine = {-0.24, -0.55, -0.08},
		Head = {0.2, 0.5, 0.06},
		Sink = 0.05,
		Follow = 0.25,
		Frequency = 6,
		Damping = 0.55,
	}
)
-- the head of it swings behind, over the ground
carry_pose.Register(
	"reaper",
	{
		Hand = Vec3(0.3, -0.84, 0.42),
		Blade = Vec3(0.35, 0.12, 1),
		Palm = Vec3(0.1, -1, 0),
		Spine = {-0.22, -0.4, 0},
		Head = {0.2, 0.36, 0},
		Follow = 0.4,
		Frequency = 7,
		Damping = 0.5,
	}
)
-- over the shoulder, both hands on the shaft in front of it
carry_pose.Register(
	"shovel",
	{
		Hand = Vec3(0.02, -0.12, -0.52),
		Blade = Vec3(0.12, 0.5, 1),
		Palm = Vec3(0, 1, -0.5),
		Through = Vec3(0.1, 1, 0),
		Pole = Vec3(0.7, -1, 0.1),
		Spine = {-0.16, -0.15, 0},
		Head = {0.12, 0.12, 0},
		Follow = 0.8,
		Frequency = 8,
		Damping = 0.7,
	}
)
-- level at the side, its head in front
carry_pose.Register(
	"staff",
	{
		Tilt = math.rad(90),
		Hand = Vec3(0.2, -0.95, 0.14),
		Blade = Vec3(0.08, 0.22, -1),
		Palm = Vec3(0, -1, 0),
		Through = Vec3(0, 0.6, -1),
		Spine = {-0.14, -0.15, 0},
		Head = {0.12, 0.13, 0},
		Follow = 0.6,
		Frequency = 9,
	}
)
