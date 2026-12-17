local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local units = import("goluwa/static_world/units.lua")
local BONE = Matrix44()
local MUZZLE = Matrix44()
local LOCAL_INVERSE = Matrix44()
local sounds = import("lua/sounds.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local UP = Vec3(0, 1, 0)
-- a zombie rowing a boat with a turret. It is an npc (kind "rowing_zombie", motor "boat",
-- lua/fishing/prefabs/rowing_zombie.lua) that hates seagulls: the turret aims at and shoots what it is angry at.
-- The rower sits facing the stern and rows as fast as the boat moves: the oars swing in their oarlocks and the
-- arms reach for their handles. The turret (a ceiling turret stood on its head) follows what it shoots at
local META = objects.CreateTemplate("fishing_rowing_zombie")
META.Network = {
	Aim = {"vec3", 0.1},
	Aiming = {"boolean", 0.1, "reliable"},
}
META:StartStorable()
META:GetSet("BulletDamage", 3)
-- meters the boat moves forward per stroke
META:GetSet("StrokeLength", 1.5)
META:EndStorable()
META:GetSet("Aim", Vec3())
META:IsSet("Aiming", false)

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.stroke = 0

	if RENDER_3D then self:AddGlobalEvent("Update") end
end

function META:GetItem()
	return self.Owner.fishing_item
end

-- bullets leave the turret's muzzle, its "eyes" attachment
function META:GetShootPosition()
	local turret = RENDER_3D and self.Owner.prefab:GetNode("turret")
	local muzzle = turret and turret.animator:GetBoneMatrix("eyes", MUZZLE)

	if muzzle then
		return Vec3(muzzle:GetMultiplied(turret.transform:GetWorldMatrix(), MUZZLE):GetTranslation())
	end

	return self:GetItem():GetPosition() + Vec3(0, 0.6, 0)
end

-- what it is angry at and can shoot, if anything
function META:GetTarget()
	local ai = self.Owner.ai_controller

	if not ai or ai:GetMood() ~= "angry" then return end

	local target = ai:GetValidGrudge()
	local range = ai:GetDefinition().Attack.Range

	if
		target and
		target.transform:GetPosition():Distance(self:GetItem():GetPosition()) < range
	then
		return target
	end
end

function META:OnFishMove()
	local target = self:GetTarget()
	self:SetAiming(target ~= nil)

	if target then self:SetAim(target.transform:GetPosition()) end
end

function META:OnNPCAttack(target)
	local origin = self:GetShootPosition()
	bullets.Fire{
		Attacker = self.Owner,
		Origin = origin,
		Direction = (target.transform:GetPosition() - origin):GetNormalized(),
		Spread = 0.05,
		Damage = self.BulletDamage,
		Range = self.Owner.ai_controller:GetDefinition().Attack.Range,
		Impulse = 1,
	}
	sounds.Emit(
		self.Owner,
		"npc/turret_floor/shoot" .. math.random(3) .. ".wav",
		120,
		math.randomf(0.7, 0.8)
	)
end

function META:OnDeath()
	if network.HasAuthority() then self:SetAiming(false) end
end

-- the rower's legs are bent to sit and the turret's gun is turned to face away from its arm;
-- angles are Source's pitch, yaw and roll, added to the pose of each bone
local KNEE = 70
local BENDS = {
	rower = {
		["ValveBiped.Bip01_R_Thigh"] = {-15.28, -68.875, 0},
		["ValveBiped.Bip01_L_Thigh"] = {-15.28, -68.875, 0},
		["ValveBiped.Bip01_R_Calf"] = {0, KNEE, 0},
		["ValveBiped.Bip01_L_Calf"] = {0, KNEE, 0},
	},
	turret = {UpDown = {0, 180, 0}},
}
-- the oars in the boat's space: an oarlock on each gunwale, toward the stern from the seat, and how far the handle
-- reaches inboard of it and the plank outboard
local OARLOCK = Vec3(0.55, 0.28, 0.52)
local INBOARD = 0.42
local OAR_LENGTH = 2.56
-- the stroke: the oars sweep from the catch (handles toward the stern) to the finish (handles at the chest) with the
-- blades dipped, then back with them lifted
local CATCH, FINISH = math.rad(-21), math.rad(17)
local DIPPED, LIFTED = math.rad(14), math.rad(3)
-- facing the stern, the rower's right hand holds the oar on the boat's -x side; oar is the side of the boat its oarlock
-- is on, elbow the side of the rower's model its elbow points to
local ARMS = {
	right = {
		oar = -1,
		elbow = 1,
		upper = "ValveBiped.Bip01_R_UpperArm",
		lower = "ValveBiped.Bip01_R_Forearm",
		hand = "ValveBiped.Bip01_R_Hand",
	},
	left = {
		oar = 1,
		elbow = -1,
		upper = "ValveBiped.Bip01_L_UpperArm",
		lower = "ValveBiped.Bip01_L_Forearm",
		hand = "ValveBiped.Bip01_L_Hand",
	},
}

function META:BendBones(node, bends)
	local rig = node.animator.rig

	if not rig or node.bent_rig == rig then return end

	node.bent_rig = rig

	for bone, angles in pairs(bends) do
		rig:SetBone(
			bone,
			Matrix44():SetRotation(units.AnglesToEngine(angles[1], angles[2], angles[3])),
			"local"
		)
	end
end

-- the direction of the oar from its oarlock out to the blade, in the boat's space
local function get_oar_direction(side, stroke)
	local drive = stroke < 0.5
	local t = drive and stroke * 2 or 2 - stroke * 2
	local sweep = CATCH + (FINISH - CATCH) * (1 - math.cos(math.pi * t)) / 2
	local dip = LIFTED + (drive and (DIPPED - LIFTED) * math.sin(math.pi * t) or 0)
	return Vec3(
		side * math.cos(sweep) * math.cos(dip),
		-math.sin(dip),
		math.sin(sweep) * math.cos(dip)
	)
end

-- the rotation taking direction a onto direction b
local function rotation_between(a, b)
	local axis = a:GetCross(b)
	local length = axis:GetLength()

	if length < 1e-6 then return Quat(0, 0, 0, 1) end

	return QuatFromAxis(math.atan2(length, a:Dot(b)), axis / length)
end

local function turn_bone(rig, name, from, to)
	local bone = rig:GetBone(name, BONE)
	local position = Vec3(bone:GetTranslation())
	local rotation = rotation_between(from:GetNormalized(), to:GetNormalized()) * bone:GetRotation()
	rig:SetBone(
		name,
		Matrix44():SetRotation(rotation):SetTranslation(position.x, position.y, position.z),
		"model"
	)
end

local function bone_position(rig, name)
	return Vec3(rig:GetBonePosition(name))
end

-- bends the arm so its hand is at target, the elbow out to the side and down; everything in the model's space.
-- It starts from the animated arm each time: turning last frame's solved bones again would pile up their twist
local function reach(rig, arm, target)
	rig:ClearBone(arm.upper)
	rig:ClearBone(arm.lower)
	local shoulder = bone_position(rig, arm.upper)
	local elbow = bone_position(rig, arm.lower)
	local hand = bone_position(rig, arm.hand)
	local upper, lower = elbow:Distance(shoulder), hand:Distance(elbow)
	local offset = target - shoulder
	local distance = math.clamp(offset:GetLength(), math.abs(upper - lower) + 0.01, upper + lower - 0.01)
	local direction = offset:GetNormalized()
	local along = (upper * upper - lower * lower + distance * distance) / (2 * distance)
	local pole = Vec3(arm.elbow, -1, 0.3)
	pole = (pole - direction * pole:Dot(direction)):GetNormalized()
	local new_elbow = shoulder + direction * along + pole * math.sqrt(math.max(upper * upper - along * along, 0))
	turn_bone(rig, arm.upper, elbow - shoulder, new_elbow - shoulder)
	turn_bone(
		rig,
		arm.lower,
		bone_position(rig, arm.hand) - new_elbow,
		shoulder + direction * distance - new_elbow
	)
end

function META:Row()
	local prefab = self.Owner.prefab
	local rower = prefab:GetNode("rower")
	local rig = rower.animator.rig
	local to_rower = rower.transform:GetLocalMatrix():GetInverse(LOCAL_INVERSE)

	for name, arm in pairs(ARMS) do
		local oarlock = Vec3(OARLOCK.x * arm.oar, OARLOCK.y, OARLOCK.z)
		local direction = get_oar_direction(arm.oar, self.stroke)
		local oar = prefab:GetNode("oar_" .. name)
		oar.transform:SetPosition(oarlock)
		oar.transform:SetRotation(Quat():SetLookDirection(direction, UP))
		prefab:GetNode("oar_" .. name .. "_model").transform:SetPosition(Vec3(0, 0, -(OAR_LENGTH / 2 - INBOARD)))

		if rig then
			reach(rig, arm, to_rower:TransformVector(oarlock - direction * INBOARD))
		end
	end
end

function META:OnUpdate(dt)
	local prefab = self.Owner.prefab

	for name, bends in pairs(BENDS) do
		self:BendBones(prefab:GetNode(name), bends)
	end

	local item = self:GetItem()
	local forward = self.Owner.transform:GetRotation():VecMul(self.Owner.fishing_fish.Forward)
	self.stroke = (self.stroke + item:GetVelocity():Dot(forward) * dt / self.StrokeLength) % 1
	self:Row()
	local turret = prefab:GetNode("turret")

	if self.Aiming then
		local position = turret.transform:GetWorldPosition()
		local parent = turret:GetParent().transform:GetWorldRotation()
		local direction = (self.Aim - position):GetNormalized()
		turret.transform:SetRotation(parent:GetConjugated() * Quat():SetLookDirection(direction, -UP))
	end
end

return META:Register()
