local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local system = import("goluwa/system.lua")
local event = import("goluwa/event.lua")
local use = import("goluwa/entities/use.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local character_scale = import("lua/character_scale.lua")
local spatial = import("goluwa/entities/spatial.lua")
local META = objects.CreateTemplate("usable")
-- found by where it is through goluwa/entities/spatial.lua
META.SpatialIndexed = true
META:StartStorable()
META:GetSet("Prompt", "use")
META:IsSet("Enabled", true)
META:EndStorable()
META.last_use = -math.huge

function META:OnUse(user, hit)
	if not self.Enabled then return end

	self.last_use = system.GetElapsedTime()
	return self.Owner:CallLocalEvent("OnUsed", user, hit) == true
end

local function is_usable(usable)
	return usable.Enabled and usable.Owner:CallLocalEvent("OnCanUse") ~= false
end

local function find_usable(entity)
	local current = entity

	while current:IsValid() do
		local usable = current.usable

		if usable and is_usable(usable) then return usable end

		current = current:GetParent()
	end
end

do
	local MIN_ALIGNMENT = 0.5
	local DISTANCE_WEIGHT = 0.25
	local FALLBACK_DISTANCE_MULT = 1.5
	local fallback_hit = {entity = NULL, point = Vec3(), distance = 0}

	event.AddListener("UseReachScale", "usable", function(user)
		return character_scale.Get(user)
	end)

	event.AddListener("FindUseFallback", "usable", function(user, origin, direction, hit)
		if hit and find_usable(hit.entity) then return end

		local max_distance = use.GetMaxDistance(user) * FALLBACK_DISTANCE_MULT
		local best, best_score, best_distance, best_x, best_y, best_z
		local usables, count = spatial.Gather("usable", origin.x, origin.z, max_distance)

		for i = 1, count, 4 do
			local usable = usables[i]
			local owner = usable.Owner

			if is_usable(usable) and owner ~= user and not owner:ContainsParent(user) then
				local x, y, z = usables[i + 1] - origin.x, usables[i + 2] - origin.y, usables[i + 3] - origin.z
				local distance = math.sqrt(x * x + y * y + z * z)

				if distance > 0 and distance <= max_distance then
					local alignment = (x * direction.x + y * direction.y + z * direction.z) / distance

					if alignment >= MIN_ALIGNMENT then
						local score = (1 - alignment) + distance / max_distance * DISTANCE_WEIGHT

						if not best_score or score < best_score then
							best, best_score, best_distance = usable, score, distance
							best_x, best_y, best_z = x, y, z
						end
					end
				end
			end
		end

		if not best then return end

		fallback_hit.entity = best.Owner
		fallback_hit.point:Set(origin.x + best_x, origin.y + best_y, origin.z + best_z)
		fallback_hit.distance = best_distance
		return fallback_hit
	end)
end

-- what the use prompt shows, asked every frame; what is looked at follows the plain trace, before the aim forgiving fallback
function META.Find(user)
	local movement = user.character_movement
	local command = movement:GetCommand()
	local origin = user.transform:GetPosition() + movement:GetViewOffset()
	local direction = command.aim:GetForward()
	local hit = use.TraceAsync(user, origin, direction)
	use.Aim(user, origin, direction, hit, usercmd.HasButton(command, usercmd.BUTTON.USE))
	hit = event.Call("FindUseFallback", user, origin, direction, hit) or hit

	if not hit then return end

	local usable = find_usable(hit.entity)

	if usable then return usable, hit end
end

return META:Register()
