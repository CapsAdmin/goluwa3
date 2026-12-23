local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local system = import("goluwa/system.lua")
local Material = import("goluwa/render3d/material/material.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local runtime_decals = import("goluwa/render3d/surfaces/runtime_decals.lua")
local emitters = import("lua/emitters.lua")
local sound_profiles = import("lua/sound_profiles.lua")
local sounds = import("lua/sounds.lua")
local splashes = import("lua/splashes.lua")
-- what breaks off a surface that is struck. The surface decides what flies, the kind of the impact in what shape and its
-- strength (impacts.GetStrength) how much
local impact_debris = {}
local MAX_DISTANCE = 60
-- wet ground raises no dust, and under this much water nothing is thrown out of it
local WET_DEPTH = 0.02
local COVERED_DEPTH = 0.5
local MIN_BLUNT_STRENGTH = 0.5
-- for an impact of strength 1
local STEP_PUFFS = 18
-- the dust of something that comes down grows with its energy, 1 being that of strength 1: a jump has a bit more
local MIN_PUFFS = 1
local PUFFS = 5
local MAX_PUFFS = 60
-- the size of the puffs, up to which energy
local SIZES = {{Energy = 2.5, Scale = 0.6}, {Energy = 9, Scale = 1}, {Scale = 1.5}}
-- the most of the dust that is thrown ahead, reached at this energy, and the least speed along the ground for it
local MAX_AHEAD = 0.8
local AHEAD_ENERGY = 4
local MIN_ALONG = 0.5
-- how steep it is thrown
local RISE = 0.12
local CLOD_STRENGTH = 1.3
local LAND_CLODS = 5
local SKID_PUFFS = 6
local SKID_CLODS = 1.5
-- the share of the dust of loose ground that lies on hard ground
local FIRM = 0.6
-- a body that tumbles or settles against the same thing throws debris this often at most, seconds
local INTERVAL = 0.15
local MAX_CHIPS = 24
local MAX_CHUNKS = 40
local MAX_DUST = 260
local CRASH_STRENGTH = 2
local CRASH_INTERVAL = 0.1
-- the loudness of a crash of strength REFERENCE_STRENGTH, which is a plain slam of a sword
local CRASH_SPL = 105
local REFERENCE_STRENGTH = 3
local CRACK_LIFE = 20
local CRACK_FADE = 6
local CRACK_DEPTH = 0.3
-- Dust is the color of the dust, brighter than the surface because thin dust gives back little of the light.
-- Bits is how many small pieces a bullet knocks off, Chips what they look like, Clods whether feet tear them out. Loose is how readily feet raise it
local MATERIALS = {
	stone = {
		Dust = Color(1.75, 1.7, 1.62, 1),
		Puffs = 46,
		Bits = 13,
		Chips = {Color = Color(0.24, 0.23, 0.22, 1), Roughness = 0.9},
		Blast = {
			Chunks = "stone_chunks",
			Dust = "stone_dust",
			Crack = {Texture = "ground_crack", Color = Color(0.03, 0.03, 0.03, 1)},
			Crash = {"ambient/levels/outland/ol01_rock_crash.wav"},
		},
		Skirt = true,
	},
	plaster = {
		Dust = Color(2.6, 2.56, 2.48, 1),
		Puffs = 54,
		Bits = 10,
		Chips = {Color = Color(0.7, 0.69, 0.66, 1), Roughness = 0.95},
	},
	metal = {
		Sparks = 16,
	},
	wood = {
		Dust = Color(1.7, 1.3, 0.85, 1),
		Puffs = 26,
		Bits = 16,
		Chips = {Color = Color(0.62, 0.44, 0.26, 1), Roughness = 0.85, Size = 1.5},
	},
	dirt = {
		Dust = Color(0.95, 0.72, 0.5, 1),
		Puffs = 44,
		Loose = 0.7,
		Bits = 18,
		Clods = true,
		Chips = {Color = Color(0.1, 0.07, 0.045, 1), Roughness = 1, Mesh = "sphere"},
	},
	-- dirt that is held together: clods, and dust only where something breaks it open
	turf = {
		Dust = Color(0.95, 0.72, 0.5, 1),
		Puffs = 44,
		Bits = 18,
		Clods = true,
		Chips = {Color = Color(0.1, 0.07, 0.045, 1), Roughness = 1, Mesh = "sphere"},
	},
	sand = {
		Dust = Color(2.1, 1.72, 1.2, 1),
		Puffs = 60,
		Loose = 1,
	},
	snow = {
		Dust = Color(3, 3.1, 3.25, 1),
		Puffs = 56,
		Loose = 1,
		Bits = 5,
		Clods = true,
		Chips = {Color = Color(0.85, 0.88, 0.92, 1), Roughness = 0.9, Mesh = "sphere"},
	},
	ice = {
		Dust = Color(1.7, 1.85, 2, 1),
		Puffs = 24,
		Bits = 12,
		Chips = {Color = Color(0.7, 0.82, 0.9, 1), Roughness = 0.1},
	},
	glass = {
		Bits = 20,
		Chips = {Color = Color(0.75, 0.86, 0.85, 1), Roughness = 0.3, Size = 1.8},
	},
	foliage = {
		Bits = 7,
		Chips = {
			Color = Color(0.14, 0.27, 0.06, 1),
			Roughness = 0.7,
			Mesh = "leaf",
			Size = 3,
			Drag = 4,
		},
	},
	-- plastic, rubber, cloth and paper
	soft = {
		Dust = Color(0.8, 0.8, 0.8, 1),
		Puffs = 18,
		Bits = 3,
		Chips = {Color = Color(0.25, 0.25, 0.25, 1), Roughness = 0.6},
	},
}
local SURFACES = {
	default = "stone",
	concrete = "stone",
	concrete_block = "stone",
	brick = "stone",
	rock = "stone",
	boulder = "stone",
	gravel = "stone",
	asphalt = "stone",
	tile = "stone",
	porcelain = "plaster",
	pottery = "stone",
	drywall = "plaster",
	ceiling_tile = "plaster",
	dirt = "dirt",
	grass = "turf",
	mud = "turf",
	sand = "sand",
	snow = "snow",
	ice = "ice",
	foliage = "foliage",
	metal = "metal",
	metal_vent = "metal",
	metal_box = "metal",
	metal_barrel = "metal",
	canister = "metal",
	computer = "metal",
	metal_grate = "metal",
	chainlink = "metal",
	chain = "metal",
	ladder = "metal",
	grenade = "metal",
	paintcan = "metal",
	popcan = "metal",
	weapon = "metal",
	vehicle = "metal",
	wood = "wood",
	wood_solid = "wood",
	wood_box = "wood",
	wood_crate = "wood",
	wood_furniture = "wood",
	wood_panel = "wood",
	wood_plank = "wood",
	glass = "glass",
	glass_bottle = "glass",
	plastic = "soft",
	plastic_barrel = "soft",
	cardboard = "soft",
	paper_cup = "soft",
	carpet = "soft",
	rubber = "soft",
}

for name, material in pairs(MATERIALS) do
	local chips = material.Chips

	if chips then
		local size = chips.Size or 1
		vfx.DefineDebris(
			"chips_" .. name,
			{
				Color = chips.Color,
				Metallic = 0,
				Roughness = chips.Roughness,
				DoubleSided = chips.Mesh == "leaf",
			},
			{
				Collision = "rays",
				Drag = chips.Drag or 0.3,
				Friction = 0.6,
				GravityScale = 1,
				Lifetime = {0.6, 1.6},
				MaxParticles = 96,
				Mesh = chips.Mesh or "shard",
				OnHit = "bounce",
				Restitution = 0.3,
				Size = {
					Keys = {{0, 0.006 * size}, {0.8, 0.006 * size}, {1, 0}},
					MaxKeys = {{0, 0.026 * size}, {0.8, 0.025 * size}, {1, 0}},
				},
				Speed = {0.8, 6},
				Spin = {-700, 700},
				Spread = 36,
			}
		)
		material.ChipsKey = "chips_" .. name
	end

	if material.Dust then
		material.DustInputs = {Tint = material.Dust}
		material.SizedInputs = {}

		for i, size in ipairs(SIZES) do
			material.SizedInputs[i] = {Tint = material.Dust, Scale = size.Scale}
		end
	end
end

vfx.DefineDebris(
	"stone_chunks",
	{Color = Color(0.24, 0.23, 0.22, 1), Metallic = 0, Roughness = 0.9},
	{
		Collision = "rays",
		Drag = 0.2,
		GravityScale = 1.3,
		Lifetime = {1, 2.2},
		MaxParticles = 128,
		Mesh = "shard",
		Restitution = 0.35,
		Shape = "disc",
		ShapeSize = Vec3(0.8, 0.8, 0.8),
		Size = {
			Keys = {{0, 0.03}, {0.8, 0.028}, {1, 0}},
			MaxKeys = {{0, 0.14}, {0.8, 0.13}, {1, 0}},
		},
		Speed = {2, 7.5},
		Spin = {-600, 600},
		Spread = 48,
	}
)

function impact_debris.GetMaterial(surface)
	return MATERIALS[SURFACES[surface]]
end

local last_blunt = table.weak("k")
local last_crash = -math.huge
local crack_materials = {}

local function crack(kind, position, normal, size)
	local material = crack_materials[kind]

	if not material then
		material = Material.New()
		material:SetAlbedoTexture(vfx.GetTexture(kind.Texture))
		material:SetColorMultiplier(kind.Color)
		material:SetRoughnessMultiplier(1)
		material:SetMetallicMultiplier(0)
		crack_materials[kind] = material
	end

	runtime_decals.Add{
		Position = position,
		Normal = normal,
		Material = material,
		Size = Vec2(size, size),
		Depth = CRACK_DEPTH,
		Angle = math.randomf(0, math.pi * 2),
		Lifetime = CRACK_LIFE,
		Fade = CRACK_FADE,
	}
end

local function crash(paths, position, strength)
	local now = system.GetElapsedTime()

	if now - last_crash < CRASH_INTERVAL then return end

	last_crash = now
	local size = strength / REFERENCE_STRENGTH
	sounds.Play(
		paths[math.random(#paths)],
		position,
		sounds.SPLToVolume(CRASH_SPL) * size,
		size ^ -0.15 * math.randomf(0.95, 1.05)
	)
end

local function count(amount, most)
	return math.min(math.ceil(amount), most)
end

local kinds = {}
local SPARK_COLOR = Color(1, 0.7, 0.4, 1)
local away = Vec3()

-- halfway between straight out of the surface and the way a ball would bounce off it
local function get_away(normal, force)
	local length = force:GetLength()

	if length == 0 then return normal end

	local into = normal:GetDot(force) / length
	away:Set(
		force.x / length * 0.5 + normal.x * (1 - into),
		force.y / length * 0.5 + normal.y * (1 - into),
		force.z / length * 0.5 + normal.z * (1 - into)
	)
	return away:Normalize()
end

-- low over the surface, the way force goes along it
local function get_along(normal, force)
	local into = normal:GetDot(force)
	local x, y, z = force.x - normal.x * into, force.y - normal.y * into, force.z - normal.z * into
	local length = math.sqrt(x * x + y * y + z * z)

	if length < MIN_ALONG then return normal end

	away:Set(
		x / length + normal.x * RISE,
		y / length + normal.y * RISE,
		z / length + normal.z * RISE
	)
	return away:Normalize()
end

local function get_size(energy)
	for i = 1, #SIZES - 1 do
		if energy < SIZES[i].Energy then return i end
	end

	return #SIZES
end

-- dust pressed out from under something that comes down: around it, and the more it moved along the more goes ahead of it
local function raise_dust(material, info, strength, share)
	local energy = strength ^ 3
	local inputs = material.SizedInputs[get_size(energy)]
	local amount = math.min(MIN_PUFFS + PUFFS * energy, MAX_PUFFS) * share
	local force, ahead = info.Force, 0

	if force then
		local into = info.Normal:GetDot(force)
		local along = math.sqrt(math.max(force:GetDot(force) - into * into, 0))

		if along >= MIN_ALONG then
			ahead = MAX_AHEAD * along / (along + math.abs(into)) * math.clamp(energy / AHEAD_ENERGY, 0, 1)
			emitters.Burst(
				"ground_jet",
				info.Position,
				get_along(info.Normal, force),
				math.ceil(amount * ahead),
				inputs
			)
		end
	end

	emitters.Burst("ground_dust", info.Position, info.Normal, math.ceil(amount * (1 - ahead)), inputs)
end

function kinds.bullet(material, info, strength, wet)
	local position = info.Position
	local direction = get_away(info.Normal, info.Force)

	if material.Dust and not wet then
		emitters.Burst(
			"bullet_dust",
			position,
			direction,
			count(material.Puffs * strength, MAX_DUST),
			material.DustInputs
		)
	end

	if material.Chips then
		vfx.Debris(material.ChipsKey, position, direction, count(material.Bits * strength, MAX_CHIPS))
	end

	if material.Sparks then
		emitters.Burst(
			"bullet_sparks",
			position,
			direction,
			count(material.Sparks * strength * math.randomf(0.4, 1.4), MAX_CHIPS)
		)
		vfx.Flash(position + info.Normal * 0.08, SPARK_COLOR, 6 * strength, 0.05, {Range = 3})
	end
end

-- something held or thrown that is no bullet: the same, without the hole
kinds.strike = kinds.bullet

function kinds.blunt(material, info, strength, wet)
	if not material.Skirt or strength < MIN_BLUNT_STRENGTH then return end

	local now = system.GetElapsedTime()
	local row = last_blunt[info.Entity]

	if not row then
		row = table.weak("k")
		last_blunt[info.Entity] = row
	end

	if now - (row[info.Other] or -math.huge) < INTERVAL then return end

	row[info.Other] = now
	local profile = sound_profiles.Get()
	-- the softer of the two gives way, and something soft breaks little off stone
	local hardness = profile.GetImpact(info.OtherSurface).hardness - profile.GetImpact(info.Surface).hardness

	if not wet then
		raise_dust(material, info, strength, 1)
	end

	strength = strength * math.clamp(1 + hardness, 0.1, 1)

	if strength >= MIN_BLUNT_STRENGTH then
		vfx.Debris(material.ChipsKey, info.Position, info.Normal, count(5 * strength, MAX_CHIPS))
	end

	if strength >= CRASH_STRENGTH then
		vfx.Debris(material.Blast.Chunks, info.Position, info.Normal, count(3 * strength, MAX_CHUNKS))
		crash(material.Blast.Crash, info.Position, strength)
	end
end

function kinds.foot(material, info, strength, wet)
	if not material.Loose or wet then return end

	emitters.Burst(
		"loose_dust",
		info.Position,
		info.Normal,
		count(STEP_PUFFS * material.Loose * strength, MAX_DUST),
		material.DustInputs
	)
end

function kinds.land(material, info, strength, wet)
	if not wet and (material.Loose or material.Skirt) then
		raise_dust(material, info, strength, material.Loose or FIRM)
	end

	if material.Clods and strength >= CLOD_STRENGTH then
		vfx.Debris(
			material.ChipsKey,
			info.Position,
			get_along(info.Normal, info.Force),
			count(LAND_CLODS * strength, MAX_CHIPS)
		)
	end
end

function kinds.skid(material, info, strength, wet)
	local direction = get_along(info.Normal, info.Force)

	if material.Loose and not wet then
		emitters.Burst(
			"loose_dust",
			info.Position,
			direction,
			count(SKID_PUFFS * material.Loose * strength, MAX_DUST),
			material.DustInputs
		)
	end

	if material.Clods then
		vfx.Debris(material.ChipsKey, info.Position, direction, count(SKID_CLODS * strength, MAX_CHIPS))
	end
end

function kinds.blast(material, info, strength, wet)
	local position, normal = info.Position, info.Normal
	vfx.Debris(material.Blast.Chunks, position, normal, count(9 * strength, MAX_CHUNKS))
	vfx.Debris(material.ChipsKey, position, normal, count(8 * strength, MAX_CHIPS))

	if not wet then
		emitters.Burst(material.Blast.Dust, position, normal, count(55 * strength, MAX_DUST))
	end

	crack(material.Blast.Crack, position, normal, strength)
	crash(material.Blast.Crash, position, strength)
end

function impact_debris.Show(info)
	local show = kinds[info.Kind]

	if not show then return end

	local material = impact_debris.GetMaterial(info.Surface)

	if info.Kind == "blast" and not (material and material.Blast) then
		material = MATERIALS.stone
	end

	if
		not material or
		(
			render3d.GetCamera():GetPosition() - info.Position
		):GetLength() > MAX_DISTANCE
	then
		return
	end

	local depth = splashes.GetDepth(info.Position)

	if depth >= COVERED_DEPTH then return end

	show(material, info, info.Strength * (1 - depth / COVERED_DEPTH), depth > WET_DEPTH)
end

return impact_debris
