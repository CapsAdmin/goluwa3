local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local surface_conditions = import("goluwa/render3d/surfaces/conditions.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")

local function slab(position, size, flammability)
	return shapes.Box{
		Position = position,
		Size = size,
		Material = Material.FromConfig{
			Color = Color(0.6, 0.5, 0.4, 1),
			Roughness = 0.8,
			Metallic = 0,
			Flammability = flammability,
		},
		Collision = false,
		RigidBody = false,
	}
end

-- the frames step the field too, so the tests step it only through Simulate and draw just to put new shapes in the
-- ray traced scene first
local function with_field(draw, cb)
	local temperature = atmosphere.GetTemperature()
	draw()
	surface_conditions.Clear()
	math.randomseed(1)
	local ok, err = pcall(cb)
	surface_conditions.Clear()
	atmosphere.SetTemperature(temperature)

	if not ok then error(err, 0) end
end

local run = surface_conditions.Simulate

T.Test3D("surface conditions find surfaces and burn flammable ones", function(draw)
	local ground = slab(Vec3(0, -0.5, 0), Vec3(8, 1, 8), 1)

	with_field(draw, function()
		surface_conditions.Apply("fire", Vec3(0, 0, 0), 1, 1)
		run(5)
		T(surface_conditions.GetCellCount())[">"](4)
		T(surface_conditions.Query(Vec3(0, 0, 0), 0.5, "heat"))[">"](0.3)
		T(surface_conditions.Query(Vec3(0, 0, 0), 0.5, "burnt"))[">"](0.1)
		T(surface_conditions.Query(Vec3(0, -0.5, 0), 0.4, "heat"))["=="](0)
	end)

	ground:Remove()
end)

T.Test3D("surface conditions fire spreads over wood and stops at stone", function(draw)
	local wood = slab(Vec3(-4, -0.5, 0), Vec3(8, 1, 6), 1)
	local stone = slab(Vec3(4, -0.5, 0), Vec3(8, 1, 6), 0.02)

	with_field(draw, function()
		surface_conditions.Apply("fire", Vec3(-6, 0, 0), 0.8, 1)
		run(40)
		T(surface_conditions.Query(Vec3(-2, 0, 0), 0.5, "burnt"))[">"](0.2)
		T(surface_conditions.Query(Vec3(2.5, 0, 0), 1, "burnt"))["<"](0.05)
		T(surface_conditions.Query(Vec3(2.5, 0, 0), 1, "heat"))["<"](0.1)
	end)

	wood:Remove()
	stone:Remove()
end)

T.Test3D("surface conditions frost melts into water and water quenches fire", function(draw)
	local ground = slab(Vec3(0, -0.5, 0), Vec3(8, 1, 8), 1)

	with_field(draw, function()
		atmosphere.SetTemperature(-5)
		surface_conditions.Apply("frost", Vec3(-2, 0, 0), 1, 1)
		run(3)
		local frozen = surface_conditions.Query(Vec3(-2, 0, 0), 0.5, "frost")
		T(frozen)[">"](0.5)
		T(surface_conditions.Query(Vec3(-2, 0, 0), 0.5, "wet"))["=="](0)
		atmosphere.SetTemperature(30)
		run(10)
		T(surface_conditions.Query(Vec3(-2, 0, 0), 0.5, "frost"))["<"](frozen)
		T(surface_conditions.Query(Vec3(-2, 0, 0), 0.5, "wet"))[">"](0)
		surface_conditions.Apply("fire", Vec3(2, 0, 0), 0.8, 1)
		run(3)
		local burning = surface_conditions.Query(Vec3(2, 0, 0), 0.5, "heat")
		T(burning)[">"](0.2)
		surface_conditions.Apply("water", Vec3(2, 0, 0), 1.5, 1)
		surface_conditions.Step(0)
		T(surface_conditions.Query(Vec3(2, 0, 0), 0.5, "heat"))["<"](burning * 0.5)
	end)

	ground:Remove()
end)

T.Test3D("surface conditions shade the gbuffer through the gpu field", function(draw)
	local ground = slab(Vec3(0, -0.5, 0), Vec3(20, 1, 20), 1)
	local cam = render3d.GetCamera()
	cam:SetPosition(Vec3(0, 6, 0))
	cam:SetRotation(Quat():SetAngles(Deg3(-90, 0, 0)))
	cam:SetFOV(math.rad(60))
	cam:SetNearZ(0.1)
	cam:SetFarZ(100)

	with_field(draw, function()
		local function albedo(x, y)
			draw()
			draw()
			local r, g, b = gbuffer_layout.GetTexture("albedo"):GetPixel(x, y)
			return r + g + b
		end

		local size = render3d.GetRenderSize()
		local cx, cy = math.floor(size.x / 2), math.floor(size.y / 2)
		local before = albedo(cx, cy)
		local edge_before = albedo(math.floor(size.x * 0.02), cy)
		surface_conditions.Set("burnt", Vec3(0, 0, 0), 2, 1)
		surface_conditions.Step(0)
		T(albedo(cx, cy))["<"](before * 0.5)
		T(albedo(math.floor(size.x * 0.02), cy))["~"](edge_before, 3)
	end)

	ground:Remove()
end)

T.Test3D("surface conditions leave dynamic objects alone", function(draw)
	local physics = import("goluwa/physics.lua")

	if not physics.instance then physics.Initialize() end

	local ground = slab(Vec3(0, -0.5, 0), Vec3(20, 1, 20), 1)
	local plate = shapes.Box{
		Position = Vec3(0, 0.03, 0),
		Size = Vec3(4, 0.05, 4),
		Material = Material.FromConfig{
			Color = Color(0.6, 0.5, 0.4, 1),
			Roughness = 0.8,
			Metallic = 0,
			Flammability = 1,
		},
		RigidBody = {Mass = 10, GravityScale = 0},
	}
	local cam = render3d.GetCamera()
	cam:SetPosition(Vec3(0, 6, 0))
	cam:SetRotation(Quat():SetAngles(Deg3(-90, 0, 0)))
	cam:SetFOV(math.rad(60))
	cam:SetNearZ(0.1)
	cam:SetFarZ(100)

	with_field(draw, function()
		local size = render3d.GetRenderSize()
		local cx, cy = math.floor(size.x / 2), math.floor(size.y / 2)

		local function albedo(x, y)
			for _ = 1, 3 do
				draw()
			end

			local r, g, b = gbuffer_layout.GetTexture("albedo"):GetPixel(x, y)
			return r + g + b
		end

		local before = albedo(cx, cy)
		surface_conditions.Set("burnt", Vec3(0, 0, 0), 2, 1)
		surface_conditions.Step(0)
		T(surface_conditions.GetCellCount())[">"](4)
		T(surface_conditions.Query(Vec3(0, -0.02, 0), 0.5, "burnt"))[">"](0.9)
		T(albedo(cx, cy))["~"](before, 0.05)
	end)

	plate:Remove()
	ground:Remove()
end)

T.Test3D("surface conditions put overlays on entities that touch them", function(draw)
	local surface_overlays = import("goluwa/render3d/surfaces/overlays.lua")
	local ground = slab(Vec3(0, -0.5, 0), Vec3(20, 1, 20), 1)
	local crate = shapes.Box{
		Position = Vec3(0, 0.5, 0),
		Size = Vec3(1, 1, 1),
		Material = Material.FromConfig{Color = Color(0.6, 0.5, 0.4, 1), Roughness = 0.8, Metallic = 0},
		Collision = false,
		RigidBody = false,
	}
	local exposure = crate:AddComponent("surface_exposure")
	local get_time = surface_overlays.GetTime
	local now = 100

	function surface_overlays.GetTime()
		return now
	end

	surface_conditions.SetExposure(
		"fire",
		{
			{Overlay = "void_rift", Channel = "heat", Threshold = 0.2, FadeOut = 0.1},
			{Overlay = "gilded", Channel = "heat", Threshold = 0.2, Latch = 2},
		}
	)
	draw()

	with_field(draw, function()
		local function set_heat(heat)
			surface_conditions.Set("heat", Vec3(0, 0, 0), 2, heat)
			surface_conditions.Set("fuel", Vec3(0, 0, 0), 2, 0)
			surface_conditions.Step(0)
		end

		local function active_layers()
			local count = 0

			for _, state in pairs(exposure.states) do
				if state.handles[1] and state.handles[1]:IsActive() then count = count + 1 end
			end

			return count
		end

		exposure:OnUpdate(1)
		T(active_layers())["=="](0)
		set_heat(1)
		exposure:OnUpdate(1)
		T(active_layers())["=="](2)
		set_heat(0)
		exposure:OnUpdate(1)
		now = now + 1
		T(active_layers())["=="](1)
		exposure:OnUpdate(1)
		T(active_layers())["=="](1)
	end)

	surface_conditions.SetExposure("fire", nil)
	crate:Remove()
	now = now + 10
	surface_overlays.Update()
	T(surface_overlays.GetActiveCount())["=="](0)
	surface_overlays.GetTime = get_time
	ground:Remove()
end)

T.Test3D("surface conditions rain damps fires that are open to the sky", function(draw)
	local weather = import("goluwa/render3d/weather/weather.lua")
	local ground = slab(Vec3(0, -0.5, 0), Vec3(16, 1, 8), 1)
	local roof = slab(Vec3(5, 2.5, 0), Vec3(4, 0.2, 4), 0)
	local enabled = atmosphere.IsEnabled()

	with_field(draw, function()
		atmosphere.SetEnabled(true)
		weather.SetWetness(1)
		surface_conditions.Apply("fire", Vec3(-5, 0, 0), 0.8, 1)
		surface_conditions.Apply("fire", Vec3(5, 0, 0), 0.8, 1)
		run(6)
		local open = surface_conditions.Query(Vec3(-5, 0, 0), 0.5, "heat")
		local covered = surface_conditions.Query(Vec3(5, 0, 0), 0.5, "heat")
		T(covered)[">"](0.8)
		T(open)["<"](covered * 0.6)
	end)

	weather.SetWetness(0)
	atmosphere.SetEnabled(enabled)
	ground:Remove()
	roof:Remove()
end)
