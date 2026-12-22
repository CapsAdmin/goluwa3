-- moves and turns one bone of the selected entity's bone_pose with the gizmo. The bone is named from the
-- property panel (an entry's button, or adding an entry), the gizmo sits on it until another entity is selected
-- or the bone is let go of, and a drag edits the bone's entry in the component's Bones list, adding it when
-- the bone has none
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Ang3 = import("goluwa/structs/ang3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local event = import("goluwa/event.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local editor_history = import("lua/editor_history.lua")
local bone_editor = {}
local active
local drag
local DRAW_ID = "editor_bone_edit"

local function is_valid()
	return active and
		active.component:IsValid() and
		active.component.Owner:IsValid() and
		active.component.Owner.animator and
		active.component.Owner.transform
end

-- the bone in the world, nil before the model is posed
local function get_bone_world(component, name)
	local owner = component.Owner
	local bone = owner.animator:GetBoneMatrix(name)

	if not bone then return nil end

	return bone:GetMultiplied(owner.transform:GetWorldMatrix())
end

local function get_origin(matrix)
	local x, y, z = matrix:GetTranslation()
	return Vec3(x, y, z)
end

-- where a point of the bone's own space is in the world
local function get_point(matrix, x, y, z)
	return get_origin(Matrix44():SetTranslation(x, y, z):GetMultiplied(matrix))
end

-- the bone in the world as it is without its entry's move and turn: the space the entry's position and angles
-- are in
local function get_rest_world(component, name)
	local bones = component:GetBones()
	local rest = {}

	for i, entry in ipairs(bones) do
		if entry.Bone == name then
			entry = table.shallow_copy(entry)
			entry.Position, entry.Angles = nil, nil
		end

		rest[i] = entry
	end

	component:SetBones(rest)
	local matrix = get_bone_world(component, name)
	component:SetBones(bones)
	return matrix
end

function bone_editor.GetActive()
	if not is_valid() then return nil end

	return active.component, active.bone
end

function bone_editor.Clear()
	active, drag = nil, nil
	debug_draw.Remove(DRAW_ID)
	debug_draw.Remove(DRAW_ID .. "_name")
end

-- puts the gizmo on a bone of a bone_pose. toggle lets go of it when it is the bone the gizmo is on already
function bone_editor.SetActive(component, bone, toggle)
	if toggle and active and active.component == component and active.bone == bone then
		return bone_editor.Clear()
	end

	bone_editor.Clear()

	if component and bone and bone ~= "" then
		active = {component = component, bone = bone}
	end
end

local target = {move = {x = true, y = true, z = true}, rotate = true}

function target.BeginDrag()
	if not is_valid() then return false end

	local component, name = active.component, active.bone
	local rest = get_rest_world(component, name)

	if not rest then return false end

	local origin = get_origin(rest)
	local angles = component:GetBoneAngles(name)
	drag = {
		bones = component:GetBones(),
		position = component:GetBonePosition(name),
		rotation = Quat():SetAngles(Ang3(math.rad(angles.x), math.rad(angles.y), math.rad(angles.z))),
		rest_rotation = rest:GetRotation(),
		-- the world vectors a step of one along each of the bone's own axes is
		axes = {
			get_point(rest, 1, 0, 0) - origin,
			get_point(rest, 0, 1, 0) - origin,
			get_point(rest, 0, 0, 1) - origin,
		},
	}
end

function target.Move(delta)
	if not (drag and is_valid()) then return end

	local moved = {}

	for i, axis in ipairs(drag.axes) do
		moved[i] = delta:GetDot(axis) / math.max(axis:GetDot(axis), 1e-12)
	end

	active.component:SetBonePosition(active.bone, drag.position + Vec3(moved[1], moved[2], moved[3]))
end

function target.Rotate(rotation)
	if not (drag and is_valid()) then return end

	-- the turn is in the world, the entry's angles in the bone's own space
	local turned = drag.rest_rotation:GetConjugated() * rotation * drag.rest_rotation * drag.rotation
	local angles = turned:GetAngles()
	active.component:SetBoneAngles(active.bone, Vec3(math.deg(angles.x), math.deg(angles.y), math.deg(angles.z)))
end

function target.EndDrag()
	if drag and is_valid() then
		editor_history.RecordProperty(active.component, {var_name = "Bones"}, drag.bones, active.component:GetBones())
	end

	drag = nil
end

-- the bone as a target for the gizmo of the entity, nil when the gizmo is not on a bone of that entity
function bone_editor.GetGizmoTarget(entity)
	if not active then return nil end

	if not is_valid() or active.component.Owner ~= entity then
		bone_editor.Clear()
		return nil
	end

	local world = get_bone_world(active.component, active.bone)

	if not world then return nil end

	local origin = get_origin(world)
	target.center = origin
	target.axes = {
		x = (get_point(world, 1, 0, 0) - origin):GetNormalized(),
		y = (get_point(world, 0, 1, 0) - origin):GetNormalized(),
		z = (get_point(world, 0, 0, 1) - origin):GetNormalized(),
	}
	return target
end

-- the bone the gizmo is on is marked and named
event.AddListener("Update", "editor_bone_edit", function()
	if not active then return end

	if not is_valid() then return bone_editor.Clear() end

	local world = get_bone_world(active.component, active.bone)

	if not world then return end

	local origin = get_origin(world)
	debug_draw.DrawSphere{
		id = DRAW_ID,
		position = origin,
		radius = (origin - render3d.GetCamera():GetPosition()):GetLength() * 0.008,
		color = {1.0, 0.8, 0.3, 0.9},
		ignore_z = true,
		time = 0.25,
	}
	debug_draw.DrawText{
		id = DRAW_ID .. "_name",
		position = origin,
		text = active.bone,
		offset = import("goluwa/structs/vec2.lua")(16, -8),
		time = 0.25,
	}
end)

return bone_editor
