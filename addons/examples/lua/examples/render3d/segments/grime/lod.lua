local Vec3 = import("goluwa/structs/vec3.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local system = import("goluwa/system.lua")
local LENGTH = 64
local WIDTH = 6
local HEIGHT = 4
return {
	title = "Distance",
	lines = {
		"a fully aged alley 64 m deep with pillars every 3 m: walk down it to see the grime cache's coarser cells further away",
		"the crate slides for 2 s and rests for 4 s, so it settles in front of the camera and the cells around it refill",
	},
	size = Vec3(WIDTH + 2, HEIGHT, LENGTH),
	build = function(seg)
		local root = seg:Entity("alley", Vec3(0, 0, 0))
		root:AddComponent("visual")

		local function add(part, material, fn)
			local mesh = MeshBuilder.New()
			fn(mesh)
			local ent = seg:Entity("alley_" .. part)
			ent:SetParent(root)
			ent.transform:SetPosition(Vec3(0, 0, 0))
			local primitive = ent:AddComponent("visual_primitive")
			primitive:SetPolygon3D(mesh:Build{name = "grime_gallery_lod_" .. part, static = true})
			primitive:SetMaterial(props.GetMaterial(material))
		end

		add("floor", "concrete_grey", function(mesh)
			mesh:Box(0, 0.05, 0, WIDTH, 0.1, LENGTH, 0.01, 2)
		end)

		add("walls", "plaster_cream", function(mesh)
			for side = -1, 1, 2 do
				mesh:Box(side * (WIDTH / 2 + 0.1), HEIGHT / 2, 0, 0.2, HEIGHT, LENGTH, 0.01, 2)
				mesh:Box(side * (WIDTH / 2 - 0.05), 2.6, 0, 0.1, 0.12, LENGTH, 0.005, 2)
			end
		end)

		add("pillars", "concrete_grey", function(mesh)
			for z = -LENGTH / 2 + 1.5, LENGTH / 2 - 1.5, 3 do
				for side = -1, 1, 2 do
					mesh:Box(side * (WIDTH / 2 - 0.15), HEIGHT / 2, z, 0.3, HEIGHT, 0.3, 0.01, 2)
				end

				mesh:Box(0, 0.1, z, 0.4, 0.1, 0.4, 0.005, 2)
			end
		end)

		root.visual:BuildAABB()
		root.visual:SetWeathering(1)
		local crate_base = Vec3(1.2, 0.36, LENGTH / 2 - 4)
		local crate = seg:Shape(
			"Box",
			{
				Name = "crate",
				Position = crate_base,
				Size = Vec3(0.5, 0.5, 0.5),
				Material = props.GetMaterial("concrete_grey"),
				RigidBody = {MotionType = "kinematic"},
			}
		)

		seg:Update("crate", function()
			local t = system.GetElapsedTime() % 6
			crate.transform:SetPosition(crate_base + Vec3(0, 0, -math.min(t, 2)))
		end)

		seg:Station("near", Vec3(0, 1.7, LENGTH / 2 - 1), {"look down the alley, walk and stop"})
	end,
}
