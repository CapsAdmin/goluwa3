-- for drag_tool.lua: drags the body of a dressed_body to change its shape, the same way as shape_target.lua does it with a face and in the same `shape`
-- of its build. The head is held still, so it works below the head of another model too. A place is taken through the clothes that are over it,
-- and they go along (live_face.lua). Right click: what is there is as it was without anything dragged
local shape_target = import("lua/body/shape_target.lua")
local garment_target = import("lua/body/garment_target.lua")
local face_places = import("lua/face_places.lua")
local body_target = {}
local Target = setmetatable(
	{Name = "body", Property = "Build", Radius = 0.8, is_body = true},
	{__index = shape_target.Target}
)
Target.__index = Target
-- how far off what is seen the skin can be below clothes, in meters of a person
local BEFORE, BEHIND = 0.03, 0.08

function body_target.New(dressed)
	return setmetatable({component = dressed}, Target)
end

function Target:IsValid()
	return self.component:IsValid() and
		self.component.Owner:IsValid() and
		self.component.look ~= nil
end

Target.GetFocus = garment_target.Target.GetFocus

-- that of the model with the body and the clothes that are seen
function Target:GetRig()
	return self.component:GetBodyRig()
end

function Target:FindHit(ray)
	local dressed = self.component
	local rig = self:GetRig()

	if not rig then return end

	local hit, kind = face_places.Find(dressed.Owner, ray, function(hit)
		if hit.poly.SkinRig == rig then
			local material = hit.primitive.material

			-- a face is dragged on its own
			if material and material.Name == "body/head_skin" then return "head" end

			return "body"
		end

		-- what is behind the head of another model is not what was meant
		return hit.poly.SkinRig and "head" or nil
	end)

	if kind == "body" then return hit, false end
end

function Target:FindPlace(person, x, y, z, vx, vy, vz)
	local found = person:Cast(x - vx * BEFORE, y - vy * BEFORE, z - vz * BEFORE, vx, vy, vz)

	-- at the edge of what is wide it goes past the skin, or on to another part of the body
	if not found or found.is_eye or found.distance > BEFORE + BEHIND then
		local nearest, point = math.huge, 0

		for i = 0, person.model.skin_count - 1 do
			local o = i * 3
			local far = (
					person.points[o] - x
				) ^ 2 + (
					person.points[o + 1] - y
				) ^ 2 + (
					person.points[o + 2] - z
				) ^ 2

			if far < nearest then nearest, point = far, i end
		end

		if nearest > BEHIND * BEHIND then return end

		found = {corners = {point}, shares = {1}}
	end

	local _, height = person:GetPosition(found.corners, found.shares)
	return height < person:GetNeck() and found or nil
end

return body_target
