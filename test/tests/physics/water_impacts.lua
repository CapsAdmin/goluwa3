local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local physics = import("goluwa/physics.lua")
local impacts = import("goluwa/render3d/water/impacts.lua")
local DT = 1 / 120

local function spawn_pool()
	local ent = Entity.New({Name = "pool"})
	ent:AddComponent("transform")
	ent.transform:SetPosition(Vec3(0, 0, 0))
	ent:AddComponent("water_volume", {Size = Vec3(20, 6, 20), Visible = false})
	return ent
end

local function spawn_box(position, size, density)
	local ent = Entity.New({Name = "box"})
	ent:AddComponent("transform")
	ent.transform:SetPosition(position)
	local body = ent:AddComponent("rigid_body", {Shape = BoxShape.New(size), Density = density, CanSleep = false})
	return ent, body
end

-- steps the physics and the impacts together, returning the sources made
local function run(steps, clock)
	local made = {}
	local remove = impacts.AddListener(function(info)
		made[#made + 1] = info
	end)

	for _ = 1, steps do
		physics.Update(DT)
		clock.time = clock.time + DT
		impacts.Update(clock.time)
	end

	remove()
	return made
end

T.TestPhysics("Water impacts: a box dropped into a pool makes one slam with spray, then rings as it bobs", function()
	local pool = spawn_pool()
	local ent = spawn_box(Vec3(1, 4, 2), Vec3(0.8, 0.8, 0.8), 500)
	local clock = {time = 0}
	local made = run(240, clock)
	T(#made)[">"](1)
	local slam = made[1]
	T(slam.ocean)["=="](false)
	T(slam.volume)[">"](0)
	T(slam.spray)[">"](0)
	T(slam.foam)[">"](0)
	T(slam.vy)["<"](-4)
	-- the pool's surface, under where it fell
	T(math.abs(slam.y))["<"](0.01)
	T(math.abs(slam.x - 1))["<"](0.05)
	T(math.abs(slam.z - 2))["<"](0.05)

	for i = 2, #made do
		T(made[i].spray)["=="](0)
	end

	ent:Remove()
	pool:Remove()
end)

T.TestPhysics("Water impacts: a box floating at rest goes quiet", function()
	local pool = spawn_pool()
	local ent = spawn_box(Vec3(0, 0, 0), Vec3(1, 1, 1), 500)
	local clock = {time = 0}
	run(900, clock)
	local made = run(240, clock)
	T(#made)["=="](0)
	ent:Remove()
	pool:Remove()
end)
