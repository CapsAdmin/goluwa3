local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local air_grid = import("goluwa/render3d/media/air_grid.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local event = import("goluwa/event.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")

T.Test3D("air grid builds its bricks and publishes every level of the open sky field", function(draw)
	render3d.Initialize()
	local material = Material.FromConfig{Color = Color(0.6, 0.6, 0.6, 1), Roughness = 0.8, Metallic = 0}
	local ground = shapes.Box{
		Position = Vec3(0, -0.5, 0),
		Size = Vec3(40, 1, 40),
		Material = material,
		RigidBody = {MotionType = "static"},
	}
	local roof = shapes.Box{
		Position = Vec3(0, 3, 0),
		Size = Vec3(4, 0.2, 4),
		Material = material,
		RigidBody = {MotionType = "static"},
	}

	local function published()
		local state = air_grid.GetState()

		if not state or not state.field_levels then return false end

		for level = 0, air_grid.LEVELS - 1 do
			if state.field_levels[level].current == 0 then return false end
		end

		return true
	end

	for _ = 1, 600 do
		event.CallUpdate(1 / 30)
		draw()

		if air_grid.GetPendingCount() == 0 and published() then break end
	end

	T(air_grid.GetPendingCount())["=="](0)
	T(published())["=="](true)
	roof:Remove()
	ground:Remove()
end)
