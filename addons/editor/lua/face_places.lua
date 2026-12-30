-- what the targets of drag_tool.lua have in common that are about a face: what of an entity a ray hits, and where its eyes are
local Vec3 = import("goluwa/structs/vec3.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local face_places = {}
local REACH = 100

function face_places.IsPartOf(entity, owner)
	while entity:IsValid() do
		if entity == owner then return true end

		entity = entity:GetParent()
	end

	return false
end

function face_places.IsEye(hit)
	local material = hit.primitive.material
	return material ~= nil and material.eye_config ~= nil
end

-- the first thing a ray hits on an entity that get returns something for, which is what this returns after the hit. An eye is always one, with true
function face_places.Find(owner, ray, get)
	for _, hit in ipairs(raycast.Cast(ray.origin, ray.direction, REACH, face_places.IsPartOf, owner)) do
		if face_places.IsEye(hit) then return hit, nil, true end

		local found = hit.corners and get(hit)

		if found then return hit, found, false end
	end
end

-- the middle of each eye in the world
function face_places.GetEyes(owner)
	local rig = owner.animator and owner.animator:GetRig()
	local out = {}

	if not rig then return out end

	local world = owner.transform:GetWorldMatrix()

	for i, eye in ipairs(rig.skeleton.Eyes or {}) do
		local o = rig.bone_indices[eye.name] * 12
		out[i] = Vec3(
			world:TransformVectorUnpacked(rig.world[o + 3], rig.world[o + 7], rig.world[o + 11])
		)
	end

	return out
end

-- the middle of the face, or where the entity is
function face_places.GetFocus(owner)
	local eyes = face_places.GetEyes(owner)

	if not eyes[1] then return owner.transform:GetWorldPosition() end

	local at = Vec3()

	for _, eye in ipairs(eyes) do
		at = at + eye / #eyes
	end

	return at
end

-- how far a place is from the plane between the eyes
function face_places.GetSideways(owner, position)
	local eyes = face_places.GetEyes(owner)

	if not eyes[2] then return math.huge end

	return math.abs((position - (eyes[1] + eyes[2]) / 2):Dot((eyes[2] - eyes[1]):GetNormalized()))
end

-- a way in the model in millimeters, in the world
function face_places.GetWay(owner, way)
	local world = owner.transform:GetWorldMatrix()
	local ox, oy, oz = world:TransformVectorUnpacked(0, 0, 0)
	local x, y, z = world:TransformVectorUnpacked(way[1] / 1000, way[2] / 1000, way[3] / 1000)
	return Vec3(x - ox, y - oy, z - oz)
end

-- where somebody pulls in the model and the way it is seen: to, along
function face_places.ToModel(owner, goal, origin)
	local inverse = owner.transform:GetWorldMatrixInverse()
	local to = Vec3(inverse:TransformVectorUnpacked(goal.x, goal.y, goal.z))
	local from = Vec3(inverse:TransformVectorUnpacked(origin.x, origin.y, origin.z))
	return to, (to - from):GetNormalized()
end

return face_places
