local T = import("test/environment.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local biped = import("lua/biped.lua")
local aim_pose = import("lua/aim_pose.lua")
local animations = import("lua/animations/definitions.lua")
local POSITIONS = {
	body = Vec3(0, 0.9, 0),
	waist = Vec3(0, 0.95, 0),
	spine = Vec3(0, 1, 0),
	chest = Vec3(0, 1.1, 0),
	back = Vec3(0, 1.25, 0),
	neck = Vec3(0, 1.4, 0),
	head = Vec3(0, 1.5, 0),
	clavicle_r = Vec3(0.1, 1.38, 0),
	upperarm_r = Vec3(0.2, 1.35, 0),
	forearm_r = Vec3(0.2, 1.1, 0),
	hand_r = Vec3(0.2, 0.85, 0),
	clavicle_l = Vec3(-0.1, 1.38, 0),
	upperarm_l = Vec3(-0.2, 1.35, 0),
	forearm_l = Vec3(-0.2, 1.1, 0),
	hand_l = Vec3(-0.2, 0.85, 0),
	thigh_r = Vec3(0.1, 0.85, 0),
	calf_r = Vec3(0.1, 0.45, 0),
	foot_r = Vec3(0.1, 0.08, 0),
	thigh_l = Vec3(-0.1, 0.85, 0),
	calf_l = Vec3(-0.1, 0.45, 0),
	foot_l = Vec3(-0.1, 0.08, 0),
}

local function create_bones()
	local bones = {}

	for name, position in pairs(POSITIONS) do
		bones[name] = Matrix44():Identity():SetTranslation(position.x, position.y, position.z)
	end

	return bones
end

local function position(bones, name)
	return Vec3(bones[name].m30, bones[name].m31, bones[name].m32)
end

local function weapon(two_handed)
	return {
		GetHandTurn = function() end,
		GetHold = function()
			return ""
		end,
		GetHoldOffset = function()
			return Vec3()
		end,
		IsHoldFromHead = function()
			return false
		end,
		IsTwoHanded = function()
			return two_handed == true
		end,
		GetSupportGrip = function()
			return Vec3(0, 0, -0.3)
		end,
		GetSupportRoll = function()
			return 0
		end,
	}
end

local function pose(pitch, recoil, flinch)
	local anims = {animations.NewInstance("ready", 1)}

	if recoil then anims[#anims + 1] = animations.NewInstance("recoil", recoil) end

	if flinch then
		anims[#anims + 1] = {
			def = {Kind = "action", TorsoKeys = {{0, 0.17}, {1, 0.17}}},
			weight = flinch,
			phase = 0,
		}
	end

	return {
		pitch = pitch,
		aim = pitch,
		torso_aim = pitch,
		hold_aim = pitch,
		anims = anims,
		lean_side = 0,
		lean_forward = 0,
	}
end

T.Test("aiming up rotates the bones above the spine about their joints by the shares of the pitch", function()
	local pitch = Quat(0, 0, 0, 1):RotatePitch(math.rad(40))
	local bones = create_bones()
	aim_pose.Apply(bones, pose(pitch))
	T(position(bones, "body"):Distance(POSITIONS.body))["<"](1e-6)
	T(position(bones, "waist"):Distance(POSITIONS.waist))["<"](1e-6)
	T(position(bones, "head"):Distance(POSITIONS.head) > 0.01)["=="](true)
	local total = 0

	for _, share in pairs(aim_pose.Shares) do
		total = total + share
	end

	T(total)["~"](1, 1e-6)
	local forward = bones.head:GetRotation():GetForward()
	T(forward.y)["~"](math.sin(math.rad(40)), 0.02)
end)

T.Test("an armed arm reaches out along the aim and the hand takes the aim rotation", function()
	local pitch = Quat(0, 0, 0, 1):RotatePitch(math.rad(20))
	local bones = create_bones()
	local upper = (POSITIONS.upperarm_r - POSITIONS.forearm_r):GetLength()
	local lower = (POSITIONS.forearm_r - POSITIONS.hand_r):GetLength()
	aim_pose.Apply(bones, pose(pitch), weapon())
	local shoulder = position(bones, "upperarm_r")
	local elbow = position(bones, "forearm_r")
	local hand = position(bones, "hand_r")
	T(shoulder:Distance(elbow))["~"](upper, 1e-4)
	T(elbow:Distance(hand))["~"](lower, 1e-4)
	local out = (hand - shoulder)
	T(out:GetNormalized():Dot(pitch:GetForward()) > 0.9)["=="](true)
	T(
		aim_pose.GetGripMatrix(bones.hand_r, pitch):GetRotation():GetForward():Dot(pitch:GetForward())
	)["~"](1, 1e-3)
	T(bones.upperarm_r:GetRotation():GetForward():Dot(Vec3(0, 0, -1)) < 0.999)["=="](true)
end)

T.Test("recoil kicks the aim up and flinch leans the torso", function()
	local still = aim_pose.GetAim(pose(Quat(0, 0, 0, 1)), Quat(0, 0, 0, 1))
	local kicked = aim_pose.GetAim(pose(Quat(0, 0, 0, 1), 1), Quat(0, 0, 0, 1))
	T(kicked:GetForward().y > still:GetForward().y)["=="](true)
	local rest, leaning = create_bones(), create_bones()
	aim_pose.Apply(rest, pose(Quat(0, 0, 0, 1)))
	aim_pose.Apply(leaning, pose(Quat(0, 0, 0, 1), 0, 1))
	T(position(leaning, "head"):Distance(position(rest, "head")) > 0.01)["=="](true)
	T(position(leaning, "spine"):Distance(position(rest, "spine")))["<"](1e-6)
end)

T.Test("a two handed weapon puts the support arm out along the aim without stretching it", function()
	local pitch = Quat(0, 0, 0, 1):RotatePitch(math.rad(15))
	local bones = create_bones()
	local upper = (POSITIONS.upperarm_l - POSITIONS.forearm_l):GetLength()
	local lower = (POSITIONS.forearm_l - POSITIONS.hand_l):GetLength()
	aim_pose.Apply(bones, pose(pitch), weapon(true))
	local shoulder = position(bones, "upperarm_l")
	local elbow = position(bones, "forearm_l")
	local hand = position(bones, "hand_l")
	T(shoulder:Distance(elbow))["~"](upper, 1e-4)
	T(elbow:Distance(hand))["~"](lower, 1e-4)
	T((hand - shoulder):GetNormalized():Dot(pitch:GetForward()) > 0.9)["=="](true)
	local one_handed = create_bones()
	aim_pose.Apply(one_handed, pose(pitch), weapon())
	T(position(one_handed, "hand_l"):Distance(hand) > 0.1)["=="](true)
end)

T.Test("leaning tilts the whole body about the ground and keeps the feet flat", function()
	local level, leaning = create_bones(), create_bones()
	local pitch = Quat(0, 0, 0, 1)
	aim_pose.Apply(level, pose(pitch))
	local tilted = pose(pitch)
	tilted.lean_side = 0.2
	aim_pose.Apply(leaning, tilted)
	T(position(leaning, "body").x - position(level, "body").x > 0.05)["=="](true)
	T(position(leaning, "head").x - position(level, "head").x > 0.1)["=="](true)
	T(position(leaning, "upperarm_l").x - position(level, "upperarm_l").x > 0.05)["=="](true)
	T(position(leaning, "calf_r").x - position(level, "calf_r").x > 0.02)["=="](true)
	T(position(leaning, "foot_r"):Distance(position(level, "foot_r")) < 0.03)["=="](true)
	local up = leaning.foot_r:GetRotation():GetUp()
	T(up.x)["~"](0, 1e-4)
	T(up.y)["~"](1, 1e-4)
	T(leaning.thigh_r:GetRotation():GetUp().x > 0.1)["=="](true)
	local forward = create_bones()
	tilted.lean_side = 0
	tilted.lean_forward = 0.2
	aim_pose.Apply(forward, tilted)
	T(position(forward, "head").z - position(level, "head").z < -0.1)["=="](true)
	T(position(forward, "body").z - position(level, "body").z < -0.05)["=="](true)
	T(forward.foot_l:GetRotation():GetUp().z)["~"](0, 1e-4)
end)

T.Test("a matrix blend moves the translation and the rotation by the fraction", function()
	local a = Matrix44():Identity():SetTranslation(0, 0, 0)
	local b = Matrix44():Identity()
	b:SetRotation(Quat(0, 0, 0, 1):RotateYaw(math.rad(90)))
	b:SetTranslation(2, 4, 6)
	local out = Matrix44():Identity()
	aim_pose.BlendMatrix(out, a, b, 0.5)
	T(out.m30)["~"](1, 1e-9)
	T(out.m31)["~"](2, 1e-9)
	T(out.m32)["~"](3, 1e-9)
	local expected = Quat(0, 0, 0, 1):RotateYaw(math.rad(45))
	T(out:GetRotation():GetForward():Dot(expected:GetForward()))["~"](1, 1e-3)
end)

T.Test("the block arm blends in with the block weight instead of switching at half", function()
	local function left_hand(weight)
		local bones = create_bones()
		local p = pose(Quat(0, 0, 0, 1))

		if weight then
			p.anims[#p.anims + 1] = animations.NewInstance("block", weight)
		end

		aim_pose.Apply(bones, p, weapon(false))
		return position(bones, "hand_l")
	end

	local free, blocked, half = left_hand(nil), left_hand(1), left_hand(0.5)
	T(free:Distance(blocked) > 0.05)["=="](true)
	T(half:Distance(free) > 0.005)["=="](true)
	T(half:Distance(blocked) > 0.005)["=="](true)
	T(left_hand(0.499):Distance(half))["<"](0.01)
	T(left_hand(0.0005):Distance(free))["<"](1e-6)
end)

T.Test("the held weapon points down while the ready weight is low and along the aim when it is full", function()
	local function right_hand(weight)
		local bones = create_bones()
		local p = pose(Quat(0, 0, 0, 1))
		p.anims[1].weight = weight or 1
		aim_pose.Apply(bones, p, weapon(false))
		return position(bones, "hand_r")
	end

	local raised, lowered, half = right_hand(nil), right_hand(0), right_hand(0.5)
	T(raised.y - lowered.y > 0.1)["=="](true)
	T(math.abs(raised.z) > math.abs(lowered.z) - 0.2)["=="](true)
	T(half.y < raised.y and half.y > lowered.y)["=="](true)
	T(right_hand(1):Distance(raised))["<"](1e-9)
end)

T.Test("a head follow below one keeps the head nearer the view than the twisting torso", function()
	local system = import("goluwa/system.lua")
	local registry = import("lua/animations.lua")
	registry.Register(
		"head_free_test",
		{
			Kind = "action",
			AimKeys = {{0, 0.6, 0}, {1, 0.6, 0}},
			HeadKeys = {{0, 0.3}, {1, 0.3}},
		}
	)
	registry.Register("head_locked_test", {Kind = "action", AimKeys = {{0, 0.6, 0}, {1, 0.6, 0}}})

	local function head_yaw(name)
		local p = pose(Quat(0, 0, 0, 1))
		p.anims[#p.anims + 1] = registry.NewInstance(name, 1)
		p.anims[#p.anims].phase = 0.5
		p.head_time = system.GetElapsedTime() - 1
		local bones = create_bones()
		aim_pose.Apply(bones, p)
		local forward = bones.head:GetRotation():GetForward()
		return math.atan2(-forward.x, -forward.z)
	end

	T(math.abs(head_yaw("head_locked_test")))["~"](0.6, 0.02)
	T(math.abs(head_yaw("head_free_test")))["~"](0.18, 0.02)
end)

T.Test("head keys nod, turn and tilt the head alone", function()
	local registry = import("lua/animations.lua")
	registry.Register(
		"head_nod_test",
		{Kind = "action", HeadKeys = {{0, 1, 0.3, 0, 0}, {1, 1, 0.3, 0, 0}}}
	)
	local p = pose(Quat(0, 0, 0, 1))
	p.anims[#p.anims + 1] = registry.NewInstance("head_nod_test", 1)
	p.anims[#p.anims].phase = 0.5
	local bones = create_bones()
	aim_pose.Apply(bones, p)
	T(bones.head:GetRotation():GetForward().y)["~"](math.sin(0.3), 0.02)
	T(bones.neck:GetRotation():GetForward().y)["~"](0, 1e-4)
	T(position(bones, "head"):Distance(POSITIONS.head))["<"](1e-6)
end)

T.Test("the head stays on the view while the torso arches when its follow is zero", function()
	local registry = import("lua/animations.lua")
	registry.Register(
		"arch_free_test",
		{Kind = "action", TorsoKeys = {{0, 0.5}, {1, 0.5}}, HeadKeys = {{0, 0}, {1, 0}}}
	)
	registry.Register("arch_locked_test", {Kind = "action", TorsoKeys = {{0, 0.5}, {1, 0.5}}})

	local function head_pitch(name)
		local p = pose(Quat(0, 0, 0, 1))
		p.anims[#p.anims + 1] = registry.NewInstance(name, 1)
		p.anims[#p.anims].phase = 0.5
		local bones = create_bones()
		aim_pose.Apply(bones, p)
		return bones.head:GetRotation():GetForward().y
	end

	T(math.abs(head_pitch("arch_locked_test")) > 0.1)["=="](true)
	T(head_pitch("arch_free_test"))["~"](0, 0.02)
end)
