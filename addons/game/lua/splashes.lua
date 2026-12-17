local new_event = import("goluwa/network/replicated_event.lua")
-- Splashes from things that are not bodies falling in: a bullet crossing the surface and a blast near it. The water impacts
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
return splashes
