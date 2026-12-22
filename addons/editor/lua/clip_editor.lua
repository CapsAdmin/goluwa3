-- moves and turns one clip plane of the selected entity's model with the gizmo. The plane is named from the
-- property panel (a button on the plane's entry in ClipPlanes), is drawn as a square with a line to the side
-- that is kept, and a drag moves it along its normal or turns it about where the gizmo sits, cutting the model
-- as it goes
local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local event = import("goluwa/event.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local editor_history = import("lua/editor_history.lua")
local clip_editor = {}
local active
local drag
local DRAW_ID = "editor_clip_edit"
local LINES = 7

local function is_valid()
	return active and
		active.component:IsValid() and
		active.component.Owner:IsValid() and
		active.component.Owner.transform and
		(
			active.component:GetClipPlanes() or
			{}
		)[active.index] ~= nil
end

local function get_rig(component)
	local animator = component.Owner.animator
	return animator and animator.rig
end

-- the bone a plane is held against, in the model's space: its axes and where it is. Nil without it
local function get_bone_frame(component, plane)
	local rig = get_rig(component)

	if not (rig and rig.skeleton:GetBoneIndex(plane.Bone)) then return nil end

	local w = rig:GetBone(plane.Bone)
	return {
		x = Vec3(w.m00, w.m01, w.m02):GetNormalized(),
		y = Vec3(w.m10, w.m11, w.m12):GetNormalized(),
		z = Vec3(w.m20, w.m21, w.m22):GetNormalized(),
		origin = Vec3(w.m30, w.m31, w.m32),
		scale = plane.Scale and
			Vec3(plane.Scale[1], plane.Scale[2], plane.Scale[3]) or
			Vec3(1, 1, 1),
	}
end

-- the plane in the model's space as a normal and a distance (normal . point >= distance is kept), as
-- Visual:ResolveClipPlanes has it
local function to_model(component, plane)
	if not plane.Bone then return Vec3(plane[1], plane[2], plane[3]), plane[4] end

	local frame = get_bone_frame(component, plane)

	if not frame then return nil end

	local sized = (frame.x * plane[1] + frame.y * plane[2] + frame.z * plane[3]) * frame.scale
	return sized, plane[4] + sized:GetDot(frame.origin)
end

-- and back: what the plane's entry holds for a plane of the model's space
local function from_model(component, plane, normal, distance)
	local out = table.copy(plane)

	if plane.Bone then
		local frame = get_bone_frame(component, plane)

		if not frame then return nil end

		local own = normal / frame.scale
		local stored = Vec3(frame.x:GetDot(own), frame.y:GetDot(own), frame.z:GetDot(own))
		local length = math.max(stored:GetLength(), 1e-9)
		stored = stored / length
		out[1], out[2], out[3] = stored.x, stored.y, stored.z
		out[4] = (distance - normal:GetDot(frame.origin)) / length
	else
		local length = math.max(normal:GetLength(), 1e-9)
		out[1], out[2], out[3] = normal.x / length, normal.y / length, normal.z / length
		out[4] = distance / length
	end

	return out
end

-- where the model's space is in the world: its origin and the world vectors of a step along each of its axes
local function get_model_frame(component)
	local matrix = component.Owner.transform:GetWorldMatrix()

	local function point(x, y, z)
		local wx, wy, wz = Matrix44():SetTranslation(x, y, z):GetMultiplied(matrix):GetTranslation()
		return Vec3(wx, wy, wz)
	end

	local origin = point(0, 0, 0)
	return {
		origin = origin,
		x = point(1, 0, 0) - origin,
		y = point(0, 1, 0) - origin,
		z = point(0, 0, 1) - origin,
	}
end

-- the point the gizmo sits at for a plane: the middle of the model, put on the plane
local function get_reference(component, frame)
	local ok, aabb = pcall(component.GetWorldAABB, component)

	if
		ok and
		aabb and
		aabb.min_x and
		aabb.min_x <= aabb.max_x and
		math.abs(aabb.min_x) < 1e9
	then
		return Vec3(
			(aabb.min_x + aabb.max_x) / 2,
			(aabb.min_y + aabb.max_y) / 2,
			(aabb.min_z + aabb.max_z) / 2
		),
		Vec3(aabb.max_x - aabb.min_x, aabb.max_y - aabb.min_y, aabb.max_z - aabb.min_z):GetLength() / 2
	end

	return frame.origin, 0.5
end

-- the plane in the world: a unit normal to the side that is kept, a point on it and how big to draw it
function clip_editor.GetWorldPlane(component, index)
	local plane = (component:GetClipPlanes() or {})[index]

	if not plane then return nil end

	local normal, distance = to_model(component, plane)

	if not normal then return nil end

	local frame = get_model_frame(component)
	-- a normal goes to the world by the axes that are dual to the model's: it is not a direction in the model
	local volume = frame.x:GetDot(frame.y:GetCross(frame.z))

	if math.abs(volume) < 1e-12 then return nil end

	local world = (
			frame.y:GetCross(frame.z) * normal.x + frame.z:GetCross(frame.x) * normal.y + frame.x:GetCross(frame.y) * normal.z
		) / volume
	local length = world:GetLength()

	if length < 1e-9 then return nil end

	world = world / length
	local offset = (distance + world:GetDot(frame.origin) * length) / length
	local reference, extent = get_reference(component, frame)
	return world, reference + world * (offset - world:GetDot(reference)), extent
end

-- sets the plane's entry to the plane with that normal through that point of the world. Returns the new list
function clip_editor.SetWorldPlane(component, index, normal, point)
	local planes = table.copy(component:GetClipPlanes() or {})
	local plane = planes[index]

	if not plane then return nil end

	local frame = get_model_frame(component)
	local model_normal = Vec3(frame.x:GetDot(normal), frame.y:GetDot(normal), frame.z:GetDot(normal))
	local stored = from_model(component, plane, model_normal, normal:GetDot(point - frame.origin))

	if not stored then return nil end

	planes[index] = stored
	component:SetClipPlanes(planes)
	return planes
end

local function get_perpendiculars(normal)
	local up = math.abs(normal.y) < 0.9 and Vec3(0, 1, 0) or Vec3(1, 0, 0)
	local x = up:GetCross(normal):GetNormalized()
	return x, normal:GetCross(x):GetNormalized()
end

local function remove_draws()
	for i = 1, LINES do
		debug_draw.Remove(DRAW_ID .. i)
	end
end

function clip_editor.GetActive()
	if not is_valid() then return nil end

	return active.component, active.index
end

function clip_editor.Clear()
	if drag and drag.component:IsValid() then drag.component:ReleaseSkinnedClips() end

	active, drag = nil, nil
	remove_draws()
end

-- puts the gizmo on a clip plane of a visual. toggle lets go of it when it is the one the gizmo is on already
function clip_editor.SetActive(component, index, toggle)
	if toggle and active and active.component == component and active.index == index then
		return clip_editor.Clear()
	end

	clip_editor.Clear()

	if component and index then active = {component = component, index = index} end
end

-- the plane as it is shown: where a drag has it, or where it is
local function get_shown()
	if drag then return drag.normal, drag.point, drag.extent end

	return clip_editor.GetWorldPlane(active.component, active.index)
end

local target = {move = {z = true}, rotate = true}

-- the model is cut by the plane as it is dragged
local function apply_drag()
	clip_editor.SetWorldPlane(active.component, active.index, drag.normal, drag.point)
end

function target.BeginDrag()
	if not is_valid() then return false end

	local normal, point, extent = clip_editor.GetWorldPlane(active.component, active.index)

	if not normal then return false end

	drag = {
		normal = normal,
		point = point,
		extent = extent,
		start_normal = normal,
		start_point = point,
		planes = active.component:GetClipPlanes(),
		component = active.component,
	}
	-- what of the model is skinned is cut when the drag ends, the rest as it goes
	active.component.HoldSkinnedClips = true
end

function target.Move(delta)
	if not drag then return end

	drag.point = drag.start_point + drag.start_normal * delta:GetDot(drag.start_normal)
	apply_drag()
end

function target.Rotate(rotation)
	if not drag then return end

	drag.normal = rotation:VecMul(drag.start_normal):GetNormalized()
	apply_drag()
end

function target.EndDrag()
	local done = drag
	drag = nil

	if done and done.component:IsValid() then done.component:ReleaseSkinnedClips() end

	if not (done and is_valid()) then return end

	local planes = active.component:GetClipPlanes()

	if planes ~= done.planes then
		editor_history.RecordProperty(active.component, {var_name = "ClipPlanes"}, done.planes, planes)
	end
end

-- the plane as a target for the gizmo of the entity, nil when the gizmo is not on a plane of that entity
function clip_editor.GetGizmoTarget(entity)
	if not active then return nil end

	if not is_valid() or active.component.Owner ~= entity then
		clip_editor.Clear()
		return nil
	end

	local normal, point = get_shown()

	if not normal then return nil end

	local x, y = get_perpendiculars(normal)
	target.center = point
	target.axes = {x = x, y = y, z = normal}
	return target
end

-- the plane the gizmo is on is drawn as a square, with a line from its middle to the side that is kept
event.AddListener("Update", "editor_clip_edit", function()
	if not active then return end

	if not is_valid() then return clip_editor.Clear() end

	local normal, point, extent = get_shown()

	if not normal then return remove_draws() end

	local x, y = get_perpendiculars(normal)
	x, y = x * extent, y * extent
	local corners = {point + x + y, point - x + y, point - x - y, point + x - y}
	local lines = {
		{corners[1], corners[2]},
		{corners[2], corners[3]},
		{corners[3], corners[4]},
		{corners[4], corners[1]},
		{corners[1], corners[3]},
		{corners[2], corners[4]},
		{point, point + normal * extent * 0.5},
	}

	for i, line in ipairs(lines) do
		debug_draw.DrawLine{
			id = DRAW_ID .. i,
			from = line[1],
			to = line[2],
			color = i == LINES and {0.45, 1.0, 0.45, 0.95} or {1.0, 0.8, 0.3, 0.9},
			width = i == LINES and 3 or 2,
			ignore_z = true,
			time = 0.25,
		}
	end
end)

return clip_editor
