local new_event = import("goluwa/network/replicated_event.lua")
local fluid = import("goluwa/physics/fluid.lua")
local impact_strength = import("lua/impacts.lua")
-- Splashes from things that are not bodies falling in: a bullet crossing the surface, a blast near it, a slam on ground under
-- shallow water, a foot stepping in it and a blade cutting through it (a wading body makes its rings and wake by itself). The water impacts
-- (render3d/water/impacts.lua) draw the rings, spray and foam, and autorun/audio/splash_sounds.lua sounds every one.
local splashes = {}
-- a bullet opens a cavity a couple of centimetres across and throws a thin jet and a little crown; it is far too fast to be the
-- speed the drops get, so it slams as a small body at this speed would
local BULLET_RADIUS = 0.02
-- a pistol round's kinetic energy, joules; its rings carry the share a slam gives the waves
local BULLET_ENERGY = 500
local BULLET_SLAM_SPEED = 3.5
local BULLET_SPRAY = 0.65
-- a blast lifts the water within about BLAST_REACH of its radius of the surface, from above or below, into a dome and plume
-- as wide as a share of its radius, harder the closer it is
local BLAST_REACH = 0.5
local BLAST_WIDTH = 0.25
-- joules per cubic metre of blast radius (a 6 m grenade is about 0.2 kg of TNT, 0.9 MJ)
local BLAST_ENERGY = 4000
local BLAST_SLAM_SPEED = 14
local BLAST_SPRAY = 3
local BLAST_FOAM = 3
-- metres of water over the ground, for every unit of strength, that a slam still throws up
local SLAM_REACH = 0.4
local SLAM_WIDTH = 0.12
local SLAM_SPEED = 2.2
local MAX_SLAM_SPEED = 12
-- a foot deeper than this comes down through water that the leg already moves along with it
local STEP_DEPTH = 0.6
local MIN_DEPTH = 0.01
local STEP_RADIUS = 0.07
local BLADE_RADIUS = 0.07
-- the water a blade takes along flies at a share of its speed, up to this
local BLADE_CARRY = 0.35
local MAX_BLADE_CARRY = 4
local impacts

local function get_impacts()
	if impacts == nil then
		impacts = CLIENT and import("goluwa/render3d/water/impacts.lua") or false
	end

	return impacts
end

local function enabled()
	return CLIENT and get_impacts() and true or false
end

-- a shot from a to b (where it hit, or as far as it reaches): splashes where it goes into the water or comes out of it
function splashes.Bullet(from, to)
	local water = get_impacts()

	if not water then return end

	local x, y, z, entering, ocean = water.FindCrossing(from.x, from.y, from.z, to.x, to.y, to.z)

	if not x then return end

	local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
	local length = math.sqrt(dx * dx + dy * dy + dz * dz)
	-- the water closes behind it as from a small body slamming in along the shot, or bursting out of it
	local s = BULLET_SLAM_SPEED / length
	local energy = BULLET_ENERGY * water.WAVE_ENERGY * (entering and 1 or 0.25)
	local volume = water.VolumeForEnergy(energy, BULLET_RADIUS)
	water.Add(
		x,
		y,
		z,
		volume,
		BULLET_RADIUS,
		ocean,
		0.2,
		BULLET_SPRAY,
		dx * s,
		-math.max(math.abs(dy * s), 2.6),
		dz * s,
		"bullet"
	)
end

-- replicated: the authority calls it with a blast's position and radius, every client splashes the water it reaches
splashes.Blast = new_event(
	"water_blast",
	function(position, radius)
		local water = get_impacts()
		local reach = radius * BLAST_REACH
		local surface_y, ocean = water.SurfaceAt(position.x, position.y, position.z)

		if not surface_y then return end

		local distance = math.abs(position.y - surface_y)

		if distance > reach then return end

		local strength = 1 - distance / reach
		local width = radius * BLAST_WIDTH
		water.Add(
			position.x,
			surface_y,
			position.z,
			water.VolumeForEnergy(BLAST_ENERGY * radius ^ 3 * water.WAVE_ENERGY * strength, width),
			width,
			ocean,
			BLAST_FOAM * strength,
			BLAST_SPRAY * strength,
			0,
			-BLAST_SLAM_SPEED * strength,
			0,
			"blast"
		)
	end,
	enabled
)

-- water often ends exactly at the ground, which a point on the ground is not inside of
local BED = 0.01

-- metres of water over a position, 0 in the dry
function splashes.GetDepth(position)
	if not fluid.HasRegions() then return 0 end

	local depth = fluid.GetDepth(position.x, position.y + BED, position.z)
	return depth and depth > 0 and depth + BED or 0
end

local kinds = {}

function kinds.blast(water, info, depth)
	local share = 1 - depth / (SLAM_REACH * info.Strength)

	if share <= 0 then return end

	local position = info.Position
	local width = SLAM_WIDTH * info.Strength
	local energy = impact_strength.GetEnergy(info.Strength) * water.WAVE_ENERGY * share
	-- a puddle has no more to give than what stands in it
	local volume = math.min(water.VolumeForEnergy(energy, width), math.pi * width * width * depth)
	water.Add(
		position.x,
		position.y + depth,
		position.z,
		volume,
		width,
		false,
		2 * share,
		2 * share,
		0,
		-math.min(SLAM_SPEED * info.Strength, MAX_SLAM_SPEED) * share,
		0,
		"blast"
	)
end

function kinds.foot(water, info, depth)
	if depth > STEP_DEPTH then return end

	local position = info.Position
	local velocity = info.Entity.rigid_body and info.Entity.rigid_body:GetVelocity()
	local hard = math.clamp(info.Speed / 3, 0.2, 1.2)
	local radius = STEP_RADIUS * info.Entity.transform:GetScale().y
	water.Add(
		position.x,
		position.y + depth,
		position.z,
		math.pi * radius * radius * math.min(depth, 0.12) * hard,
		radius,
		false,
		0.35 * hard,
		0.7 * hard,
		velocity and velocity.x * 0.4 or 0,
		-1.2 - 1.6 * hard,
		velocity and velocity.z * 0.4 or 0,
		"step"
	)
end

function kinds.blade(water, info)
	local position, velocity, strength = info.Position, info.Force, info.Strength
	local radius = BLADE_RADIUS * strength
	local speed = velocity:GetLength()
	local carry = math.min(BLADE_CARRY, MAX_BLADE_CARRY / speed)
	water.Add(
		position.x,
		position.y,
		position.z,
		radius ^ 3 * 2,
		radius,
		false,
		0.5 * strength,
		0.9 * strength,
		velocity.x * carry,
		-math.min(speed * 0.3, 3.5),
		velocity.z * carry,
		"blade"
	)
end

function splashes.Show(info)
	local show = kinds[info.Kind]

	if not show then return end

	local depth = splashes.GetDepth(info.Position)

	if depth < MIN_DEPTH and info.Kind ~= "blade" then return end

	show(get_impacts(), info, depth)
end

return splashes
