local damage = import("lua/damage.lua")
-- what a weapon with a moveset can cast, one file for each in lua/jrpg/spells. A spell knows what it costs, how hard it
-- hits and what it does; its elements are those of the weapon, and the move that casts it says when and from where
local spells = {}
spells.Registered = {}
-- the element of a weapon that has none
local PLAIN = {"generic"}
-- how far a spell stays off a wall that the weapon reaches into
local WALL_GAP = 0.2

-- def = {Mana, Drain = the mana a second it takes for as long as it is held, Damage, Range = how far it finds a target, Up, Down = the way it leaves the weapon if not forwards, Cast = function(cast)}
function spells.Register(name, def)
	assert(type(def.Cast) == "function", "spell " .. name .. " needs a Cast function")
	def.Name = name
	def.Mana = def.Mana or 0
	def.Damage = def.Damage or 0
	def.Range = def.Range or 60
	spells.Registered[name] = def
	return def
end

function spells.Get(name)
	return assert(spells.Registered[name], "unknown spell " .. tostring(name))
end

-- what a move costs, all of its spells together
function spells.GetMana(move)
	local mana = 0

	for _, event in ipairs(move.Events) do
		if event.Type == "spell" then mana = mana + spells.Get(event.Spell).Mana end
	end

	return mana
end

local function find_target(caster, eye, forward, range)
	local hit = damage.Sweep(eye, forward * range, caster)

	if not hit then return nil, eye + forward * range end

	local victim = hit.entity and damage.GetVictim(hit.entity)

	if victim and victim.health and victim ~= caster then
		return victim, hit.point:Copy()
	end

	return nil, hit.point:Copy()
end

-- on the authority, at a spell event of a move. The origin is where the event says the weapon is instead of where its
-- model is, a server does not pose anyone
function spells.Cast(event, caster, weapon, aim, move)
	local spell = spells.Get(event.Spell)
	local info = weapon.weapon
	local side = info:GetEquipped() == "left" and -1 or 1
	local forward = aim:GetForward()
	local eye = caster.transform:GetPosition() + caster.character_movement:GetViewOffset()
	local from = event.From or {0, 0, 0.6}
	local offset = aim:GetRight() * (from[1] * side) + aim:GetUp() * from[2] + forward * from[3]
	local wall = damage.Sweep(eye, offset, caster)

	if wall then
		local reach = math.max((wall.point - eye):GetLength() - WALL_GAP, 0)
		offset = offset:GetNormalized() * math.min(reach, offset:GetLength())
	end

	local target, target_point

	if event.Target == "self" then
		target = caster
	else
		target, target_point = find_target(caster, eye, forward, spell.Range)
	end

	local bow = event.Bow
	return spell.Cast{
		Spell = spell,
		Caster = caster,
		Move = move,
		Weapon = weapon,
		Origin = eye + offset,
		Direction = forward,
		Target = target,
		TargetPoint = target_point,
		Elements = info.Attributes[1] and info.Attributes or PLAIN,
		Damage = spell.Damage * (event.Damage or 1) * info:GetDamageScale(),
		Bow = bow and {x = bow[1] * side, y = bow[2]} or nil,
	}
end

return spells
