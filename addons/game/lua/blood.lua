local Entity = import("goluwa/entities/entity.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local runtime_decals = import("goluwa/render3d/surfaces/runtime_decals.lua")
local impact_decals = import("lua/impact_decals.lua")
local blood = {}
local DROPS = 10
local SPLAT_LIFE = 60
local MAX_SPLATS = 192
local splats = {}
local cursor = 0
local emitter

local function moves(entity)
	while entity and entity:IsValid() do
		local body = entity.rigid_body

		if entity.character_pose or entity.ragdoll_part or (body and not body:IsStatic()) then
			return true
		end

		entity = entity:GetParent()
	end

	return false
end

local function splat(position, normal, hit)
	-- drops start inside whoever bled, and a mark does not bend with a body
	if moves(hit.entity) then return false end

	local material, size = impact_decals.Get("blood")
	size = math.min(size, 0.5) * math.randomf(0.25, 0.6)
	cursor = cursor % MAX_SPLATS + 1

	if splats[cursor] then runtime_decals.Remove(splats[cursor]) end

	splats[cursor] = runtime_decals.Add{
		Position = position,
		Normal = normal,
		Material = material,
		Size = Vec2(size, size),
		Depth = 0.05,
		Angle = math.randomf(0, math.pi * 2),
		Lifetime = SPLAT_LIFE,
		Fade = 5,
	}
	return true
end

local function get_emitter()
	if emitter and emitter:IsValid() then return emitter.particle_emitter_cpu end

	impact_decals.Get("blood")
	emitter = Entity.New{Name = "blood_drops", Parent = Entity.World, Transient = true}
	emitter:AddComponent("transform")
	local drops = emitter:AddComponent("particle_emitter_cpu")
	drops:SetRate(0)
	drops:SetMaxParticles(256)
	drops:SetShape("sphere")
	drops:SetShapeSize(Vec3(0.05, 0.05, 0.05))
	drops:SetSpread(35)
	drops:SetSpeed({1, 4})
	drops:SetLifetime({1, 2})
	drops:SetGravityScale(1)
	drops:SetDrag(0.2)
	drops:SetMesh("sphere")
	drops:SetSize(0.025)
	drops:SetMaterial(
		Material.New{
			Color = Color(0.12, 0.002, 0.002, 1),
			Roughness = 0.25,
			Metallic = 0,
			DoubleSided = true,
		}
	)
	drops:SetCollision("rays")
	drops:SetOnHit("bounce")
	drops.OnImpact = splat
	return drops
end

-- drops thrown along direction, which leave a splat where they first land on something still
function blood.Burst(position, direction, count)
	get_emitter():BurstAt(count or DROPS, position, direction)
end

function blood.CountSplats()
	return #splats
end

function blood.Clear()
	for i = #splats, 1, -1 do
		runtime_decals.Remove(splats[i])
		splats[i] = nil
	end

	cursor = 0
end

return blood
