local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local projected_decals = import("goluwa/render3d/surfaces/projected_decals.lua")
local runtime_decals = import("goluwa/render3d/surfaces/runtime_decals.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Quat = import("goluwa/structs/quat.lua")

local function material(r, g, b)
	return Material.FromConfig{Color = Color(r, g, b, 1), Roughness = 0.5, Metallic = 0}
end

local function add(x, y, z, config)
	config = config or {}
	config.Position = Vec3(x, y, z)
	config.Normal = config.Normal or Vec3(0, 1, 0)
	config.Material = config.Material or material(1, 0, 0)
	config.Size = config.Size and Vec2(config.Size, config.Size) or Vec2(0.1, 0.1)
	return runtime_decals.Add(config)
end

T.Test("runtime decals are found by position and only where they are", function()
	runtime_decals.Clear()
	local floor = add(0, 0, 0, {Size = 0.5})
	local upstairs = add(0, 5, 0, {Size = 0.5})
	local found = runtime_decals.Query(Vec3(0.1, 0, 0.1))
	T(#found)["=="](1)
	T(found[1] == floor)["=="](true)
	T(#runtime_decals.Query(Vec3(0, 0, 0), 10))["=="](2)
	runtime_decals.Remove(floor)
	runtime_decals.Remove(floor)
	T(runtime_decals.GetCount())["=="](1)
	T(runtime_decals.IsAlive(upstairs))["=="](true)
	runtime_decals.Clear()
	T(runtime_decals.GetCount())["=="](0)
end)

T.Test("runtime decals give way to newer ones and expire", function(done)
	runtime_decals.Clear()
	local first = add(0, 0, 0)

	for i = 1, runtime_decals.BUCKET_SLOTS do
		add(0, 0, 0)
	end

	T(runtime_decals.IsAlive(first))["=="](false)
	T(runtime_decals.GetCount())["=="](runtime_decals.BUCKET_SLOTS)
	runtime_decals.Clear()
	local oldest = add(0, 0, 0, {Size = 0.1})

	for i = 1, runtime_decals.CAPACITY - 1 do
		add((i % 64) * 3, 0, math.floor(i / 64) * 3, {Size = 0.1})
	end

	T(runtime_decals.IsAlive(oldest))["=="](true)
	add(-10, 0, -10, {Size = 0.1})
	T(runtime_decals.IsAlive(oldest))["=="](false)
	T(runtime_decals.GetCount() <= runtime_decals.CAPACITY)["=="](true)
	runtime_decals.Clear()
	local now = 0
	local get_time = runtime_decals.GetTime
	runtime_decals.GetTime = function()
		return now
	end
	local mark = add(0, 0, 0, {Lifetime = 2, Fade = 1})
	now = 1.5
	import("goluwa/event.lua").Call("Update", 0)
	T(runtime_decals.IsAlive(mark))["=="](true)
	now = 3
	import("goluwa/event.lua").Call("Update", 0)
	runtime_decals.GetTime = get_time
	T(runtime_decals.IsAlive(mark))["=="](false)
end)

T.Test3D("runtime decals draw over receiving surfaces without rebuilding the header", function(draw)
	runtime_decals.Clear()
	local ground = material(1, 1, 1)
	local box = shapes.Box{
		Position = Vec3(0, -0.5, 0),
		Size = Vec3(12, 1, 12),
		Material = ground,
		Collision = false,
		RigidBody = false,
	}
	local cam = render3d.GetCamera()
	cam:SetPosition(Vec3(0, 6, 0))
	cam:SetRotation(Quat():SetAngles(Deg3(-90, 0, 0)))
	cam:SetFOV(math.rad(50))
	cam:SetNearZ(0.1)
	cam:SetFarZ(100)
	local size = render3d.GetRenderSize()

	local function center()
		for _ = 1, 4 do
			draw()
		end

		local r, g, b = gbuffer_layout.GetTexture("albedo"):GetPixel(math.floor(size.x / 2), math.floor(size.y / 2))
		return r, g, b
	end

	local r, g = center()
	T(g)[">"](200)
	local red = add(0, 0, 0, {Size = 1})
	r, g = center()
	T(r)[">"](200)
	T(g)["<"](30)
	local generation = projected_decals.generation
	local blue = add(0, 0, 0, {Size = 1, Material = material(0, 0, 1)})
	local r, g, b = center()
	T(b)[">"](200)
	T(r)["<"](30)
	T(projected_decals.generation)["=="](generation)
	runtime_decals.Remove(blue)
	r, g = center()
	T(r)[">"](200)
	T(g)["<"](30)
	ground:SetDecalReceiver(0)
	r, g = center()
	T(g)[">"](200)
	ground:SetDecalReceiver(projected_decals.RECEIVE_STATIC)
	r, g = center()
	T(g)["<"](30)
	box.visual:SetReceivesDecals(false)
	r, g = center()
	T(g)[">"](200)
	box.visual:SetReceivesDecals(true)
	runtime_decals.Remove(red)
	r, g = center()
	T(g)[">"](200)
	runtime_decals.Clear()
	box:Remove()
end)
