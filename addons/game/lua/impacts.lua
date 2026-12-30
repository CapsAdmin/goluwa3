local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local physics = import("goluwa/physics.lua")
local system = import("goluwa/system.lua")
local HeightmapSource = import("goluwa/terrain/heightmap_source.lua")
local foot_surfaces = import("lua/foot_surfaces.lua")
local impacts = {}
-- the energy an impact of strength 1 has: a pistol round's, or that of a crate of 20 kg at 7 m/s
local STRENGTH_ENERGY = 500
-- kilograms that come down with a foot of a character of scale 1
local FOOT_MASS = 8

-- how hard something strikes, by the size of what its energy breaks: a walking step is about 0.25, a body that falls
-- five metres 2
function impacts.GetStrength(mass, speed)
	return (0.5 * mass * speed * speed / STRENGTH_ENERGY) ^ (1 / 3)
end

function impacts.GetEnergy(strength)
	return strength ^ 3 * STRENGTH_ENERGY
end

function impacts.GetSurface(hit)
	local terrain_data = hit.entity.terrain_data

	if terrain_data then
		return HeightmapSource.SampleSurface(terrain_data, hit.position.x, hit.position.z) or
			"default"
	end

	local material = physics.GetHitMaterial(hit)

	if material then return material:GetSurfaceType(), material end

	return hit.entity.rigid_body.SurfaceType or
		hit.entity.ragdoll_part and
		"flesh" or
		"default"
end

-- Kind is what strikes: "foot", "bullet" and "strike" (weapon_effects.lua), "blast", "blade" (cutting water), "land" and "skid"
-- (a character on its feet) or
-- "blunt", which is any body
function impacts.Fire(kind, entity, part, hit, speed, mass, size, other_hit)
	local surface, material = impacts.GetSurface(hit)
	event.Call(
		"Impact",
		{
			Kind = kind,
			Strength = impacts.GetStrength(mass, speed),
			Entity = entity,
			Part = part,
			Surface = surface,
			OtherSurface = other_hit and (impacts.GetSurface(other_hit)),
			Material = material,
			Other = hit.entity,
			Position = hit.position,
			Normal = hit.normal,
			Speed = speed,
			Mass = mass,
			Size = size,
		}
	)
end

function impacts.FireFootstep(character, part, hit, speed)
	local ragdoll = character.ragdoll

	if ragdoll and ragdoll:HasLimp() then return end

	local mass = FOOT_MASS * character.transform:GetScale().y ^ 3
	impacts.Fire("foot", character, part, hit, speed, mass)
	local foot_surface = foot_surfaces.Get(character)[part]

	if foot_surface then
		event.Call(
			"Impact",
			{
				Kind = "blunt",
				Strength = impacts.GetStrength(mass, speed),
				Entity = hit.entity,
				Other = character,
				Surface = foot_surface,
				OtherSurface = impacts.GetSurface(hit),
				Position = hit.position,
				Normal = hit.normal,
				Speed = speed,
				Mass = character.rigid_body:GetMass(),
			}
		)
	end
end

do
	-- what a character is, as its ragdoll is
	local BODY = "flesh"

	-- a foot (part) that slides over what it hit, for as long as this is called every frame. Half of the character is on it.
	-- Both sides of it are heard, the ground and the character
	function impacts.FireFootSlide(character, part, hit, position, speed)
		local body = character.rigid_body

		if not body then return end

		local surface, material = impacts.GetSurface(hit)
		local foot_surface = foot_surfaces.Get(character)[part] or BODY
		local mass = body:GetMass() * 0.5
		event.Call(
			"Contact",
			{
				Entity = character,
				Character = character,
				Foot = part,
				Other = hit.entity,
				Surface = surface,
				OtherSurface = foot_surface,
				Material = material,
				Position = position,
				Normal = hit.normal,
				Slip = speed,
				Roll = 0,
				Rolling = false,
				Mass = mass,
			}
		)
		event.Call(
			"Contact",
			{
				Entity = hit.entity,
				Character = character,
				Foot = part,
				Other = character,
				Surface = foot_surface,
				OtherSurface = surface,
				Position = position,
				Normal = hit.normal * -1,
				Slip = speed,
				Roll = 0,
				Rolling = false,
				Mass = mass,
			}
		)
	end
end

do
	local UP = Vec3(0, 1, 0)
	local LIFT = 0.3
	local REACH = 1
	local TRACE_OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}

	local function is_ground(entity)
		return not entity.character_movement and not entity.ragdoll_part
	end

	-- answers when the physics thread is not busy, so an impact can be a frame or two late instead of making the frame wait
	local function trace_ground(character, position, callback, normal, filter)
		normal = normal or UP
		physics.RayCastThen(
			callback,
			position + normal * LIFT,
			normal * -1,
			REACH,
			character,
			filter or is_ground,
			TRACE_OPTIONS
		)
	end

	local function fire_ground(kind, character, hit, speed, velocity)
		local mass = character.rigid_body:GetMass()
		event.Call(
			"Impact",
			{
				Kind = kind,
				Strength = impacts.GetStrength(mass, speed),
				Entity = character,
				Other = hit.entity,
				Surface = impacts.GetSurface(hit),
				Position = hit.position,
				Normal = hit.normal,
				Force = velocity,
				Speed = speed,
				Mass = mass,
			}
		)
	end

	-- a character on its feet that comes down at speed, or whose feet slide along at velocity
	function impacts.FireGround(kind, character, position, speed, velocity)
		trace_ground(character, position, function(hit)
			if not hit or not hit.entity:IsValid() or not character:IsValid() then
				return
			end

			fire_ground(kind, character, hit, speed, velocity)
		end)
	end

	-- a character that lands on a wall, or on somebody else, with both feet and jumps off it
	function impacts.FireBounce(character, position, normal, speed, velocity)
		if not character.rigid_body then return end

		local function is_surface(entity)
			local part = entity.ragdoll_part
			return not (part and part.Character == character)
		end

		trace_ground(
			character,
			position,
			function(hit)
				if not hit or not hit.entity:IsValid() or not character:IsValid() then
					return
				end

				fire_ground("land", character, hit, speed, velocity)
				impacts.FireFootstep(character, "foot_r", hit, speed)
				impacts.FireFootstep(character, "foot_l", hit, speed)
			end,
			normal,
			is_surface
		)
	end

	-- a blow of a character that breaks the ground at position, seen by whoever calls it
	function impacts.FireBlast(character, position, strength)
		trace_ground(character, position, function(hit)
			if hit and not hit.entity:IsValid() then hit = nil end

			event.Call(
				"Impact",
				{
					Kind = "blast",
					Strength = strength,
					Entity = character,
					Other = hit and hit.entity or NULL,
					Surface = hit and impacts.GetSurface(hit) or "default",
					Position = position,
					Normal = hit and hit.normal or UP,
				}
			)
		end)
	end
end

do
	-- the physics state sends the surface it found under a static or kinematic side; a dynamic side, or a surface it missed, sounds as the entity itself
	local function stand_in_hit(entity, position, direction)
		return {entity = entity, position = position, normal = direction * -1}
	end

	local function fire_side(entity, hit, other_hit, speed, mass, size)
		local part = entity.ragdoll_part

		if part then
			impacts.Fire("blunt", part.Character, part.Group, hit, speed, mass, size, other_hit)
		else
			impacts.Fire("blunt", entity, nil, hit, speed, mass, size, other_hit)
		end
	end

	local function get_body_size(entity)
		local body = entity.rigid_body

		if not body or not body:IsDynamic() then return end

		local half = body:GetHalfExtents()
		return 2 * (half.x * half.y * half.z) ^ (1 / 3)
	end

	local function get_sounding_size(sounding, other)
		return get_body_size(sounding) or get_body_size(other)
	end

	local function get_reduced_mass(body_a, body_b)
		local mass_a = body_a and body_a:IsDynamic() and body_a:GetMass() or math.huge
		local mass_b = body_b and body_b:IsDynamic() and body_b:GetMass() or math.huge

		if mass_a == math.huge then return mass_b end

		if mass_b == math.huge then return mass_a end

		return mass_a * mass_b / (mass_a + mass_b)
	end

	local function is_ignored(entity_a, entity_b)
		if entity_a.character_movement or entity_b.character_movement then
			return true
		end

		local part_a, part_b = entity_a.ragdoll_part, entity_b.ragdoll_part
		return part_a and part_b and part_a.Character == part_b.Character
	end

	function impacts.FirePhysics(impact)
		local entity_a, entity_b = impact.entity_a, impact.entity_b

		if is_ignored(entity_a, entity_b) then return end

		local mass = get_reduced_mass(impact.body_a, impact.body_b)

		-- the physics thread reports an impact a frame late, what struck may have been removed since. With nothing left that
		-- can move the mass is infinite, and so would be how hard and how loud it strikes
		if mass == math.huge then return end

		local normal = impact.normal
		local hit_a = impact.hit_a or stand_in_hit(entity_a, impact.position, normal * -1)
		local hit_b = impact.hit_b or stand_in_hit(entity_b, impact.position, normal)
		fire_side(entity_b, hit_a, hit_b, impact.speed, mass, get_sounding_size(entity_a, entity_b))
		fire_side(
			entity_a,
			hit_b,
			hit_a,
			impact.speed,
			mass,
			get_sounding_size(entity_b, entity_a)
		)
	end

	local SURFACE_REFRESH = 0.25
	local surfaces = table.weak("k")

	local function fire_contact(
		entity,
		other,
		surface,
		other_surface,
		material,
		contact,
		normal,
		rolling,
		mass,
		size
	)
		local part = entity.ragdoll_part
		event.Call(
			"Contact",
			{
				Entity = part and part.Character or entity,
				Part = part and part.Group,
				Other = other,
				Surface = surface,
				OtherSurface = other_surface,
				Material = material,
				Position = contact.position,
				Normal = normal,
				Slip = contact.slip,
				Roll = contact.roll,
				Rolling = rolling,
				Mass = mass,
				Size = size,
			}
		)
	end

	function impacts.FireContact(contact)
		local entity_a, entity_b = contact.entity_a, contact.entity_b

		if is_ignored(entity_a, entity_b) then return end

		local row = surfaces[entity_a]

		if not row then
			row = table.weak("k")
			surfaces[entity_a] = row
		end

		local now = system.GetElapsedTime()
		local cached = row[entity_b]

		if not cached or now - cached.time > SURFACE_REFRESH then
			local normal = contact.normal
			cached = cached or {}
			cached.time = now
			cached.surface_a, cached.material_a = impacts.GetSurface(contact.hit_a or stand_in_hit(entity_a, contact.position, normal * -1))
			cached.surface_b, cached.material_b = impacts.GetSurface(contact.hit_b or stand_in_hit(entity_b, contact.position, normal))
			row[entity_b] = cached
		end

		local mass = get_reduced_mass(contact.body_a, contact.body_b)
		fire_contact(
			entity_b,
			entity_a,
			cached.surface_a,
			cached.surface_b,
			cached.material_a,
			contact,
			contact.normal,
			contact.roller == contact.body_b,
			mass,
			get_sounding_size(entity_a, entity_b)
		)
		fire_contact(
			entity_a,
			entity_b,
			cached.surface_b,
			cached.surface_a,
			cached.material_b,
			contact,
			contact.normal * -1,
			contact.roller == contact.body_a,
			mass,
			get_sounding_size(entity_b, entity_a)
		)
	end
end

return impacts
