local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Ang3 = import("goluwa/structs/ang3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local clip_editor = import("lua/clip_editor.lua")

T.Test3D("the gizmo on a clip plane moves it along its normal and turns it where it is", function()
	-- turned, moved and sized unevenly, so the model's space is nothing like the world's
	local entity = Entity.New{
		transform = {
			Position = Vec3(3, 1, -2),
			Rotation = Quat():SetAngles(Ang3(0.4, 1.2, -0.3)),
			Scale = Vec3(2, 0.5, 1.5),
		},
		visual = {ClipPlanes = {{0.6, 0.8, 0, 0.25}}},
	}
	local visual = entity.visual

	local function to_world(p)
		local x, y, z = Matrix44():SetTranslation(p.x, p.y, p.z):GetMultiplied(entity.transform:GetWorldMatrix()):GetTranslation()
		return Vec3(x, y, z)
	end

	-- how far a point of the model is on the kept side of the plane, in the world
	local function side(p)
		local normal, point = clip_editor.GetWorldPlane(visual, 1)
		return normal:GetDot(to_world(p) - point)
	end

	local function stored()
		local plane = visual:GetClipPlanes()[1]
		return Vec3(plane[1], plane[2], plane[3]), plane[4]
	end

	-- a point on the plane is on it in the world, one the normal points to is on the kept side
	local n, d = stored()
	T(math.abs(side(n * d)))["<"](1e-5)
	T(side(n * d + n))[">"](0)
	T(side(n * d - n))["<"](0)
	-- and the plane read in the world is the same plane put back
	local normal, point = clip_editor.GetWorldPlane(visual, 1)
	clip_editor.SetWorldPlane(visual, 1, normal, point)
	local n2, d2 = stored()
	T((n2 - n):GetLength())["<"](1e-5)
	T(math.abs(d2 - d))["<"](1e-5)
	clip_editor.SetActive(visual, 1)
	local target = clip_editor.GetGizmoTarget(entity)
	T((target.center - point):GetLength())["<"](1e-5)
	-- a drag moves it by what of the drag is along its normal
	local delta = Vec3(0.3, -0.2, 0.5)
	target.BeginDrag("move")
	target.Move(delta)
	-- the model is cut as the plane is dragged
	local during_normal, during_point = clip_editor.GetWorldPlane(visual, 1)
	T(math.abs(during_normal:GetDot(during_point - point) - delta:GetDot(normal)))["<"](1e-5)
	target.EndDrag()
	local moved_normal, moved_point = clip_editor.GetWorldPlane(visual, 1)
	T((moved_normal - normal):GetLength())["<"](1e-5)
	T(math.abs(moved_normal:GetDot(moved_point - point) - delta:GetDot(normal)))["<"](1e-5)
	-- a turn turns its normal and keeps the point the gizmo is at on it
	local turn = Quat():SetAngles(Ang3(0.7, -0.5, 1.1))
	target = clip_editor.GetGizmoTarget(entity)
	local center = target.center
	target.BeginDrag("rotate")
	target.Rotate(turn, center)
	target.EndDrag()
	local turned_normal, turned_point = clip_editor.GetWorldPlane(visual, 1)
	T((turned_normal - turn:VecMul(moved_normal)):GetLength())["<"](1e-5)
	T(math.abs(turned_normal:GetDot(center - turned_point)))["<"](1e-5)
	-- another entity's gizmo is not on the plane, and the plane is let go of
	local other = Entity.New{transform = {}}
	T(clip_editor.GetGizmoTarget(other))["=="](nil)
	T(clip_editor.GetActive())["=="](nil)
	other:Remove()
	entity:Remove()
end)
