local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local Material = import("goluwa/render3d/material/material.lua")
local foliage = import("lua/foliage/foliage.lua")
local gallery = import("lua/examples/gallery.lua")
local W, D, H, T = 16, 20, 10, 0.2
local PLANTS = {
	"plants/bush_a",
	"plants/bush_b",
	"plants/berry_bush_a",
	"plants/berry_bush_b",
	"plants/juniper_a",
	"plants/reeds_a",
	"plants/reeds_b",
	"trees/palm_a",
	"trees/palm_c",
}
return {
	title = "Reflection garden",
	lines = {
		"a chrome sphere and a mirror plate among plants, in an open roofed room with coloured walls",
		"pageup / pagedown change their roughness, end toggles the gi reflection blend",
	},
	size = Vec3(W + 2 * T, H, D + 2 * T),
	build = function(seg)
		seg:Box(
			"floor",
			Vec3(0, -T / 2 + 0.01, 0),
			Vec3(W + 2 * T, T, D + 2 * T),
			gallery.Material(Color(0.25, 0.4, 0.12, 1), 0.7)
		)
		seg:Box(
			"wall_red",
			Vec3(-W / 2 - T / 2, H / 2, 0),
			Vec3(T, H, D),
			gallery.Material(Color(0.85, 0.08, 0.08, 1), 0.9)
		)
		seg:Box(
			"wall_blue",
			Vec3(W / 2 + T / 2, H / 2, 0),
			Vec3(T, H, D),
			gallery.Material(Color(0.08, 0.15, 0.85, 1), 0.9)
		)
		seg:Box(
			"wall_yellow",
			Vec3(0, H / 2, D / 2 + T / 2),
			Vec3(W, H, T),
			gallery.Material(Color(0.9, 0.75, 0.1, 1), 0.9)
		)
		seg:Box(
			"wall_green",
			Vec3(0, H / 2, -D / 2 - T / 2),
			Vec3(W, H, T),
			gallery.Material(Color(0.1, 0.65, 0.2, 1), 0.9)
		)
		local sphere_material = Material.FromConfig{Roughness = 0.15, Metallic = 1, ColorMultiplier = Color(0.95, 0.95, 0.95, 1)}
		local plane_material = Material.FromConfig{Roughness = 0, Metallic = 1, ColorMultiplier = Color(1, 1, 1, 1)}
		seg:Sphere("sphere", Vec3(0, 1.4, 0), 1.2, sphere_material)
		seg:Box("mirror", Vec3(0, 0.02, -3.4), Vec3(3, 0.02, 3), plane_material)
		local grass = foliage.GetModelPaths("grass")

		for i = 1, 220 do
			local x = ((i * 0.7548776662) % 1 - 0.5) * (W - 1)
			local z = ((i * 0.5698402910) % 1 - 0.5) * (D - 1)

			if x * x + z * z > 2.2 * 2.2 and not (z < 0 and math.abs(x) < 1.5) then
				local ent = seg:Entity("grass_" .. i, Vec3(x, 0, z))
				ent.transform:SetRotation(QuatDeg3(0, i * 137, 0))
				ent:AddComponent("visual"):SetModelPath(grass[i % #grass + 1])
			end
		end

		local golden = math.pi * (3 - math.sqrt(5))

		for i = 1, 70 do
			local angle = i * golden
			local distance = 3 + 4.5 * ((i * 0.618034) % 1)
			local x, z = math.cos(angle) * distance, math.sin(angle) * distance

			if not (z < 0 and math.abs(x) < 1.8) then
				local ent = seg:Entity("plant_" .. i, Vec3(x, 0, z))
				ent.transform:SetRotation(QuatDeg3(0, i * 67, 0))
				ent:AddComponent("visual"):SetModelPath(foliage.GetModelPath(PLANTS[i % #PLANTS + 1]:match("^(.-)/(.+)$")))
			end
		end

		seg:Station("inside", Vec3(0, 0, -7.5), {"walled in: gallery.Goto another segment to leave"})
		local roughness = 0.15
		local gi_blend = true
		local gi_threshold = 0.5
		local end_was_down = false

		seg:Update("roughness", function()
			if not seg:IsCurrent() then return end

			local change = (input.IsKeyDown("pageup") and 1 or 0) - (input.IsKeyDown("pagedown") and 1 or 0)
			local end_down = input.IsKeyDown("end")

			if end_down and not end_was_down then
				gi_blend = not gi_blend

				if gi_blend then
					pvars.SetSession("reflection_gi_threshold", gi_threshold)
				else
					gi_threshold = ibl.GetReflectionGIRange()
					pvars.SetSession("reflection_gi_threshold", 1)
				end
			end

			end_was_down = end_down

			if change ~= 0 then
				roughness = math.clamp(roughness + change * 0.5 * system.GetFrameTime(), 0, 1)
				sphere_material:SetRoughnessMultiplier(roughness)
				plane_material:SetRoughnessMultiplier(roughness)
			end
		end)

		seg:DrawHUD("roughness", function()
			debug_draw.DrawTextBlock(
				{
					string.format("roughness %.2f", roughness),
					"pageup / pagedown to change",
					gi_blend and
					string.format("gi blend from roughness %.2f (end to toggle)", (ibl.GetReflectionGIRange())) or
					string.format(
						"gi blend off, traced at every roughness (end to turn it back on at %.2f)",
						gi_threshold
					),
				},
				16,
				16,
				{title_color = Color(1, 1, 1, 1), text_color = Color(0.8, 0.8, 0.85, 1)}
			)
		end)
	end,
}
