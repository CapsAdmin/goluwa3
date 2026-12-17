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
	local drops = 0

	for i = 2, #made do
		if made[i].kind == "drop" then
			-- the clumps it threw come down as little splashes of their own, around where it went in
			drops = drops + 1
			T(made[i].radius)["<"](0.1)
			T(math.abs(made[i].y))["<"](0.05)
			T(made[i].spray)["<="](0.5)
		else
			T(made[i].spray)["=="](0)
		end
	end

	T(drops)[">"](0)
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

T.TestPhysics("Water impacts: a pool's bounds are its top, turned or not", function()
	local pool = spawn_pool()
	physics.Update(DT)
	local min_x, min_z, max_x, max_z = impacts.GetBounds(1, 0, 2)
	T(math.abs(min_x + 10))["<"](1e-3)
	T(math.abs(min_z + 10))["<"](1e-3)
	T(math.abs(max_x - 10))["<"](1e-3)
	T(math.abs(max_z - 10))["<"](1e-3)
	pool.transform:SetPosition(Vec3(5, 0, 0))
	import("goluwa/structs/quat.lua")
	pool.transform:SetRotation(QuatFromAxis(math.pi / 4, Vec3(0, 1, 0)))
	physics.Update(DT)
	min_x, min_z, max_x, max_z = impacts.GetBounds(5, 0, 0)
	-- turned 45 degrees, the box around its corners reaches out to the half diagonal
	local reach = 10 * math.sqrt(2)
	T(math.abs(min_x - (5 - reach)))["<"](1e-2)
	T(math.abs(max_x - (5 + reach)))["<"](1e-2)
	T(math.abs(max_z - reach))["<"](1e-2)
	pool:Remove()
end)
