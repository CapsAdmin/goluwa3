local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
-- a globe that leaves a yellow trail and sends whoever uses it somewhere else: a random spot with ground under it
-- within TeleportRange. Its glow and sparkles are a fishing_glint next to it
local META = objects.CreateTemplate("fishing_cosmogram")
META:StartStorable()
META:GetSet("TeleportRange", fishing.Units(16000))
META:GetSet("TeleportTries", 30)
META:EndStorable()
local UP = Vec3(0, 1, 0)
local TELEPORT_SOUND = "ambient/machines/teleport4.wav"

local function visual_enabled()
	return RENDER_3D and import("goluwa/render/render.lua").IsInitialized()
end

local GROUND_QUERY = {IgnoreRigidBodies = false}

local function is_ground(_, body)
	return not body or body:IsStatic()
end

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self:AddGlobalEvent("Update")
end

function META:ChooseDestination()
	local origin = self.Owner.transform:GetWorldPosition()
	local range = self.TeleportRange

	for _ = 1, self.TeleportTries do
		local start = origin + Vec3(math.randomf(-1, 1) * range, range, math.randomf(-1, 1) * range)
		local hit = physics.RayCast(start, -UP, range * 2, nil, is_ground, GROUND_QUERY)

		if hit and not fishing.GetWaterDepth(hit.position + UP * 0.1) then
			return hit.position
		end
	end
end

function META:OnUsed(user)
	if not network.HasAuthority() then return true end

	local destination = self:ChooseDestination()

	if destination then
		sounds.Emit(self.Owner, TELEPORT_SOUND, 100, 1)
		user.character_movement:TeleportTo(destination)
		sounds.Emit(user, TELEPORT_SOUND, 100, 1)
	end

	return true
end

function META:OnUpdate()
	if not visual_enabled() then return end

	if not self.trail then
		local vfx = import("goluwa/render3d/vfx/vfx.lua")
		self.trail = vfx.AcquireGpuTrail{
			Color = Color(1, 1, 0, 1),
			Strength = 1,
			Points = 32,
			Radius = fishing.Units(8),
			Texture = vfx.GetTexture("trail"),
			Drift = 0,
		}
	end

	local position = self.Owner.transform:GetWorldPosition()
	self.trail:ShiftXYZ(position.x, position.y, position.z)
end

function META:OnRemove()
	if self.trail then self.trail:Release() end
end

return META:Register()
