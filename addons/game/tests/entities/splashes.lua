local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local impacts = import("goluwa/render3d/water/impacts.lua")
local splashes = import("lua/splashes.lua")
local explosions = import("lua/explosions.lua")

-- a pool with its surface at y = 0
local function spawn_pool()
	local ent = Entity.New({Name = "pool"})
	ent:AddComponent("transform")
	ent.transform:SetPosition(Vec3(0, 0, 0))
	ent:AddComponent("water_volume", {Size = Vec3(20, 6, 20), Visible = false})
	physics.Update(1 / 120)
	return ent
end

local function collect(cb)
	local made = {}
	local remove = impacts.AddListener(function(info)
		made[#made + 1] = info
	end)
	local ok, err = pcall(cb)
	remove()

	if not ok then error(err, 0) end

	return made
end

T.TestPhysics("a bullet splashes where it crosses the water, going in or coming out, and not when it stays in the air", function()
	spawn_pool()
	local made = collect(function()
		splashes.Bullet(Vec3(1, 3, 0), Vec3(4, -3, 0))
	end)
	T(#made)["=="](1)
	T(made[1].kind)["=="]("bullet")
	T(math.abs(made[1].y))["<"](0.01)
	-- y falls 6 over x 3: the surface is crossed halfway
	T(math.abs(made[1].x - 2.5))["<"](0.02)
	T(made[1].spray)[">"](0)
	T(made[1].vy)["<"](0)
	made = collect(function()
		splashes.Bullet(Vec3(0, -2, 0), Vec3(0, 3, 2))
	end)
	T(#made)["=="](1)
	T(math.abs(made[1].y))["<"](0.01)
	made = collect(function()
		splashes.Bullet(Vec3(0, 1, 0), Vec3(5, 2, 0))
	end)
	T(#made)["=="](0)
	-- outside the pool
	made = collect(function()
		splashes.Bullet(Vec3(30, 3, 0), Vec3(30, -3, 0))
	end)
	T(#made)["=="](0)
end)

T.TestPhysics("a blast near the water throws it up, harder the closer, and one far above leaves it alone", function()
	spawn_pool()

	local function blast(y)
		return collect(function()
			explosions.Blast{Position = Vec3(2, y, 3), Radius = 6, Damage = 0, Impulse = 0}
		end)
	end

	local under = blast(-1)
	T(#under)["=="](1)
	T(under[1].kind)["=="]("blast")
	T(math.abs(under[1].x - 2))["<"](0.01)
	T(math.abs(under[1].y))["<"](0.01)
	local deeper = blast(-2.5)
	T(#deeper)["=="](1)
	T(deeper[1].spray)["<"](under[1].spray)
	T(deeper[1].volume)["<"](under[1].volume)
	T(#blast(0.5))["=="](1)
	T(#blast(5))["=="](0)
end)

T.TestPhysics("a slam on the bed of shallow water throws it up, less the deeper it is, and dry ground leaves it alone", function()
	local pool = spawn_pool()
	T(splashes.GetDepth(Vec3(0, -6, 0)))[">"](5.9)
	T(splashes.GetDepth(Vec3(0, 1, 0)))["=="](0)

	local function slam(y)
		return collect(function()
			splashes.Show{Kind = "blast", Strength = 3, Position = Vec3(1, y, 2)}
		end)
	end

	local shallow, deeper = slam(-0.2), slam(-0.8)
	T(#shallow)["=="](1)
	T(shallow[1].kind)["=="]("blast")
	T(math.abs(shallow[1].y))["<"](0.01)
	T(#deeper)["=="](1)
	T(deeper[1].spray)["<"](shallow[1].spray)
	T(#slam(-3))["=="](0)
	T(#slam(0.5))["=="](0)
	pool:Remove()
end)
