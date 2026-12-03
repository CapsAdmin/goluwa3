local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local View = import("goluwa/render3d/core/view.lua")
local commands = import("goluwa/cli/commands.lua")
local input = import("goluwa/input.lua")
local Material = import("goluwa/render3d/material/material.lua")
local gallery = import("lua/examples/gallery.lua")
local LIFT = 4
local PLATE = 10
local PLATE_X = {mirror = -11, glass = 0, water = 11}
local VIEWS = {
	{name = "all three from above", pos = Vec3(0, 8, 22), target = Vec3(0, -1, -8)},
	{name = "low, grazing", pos = Vec3(0, 2.4, 20), target = Vec3(0, 1.0, -20)},
	{name = "the mirror", pos = Vec3(-11, 2.6, 12), target = Vec3(-11, 1.0, -20)},
	{name = "the glass", pos = Vec3(0, 2.6, 12), target = Vec3(0, 1.0, -20)},
	{name = "the water", pos = Vec3(11, 2.6, 12), target = Vec3(11, 1.0, -20)},
}

local function material(r, g, b, extra)
	return Material.FromConfig(table.merge({Color = Color(r, g, b, 1), Roughness = 0.8, Metallic = 0}, extra or {}))
end

return {
	title = "Mirror, glass and water",
	lines = {
		"a mirror, a glass sheet and still water side by side with the same roughness",
		"pageup / pagedown or reflection_compare_roughness n, reflection_compare_view n (0 lists, then 0 again to leave)",
	},
	size = Vec3(34, 12, 28),
	center = Vec3(0, 0, -1),
	build = function(seg)
		local panel = material(0.02, 0.03, 0.05)
		local line_material = material(0.1, 0.8, 0.9)
		local stone = material(0.5, 0.45, 0.35)
		seg:Box(
			"plinth",
			Vec3((PLATE_X.mirror + PLATE_X.glass) / 2, (LIFT - 1.3) / 2, 0),
			Vec3(PLATE * 2 + 2, LIFT - 1.3, PLATE),
			material(0.04, 0.04, 0.05)
		)
		seg:Box(
			"pool_floor",
			Vec3(PLATE_X.water, LIFT - 3.7, 0),
			Vec3(PLATE + 0.4, 0.2, PLATE + 0.4),
			stone
		)

		for i, wall in ipairs{
			{Vec3(0, 0, -PLATE / 2 - 0.1), Vec3(PLATE + 0.4, LIFT, 0.2)},
			{Vec3(0, 0, PLATE / 2 + 0.1), Vec3(PLATE + 0.4, LIFT, 0.2)},
			{Vec3(-PLATE / 2 - 0.1, 0, 0), Vec3(0.2, LIFT, PLATE)},
			{Vec3(PLATE / 2 + 0.1, 0, 0), Vec3(0.2, LIFT, PLATE)},
		} do
			seg:Box(
				"pool_wall_" .. i,
				Vec3(PLATE_X.water, LIFT / 2 - 0.05, 0) + wall[1],
				wall[2],
				stone
			)
		end

		local mirror_material = material(0.95, 0.95, 1, {Metallic = 1, Roughness = 1})
		local glass_material = material(
			1,
			1,
			1,
			{
				Roughness = 1,
				Refraction = 1,
				IndexOfRefraction = 1.5,
				RefractionThickness = 0.02,
			}
		)
		seg:Box(
			"glass_floor",
			Vec3(PLATE_X.glass, LIFT - 1.2, 0),
			Vec3(PLATE, 0.2, PLATE),
			material(0.04, 0.04, 0.05)
		)
		seg:Box(
			"mirror",
			Vec3(PLATE_X.mirror, LIFT - 0.1, 0),
			Vec3(PLATE, 0.2, PLATE),
			mirror_material
		)
		seg:Shape(
			"Box",
			{
				Name = "glass",
				Position = Vec3(PLATE_X.glass, LIFT, 0),
				Size = Vec3(PLATE, 0.02, PLATE),
				Material = glass_material,
				Collision = false,
				RigidBody = false,
			}
		)
		local water = Entity.New{
			Name = seg:Name("water"),
			Parent = seg.root,
			transform = {Position = Vec3(PLATE_X.water, LIFT, 0)},
			water_volume = {
				Size = Vec3(PLATE, 4, PLATE),
				Medium = "lake",
				WaveHeight = 0,
				Foam = 0,
			},
		}
		local near_z, half_width, height = -14, 17, 4
		seg:Box(
			"grid_panel",
			Vec3(0, (LIFT + height) / 2, near_z - 0.08),
			Vec3(half_width * 2, LIFT + height, 0.08),
			panel
		)

		for x = -half_width, half_width do
			seg:Box(
				"grid_v" .. x,
				Vec3(x, LIFT + height / 2, near_z),
				Vec3(0.08, height, 0.08),
				line_material
			)
		end

		for y = 0, height do
			seg:Box(
				"grid_h" .. y,
				Vec3(0, LIFT + y, near_z),
				Vec3(half_width * 2, 0.08, 0.08),
				line_material
			)
		end

		local strip_material = material(0.15, 0.3, 0.1)

		for i = -14, 14 do
			seg:Box(
				"strip_" .. i,
				Vec3(i * 1.1 + 0.3 * math.sin(i * 1.7), LIFT + 6, 12),
				Vec3(0.03 + 0.015 * (i % 3), 7, 0.02),
				strip_material
			)
		end

		local roughness = 0.1

		local function set_roughness(value)
			roughness = math.clamp(value, 0, 1)
			mirror_material:SetRoughnessMultiplier(roughness)
			glass_material:SetRoughnessMultiplier(roughness)
			water.water_volume:SetRoughness(roughness * roughness)
			logn("roughness ", roughness, " (alpha ", roughness * roughness, ")")
		end

		set_roughness(roughness)
		commands.Add("reflection_compare_roughness=number", set_roughness)
		local active_view

		commands.Add("reflection_compare_view=number[0]", function(index)
			if active_view then
				active_view:Remove()
				active_view = nil
			end

			if index == 0 then
				for i, view in ipairs(VIEWS) do
					logn(i, ": ", view.name)
				end

				return
			end

			local view = VIEWS[index]
			local dir = (view.target - view.pos):GetNormalized()
			active_view = View.New{
				Priority = 100,
				Position = seg.origin + view.pos + Vec3(0, LIFT, 0),
				Rotation = QuatDeg3(math.deg(math.asin(dir.y)), math.deg(math.atan2(-dir.x, -dir.z)), 0),
				FOV = math.rad(70),
			}:Activate()
		end)

		local was_up, was_down = false, false

		seg:Update("roughness_keys", function()
			if not seg:IsCurrent() then return end

			local up, down = input.IsKeyDown("pageup"), input.IsKeyDown("pagedown")

			if up and not was_up then set_roughness(roughness + 0.05) end

			if down and not was_down then set_roughness(roughness - 0.05) end

			was_up, was_down = up, down
		end)

		seg:Station(
			"front",
			Vec3(0, 0, 13),
			{"fly up to look across the plates, or use reflection_compare_view"}
		)
	end,
}
