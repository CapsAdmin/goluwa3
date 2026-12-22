local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Quat = import("goluwa/structs/quat.lua")
-- what is done to an entity and all that is under it in one go. Each takes set(object, name, value) to change a
-- property with, so that whoever calls can record what is changed
local tools = {}
local AXES = {x = true, y = true, z = true}

local function default_set(object, name, value)
	objects.SetProperty(object, name, value)
end

-- the entity and those under it that have to be changed themselves for the change to reach them: one that takes
-- its parent's scale is sized and mirrored along with its parent, one that does not is on its own
local function each_own_frame(entity, visit)
	visit(entity)

	local function walk(parent)
		for _, child in ipairs(parent:GetChildren()) do
			if child.transform and not child.transform:GetInheritScale() then
				visit(child)
			end

			walk(child)
		end
	end

	walk(entity)
end

local function each(entity, visit)
	visit(entity)

	for _, child in ipairs(entity:GetChildren()) do
		each(child, visit)
	end
end

-- makes the entity and all under it larger or smaller by a factor, with how far they are from what they are on
function tools.Scale(entity, factor, set)
	set = set or default_set

	each_own_frame(entity, function(target)
		local transform = target.transform

		if not transform then return end

		set(transform, "Position", transform:GetPosition() * factor)
		set(transform, "Size", transform:GetSize() * factor)
	end)
end

-- puts the entity and all under it on the other side of what it is on, along one of its axes, as in a mirror:
-- where it is, how it is turned and its shape. What is under it is in its frame, which keeps the mirror also
-- where its scale is left out, so the entity itself is all there is to change
function tools.Mirror(entity, axis, set)
	assert(AXES[axis], "the axis to mirror along is x, y or z")
	set = set or default_set
	local transform = entity.transform

	if not transform then return end

	local position = transform:GetPosition():Copy()
	position[axis] = -position[axis]
	local scale = transform:GetScale():Copy()
	scale[axis] = -scale[axis]
	-- a turn seen in a mirror is the same turn the other way around the mirrored axis
	local q = transform:GetRotation()
	local rotation = Quat(-q.x, -q.y, -q.z, q.w)
	rotation[axis] = -rotation[axis]
	set(transform, "Position", position)
	set(transform, "Rotation", rotation)
	set(transform, "Scale", scale)

	-- what is mirrored has its triangles facing the other way
	each(entity, function(target)
		local visual = target.visual

		if visual then set(visual, "FlipWinding", not visual:GetFlipWinding()) end
	end)
end

local function round(value, decimals)
	local scale = 10 ^ decimals
	local rounded = math.floor(value * scale + 0.5) / scale

	-- a small number that is not nothing stays what it is
	if rounded == 0 and value ~= 0 then return value end

	return rounded
end

local function round_value(value, info, decimals)
	if info.type == "number" then
		return round(value, decimals)
	elseif info.type == "vec3" then
		return Vec3(round(value.x, decimals), round(value.y, decimals), round(value.z, decimals))
	elseif info.type == "vec2" then
		return Vec2(round(value.x, decimals), round(value.y, decimals))
	elseif info.type == "quat" then
		-- by its angles, in hundredths of a degree
		local angles = value:GetAngles()
		angles.x = math.rad(round(math.deg(angles.x), 2))
		angles.y = math.rad(round(math.deg(angles.y), 2))
		angles.z = math.rad(round(math.deg(angles.z), 2))
		return Quat():SetAngles(angles)
	end
end

local function differs(a, b, info)
	if info.type == "number" then return a ~= b end

	if a.x ~= b.x or a.y ~= b.y then return true end

	if info.type == "vec2" then return false end

	return a.z ~= b.z or (info.type == "quat" and a.w ~= b.w)
end

-- rounds the numbers of the entity and all under it, the ones that are saved: to thousandths, a turn to
-- hundredths of a degree. Returns how many were changed
function tools.RoundNumbers(entity, set, decimals)
	set = set or default_set
	decimals = decimals or 3
	local count = 0

	each(entity, function(target)
		for _, component in pairs(target.component_map) do
			for _, info in ipairs(objects.GetStorableVariables(getmetatable(component))) do
				local value = not info.Hidden and
					component[info.get_name] and
					component[info.get_name](component)

				if value then
					local rounded = round_value(value, info, decimals)

					if rounded and differs(value, rounded, info) then
						set(component, info.var_name, rounded)
						count = count + 1
					end
				end
			end
		end
	end)

	return count
end

local function is_boned(entity)
	return entity.animator ~= nil and entity.animator.rig ~= nil
end

-- the entity whose bones the given one is about: itself, the nearest one above it that is animated, or the
-- animated one beside it or beside one above it, which is the body of what it is a part of
function tools.FindBoned(entity)
	while entity and entity:IsValid() do
		if is_boned(entity) then return entity end

		for _, child in ipairs(entity:GetChildren()) do
			if is_boned(child) then return child end
		end

		entity = entity:GetParent()
	end
end

-- lists every bone of a model among the bones that are changed, as it is, ready to be moved, turned and sized.
-- Returns how many were added
function tools.PopulateBones(boned, bone_pose, set)
	set = set or default_set
	local bones = {}
	local listed = {}

	for i, entry in ipairs(bone_pose:GetBones()) do
		bones[i] = entry

		if entry.Bone then listed[entry.Bone] = true end
	end

	local count = 0

	for _, name in ipairs(boned.animator.rig:GetBoneNames()) do
		if not listed[name] then
			bones[#bones + 1] = {Bone = name}
			count = count + 1
		end
	end

	if count > 0 then set(bone_pose, "Bones", bones) end

	return count
end

return tools
