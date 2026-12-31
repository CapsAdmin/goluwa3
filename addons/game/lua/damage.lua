local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local pvars = import("goluwa/cli/pvars.lua")
local damage = {}
local NO_ATTRIBUTES = {}
local godmode = pvars.Setup2{
	key = "sv_godmode",
	category = "Game",
	group = "Server",
	prefix = "sv_",
	default = false,
	help = "players take no damage (each player can also toggle it for themselves with the god command)",
}

function damage.IsGod(victim)
	return victim.health:IsGodMode() or godmode:Get() and victim.player_controller ~= nil
end

-- damage types that heal, they get through to the attacker's own side
damage.HealingTypes = {}

local function heals(type_name, attributes)
	if damage.HealingTypes[type_name] then return true end

	for _, name in ipairs(attributes) do
		if damage.HealingTypes[name] then return true end
	end

	return false
end

-- whether the attacker can not hurt the victim because they are on the same side. it takes an npc on either end, and one of them having
-- friendly fire on is enough to let it through. so is a grudge between them: that is a fight and not an accident, like that of a companion
-- with another player who hurt its leader
function damage.IsSpared(attacker, victim, type_name, attributes)
	if not attacker or attacker == victim or not attacker:IsValid() then
		return false
	end

	local from, to = attacker.ai_controller, victim.ai_controller

	if not from and not to then return false end

	if from and from.FriendlyFire or to and to.FriendlyFire then return false end

	if
		from and
		from:GetValidGrudge() == victim or
		to and
		to:GetValidGrudge() == attacker
	then
		return false
	end

	local same_side

	if to then
		same_side = to:IsSameSide(attacker)
	else
		same_side = from:IsSameSide(victim)
	end

	return same_side and not heals(type_name, attributes or NO_ATTRIBUTES)
end

function damage.Info(fields)
	fields.Damage = fields.Damage or 0
	fields.Type = fields.Type or "generic"
	fields.Attributes = fields.Attributes or NO_ATTRIBUTES
	fields.Position = fields.Position or Vec3()
	fields.Normal = fields.Normal or Vec3(0, 1, 0)
	fields.Force = fields.Force or Vec3()
	return fields
end

local TRACE_OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}

local function is_target(entity)
	return entity.ragdoll_part ~= nil or not entity.ragdoll
end

function damage.Sweep(origin, movement, attacker, radius)
	return physics.Sweep(origin, movement, radius or 0, attacker, is_target, TRACE_OPTIONS)
end

function damage.GetVictim(entity)
	local part = entity.ragdoll_part

	if part then return part.Character, part.Multiplier end

	return entity, 1
end

do
	local aimed_at

	local function is_target_or_aimed_at(entity)
		return entity == aimed_at or is_target(entity)
	end

	-- whether nothing is in the way of a shot at the target. reaching its capsule is enough, where a shot goes on to the hitboxes in it
	function damage.CanReach(origin, movement, attacker, target)
		aimed_at = target
		local hit = physics.Sweep(origin, movement, 0, attacker, is_target_or_aimed_at, TRACE_OPTIONS)
		return not hit or hit.entity ~= nil and damage.GetVictim(hit.entity) == target
	end
end

function damage.Deal(victim, info)
	assert(network.HasAuthority(), "damage is only dealt by the authority")
	damage.Info(info)

	if
		info.Damage >= 0 and
		damage.IsSpared(info.Attacker, victim, info.Type, info.Attributes)
	then
		info.Cancel = true
		return 0
	end

	event.Call("ModifyDamage", victim, info)

	if info.Cancel or info.Damage > 0 and damage.IsGod(victim) then return 0 end

	victim.health:TakeDamage(info)
	return info.Damage
end

return damage
