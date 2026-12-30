-- the clips of our own that characters move with in place of those of the game their model is from, see
-- animations/source/biped.lua in goluwa-assets for how they are made
local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local resource = import("goluwa/resource.lua")
local vfs = import("goluwa/vfs.lua")
local clip_bank = import("goluwa/codecs/clip_bank.lua")
local animation_retarget = import("goluwa/render3d/animation/retarget.lua")
local biped_clips = {}
-- what is played in place of what
local REDIRECTS = {
	idle_all_01 = {Sequence = "biped_idle"},
	cidle_all = {Sequence = "biped_crouch_idle"},
	walk_all = {Sequence = "biped_walk"},
	run_all_01 = {Sequence = "biped_run"},
	run_all_02 = {Sequence = "biped_sprint"},
	cwalk_all = {Sequence = "biped_crouch"},
	swimming_all = {Sequence = "biped_swim"},
	swim_idle_all = {Sequence = "biped_swim_idle"},
	roll = {Sequence = "biped_roll"},
	jump_holding_jump = {Sequence = "biped_jump_start"},
	jump_holding_glide = {Sequence = "biped_jump_loop", Loop = true},
	jump_holding_land = {Sequence = "biped_land"},
}
-- with something in the hands the legs are ours and the rest is that of the stance
local STANCED = {
	idle = "biped_idle",
	cidle = "biped_crouch_idle",
	walk = "biped_walk",
	run = "biped_run",
	cwalk = "biped_crouch",
}
local STANCES = {
	pistol = true,
	revolver = true,
	smg1 = true,
	ar2 = true,
	shotgun = true,
	crossbow = true,
	rpg = true,
	physgun = true,
	grenade = true,
	slam = true,
	melee = true,
	melee2 = true,
	knife = true,
	fist = true,
	duel = true,
	camera = true,
	magic = true,
	passive = true,
}
local MOVING = {"biped_walk", "biped_run", "biped_sprint", "biped_crouch"}
-- clockwise from forward
local DIRECTIONS = {"_fwd", "_fwd_r", "_right", "_bwd_r", "_bwd", "_bwd_l", "_left", "_fwd_l"}
-- a direction is only as good as how fast it goes there, below this it turns into forward
local SURE_SPEED = 0.25
local enabled = true
pvars.Setup2{
	key = "cl_biped_clips",
	default = true,
	category = "Game",
	group = "Animation",
	friendly = "new movement animations",
	help = "off plays the animations of gmod for standing, moving, jumping and swimming",
	callback = function(value)
		enabled = value
	end,
}

for kind, legs in pairs(STANCED) do
	for stance in pairs(STANCES) do
		local name = kind .. "_" .. stance
		REDIRECTS[name] = {Sequence = legs .. "+" .. name, Legs = legs}
	end
end

local function add_mix(clips, name, legs, upper)
	if clips[name] or not clips[legs] or not clips[upper] then return end

	local clip = clips[legs]
	local skeleton = clip.Skeleton or clip.plan.skeleton
	skeleton:AddMixClip{
		Name = name,
		Layers = {
			{Clip = legs},
			{Clip = upper, Bones = {"ValveBiped.Bip01_Spine"}},
		},
	}
end

-- a clip between two ways to move, with the stance above the legs if there is one. Nothing if there is none for it
function biped_clips.GetChange(name, upper, stance, clips)
	if not enabled or not clips[name] then return end

	if stance == "all" then return name end

	if not STANCES[stance] then return end

	local mixed = name .. "+" .. upper
	add_mix(clips, mixed, name, upper)
	return clips[mixed] and mixed
end

event.AddListener("RedirectSourceClip", "biped_clips", function(kind, sequence, clips)
	local redirect = enabled and REDIRECTS[sequence]

	if not redirect then return end

	local name = redirect.Sequence

	if redirect.Legs then add_mix(clips, name, redirect.Legs, sequence) end

	if clips[name] then return redirect end
end)

local function sample(clip, cycle, params, out)
	local x, y = params.move_x or 1, params.move_y or 0
	local turn = math.atan2(y, x) / (math.pi * 2) % 1
	local steps = clip.Steps
	local a, b = steps[#steps], steps[1]
	local from, to = a.turn - 1, b.turn

	for i = 1, #steps do
		if turn < steps[i].turn then
			b, to = steps[i], steps[i].turn

			break
		end

		a, from = steps[i], steps[i].turn
		b, to = steps[i + 1] or steps[1], steps[i + 1] and steps[i + 1].turn or 1
	end

	local weight = (turn - from) / (to - from)
	local skeleton = clip.Skeleton
	a.clip:Sample(cycle, params, out)

	if weight > 0.001 then
		b.clip:Sample(cycle, params, clip.Scratch)
		skeleton:BlendPoses(out, clip.Scratch, weight, out)
	end

	local sure = math.sqrt(x * x + y * y) / SURE_SPEED

	if sure < 1 then
		steps[1].clip:Sample(cycle, params, clip.Scratch)
		skeleton:BlendPoses(clip.Scratch, out, sure, out)
	end

	local lean = (params.move_lean or 0) * math.max(x, 0)
	local leaning = lean < 0 and clip.LeanLeft or clip.LeanRight

	if leaning and math.abs(lean) > 0.01 then
		leaning:Sample(cycle, params, clip.Scratch)
		skeleton:BlendPoses(out, clip.Scratch, math.min(math.abs(lean), 1), out)
	end
end

local function get_ground_speed(clip, params)
	return clip.Steps[1].clip:GetGroundSpeed(params)
end

-- one that goes where move_x (forward) and move_y (right) say, out of a clip for each direction there is
local function add_moving_clip(skeleton, name)
	local steps = {}

	for i, direction in ipairs(DIRECTIONS) do
		local clip = skeleton.ClipsByName[name .. direction]

		if clip then
			steps[#steps + 1] = {turn = (i - 1) / #DIRECTIONS, clip = clip}
		end
	end

	skeleton:AddClip{
		Name = name,
		Duration = steps[1].clip.Duration,
		Loop = true,
		Sample = sample,
		GetGroundSpeed = get_ground_speed,
		Skeleton = skeleton,
		Steps = steps,
		LeanLeft = skeleton.ClipsByName[name .. "_lean_left"],
		LeanRight = skeleton.ClipsByName[name .. "_lean_right"],
		Scratch = skeleton:CreatePose(),
	}
end

local banks = {}

local function add_bank(skeleton, bank)
	if
		animation_retarget.AddBank(skeleton, bank, animation_retarget.ValveBipedToValveBiped)
	then
		for _, name in ipairs(MOVING) do
			add_moving_clip(skeleton, name)
		end
	end
end

-- they may come later, or never: what they replace is played until then
function biped_clips.Add(skeleton, female)
	local name = female and "female" or "male"

	if banks[name] then return add_bank(skeleton, banks[name]) end

	resource.Download("animations/biped/" .. name .. ".clips"):Then(function(path)
		if not banks[name] then
			banks[name] = assert(clip_bank.Decode(assert(vfs.Read(path))))
			-- the root bone is the hips
			banks[name].root_translation = true
			-- it rests a quarter turn away from the way its clips face
			banks[name].engine_frame = true
		end

		add_bank(skeleton, banks[name])
	end):Catch(function(reason)
		wlog("no movement animations of our own: %s", tostring(reason))
	end)
end

return biped_clips
