local T = import("test/environment.lua")
local physics = import("goluwa/physics.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local MeshShape = import("goluwa/physics/shapes/mesh.lua")

-- an open sheet below the origin has a nonzero signed volume, which must not make it count as an outward wound solid
T.Test3D("a character walks freely on a flat mesh sheet below the origin", function()
	if not physics.instance then physics.Initialize() end

	import("lua/components/character_movement.lua")
	local mesh = MeshBuilder.New()

	for x = -6, 4.5, 1.5 do
		for z = -6, 4.5, 1.5 do
			mesh:Polygon(
				{
					{x, -0.02, z},
					{x + 1.5, -0.02, z},
					{x + 1.5, -0.02, z + 1.5},
					{x, -0.02, z + 1.5},
				},
				function(u, _, v)
					return u, v
				end,
				{x, -1, z}
			)
		end
	end

	local shape = MeshShape.New(mesh:Build{name = "walk_on_sheet", static = true})
	local ground = Entity.New{Name = "walk_on_sheet_ground", transform = {Position = Vec3()}}
	ground:AddComponent("rigid_body", {Shape = shape, MotionType = "static", WorldGeometry = true})
	local cmd = usercmd.New()
	cmd.buttons = usercmd.BUTTON.ACTIVE
	cmd.mode = "walk"
	cmd.view = Quat(0, math.sin(-math.pi / 4), 0, math.cos(-math.pi / 4))
	cmd.aim = cmd.view
	local ent = Entity.New{Name = "walk_on_sheet_player"}
	ent:AddComponent("transform")
	ent.transform:SetPosition(Vec3(-3, 0.3, 0.1))
	local movement = ent:AddComponent("character_movement")
	movement.GetController = function()
		return {
			cmd = cmd,
			NextCommand = function()
				return cmd
			end,
		}
	end
	movement:ApplyMode("walk")

	for _ = 1, 40 do
		physics.UpdateFixed(1 / 60)
	end

	local start = ent.rigid_body:GetOriginPosition():Copy()
	cmd.forward = 1

	for _ = 1, 60 do
		physics.UpdateFixed(1 / 60)
	end

	local moved = (ent.rigid_body:GetOriginPosition() - start):GetLength()
	ent:Remove()
	ground:Remove()
	T(moved)[">"](3)
end)
