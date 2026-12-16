local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local commands = import("goluwa/cli/commands.lua")
local pvars = import("goluwa/cli/pvars.lua")
local exposure = import("goluwa/render3d/post/exposure.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local gallery = import("lua/examples/gallery.lua")
return {
	title = "Candle room",
	lines = {
		"a sealed room lit by one 4 pi lm candle, with black, grey and white cards on the table",
		"calibration_lumen, calibration_emissive_lights, calibration_eye, calibration_report",
	},
	size = Vec3(4.2, 2.7, 3.8),
	build = function(seg)
		local w, d, h, t = 4, 3.6, 2.6, 0.1
		local table_height, candle_height, flame_radius = 0.75, 0.12, 0.008
		local candle_color = Color(1, 0.52, 0.14, 1)
		local wall_albedo = 0.7

		local function matte(color)
			return gallery.Material(color, 0.9)
		end

		local walls = matte(Color(wall_albedo, wall_albedo, wall_albedo, 1))
		local wood = matte(Color(0.3, 0.18, 0.09, 1))
		seg:Box(
			"floor",
			Vec3(0, -t / 2 + 0.01, 0),
			Vec3(w + 2 * t, t, d + 2 * t),
			matte(Color(0.42, 0.27, 0.13, 1))
		)
		seg:Box("ceiling", Vec3(0, h + t / 2, 0), Vec3(w + 2 * t, t, d + 2 * t), walls)
		seg:Box("wall_back", Vec3(0, h / 2, -d / 2 - t / 2), Vec3(w + 2 * t, h, t), walls)
		seg:Box("wall_front", Vec3(0, h / 2, d / 2 + t / 2), Vec3(w + 2 * t, h, t), walls)
		seg:Box("wall_left", Vec3(-w / 2 - t / 2, h / 2, 0), Vec3(t, h, d), walls)
		seg:Box("wall_right", Vec3(w / 2 + t / 2, h / 2, 0), Vec3(t, h, d), walls)
		seg:Box("table_top", Vec3(0, table_height - 0.02, 0), Vec3(1.3, 0.04, 0.75), wood)

		for _, x in ipairs{-0.6, 0.6} do
			for _, z in ipairs{-0.32, 0.32} do
				seg:Box(
					"table_leg",
					Vec3(x, (table_height - 0.04) / 2, z),
					Vec3(0.05, table_height - 0.04, 0.05),
					wood
				)
			end
		end

		seg:Box(
			"candle",
			Vec3(0, table_height + candle_height / 2, 0),
			Vec3(0.03, candle_height, 0.03),
			matte(Color(0.85, 0.82, 0.7, 1))
		)
		local cards = {
			{"black", 0.03, -0.45},
			{"grey", 0.18, -0.25},
			{"white", 0.9, -0.05},
		}

		for _, card in ipairs(cards) do
			seg:Box(
				card[1] .. "_card",
				Vec3(card[3], table_height + 0.002, 0.18),
				Vec3(0.16, 0.004, 0.22),
				matte(Color(card[2], card[2], card[2], 1))
			)
		end

		local flame_position = Vec3(0, table_height + candle_height + flame_radius * 1.5, 0)
		local flame_material = gallery.Emissive(candle_color, 1)
		seg:Shape(
			"Sphere",
			{
				Name = "flame",
				Position = flame_position,
				Radius = flame_radius,
				Material = flame_material,
				Collision = false,
				RigidBody = false,
			}
		)
		local light = seg:Entity("light", flame_position):AddComponent("light_point")
		light:SetColor(candle_color)
		local lumen = 4 * math.pi
		local emissive_lights_room = false

		local function update_candle()
			light:SetLumen(emissive_lights_room and 0 or lumen)
			local luminance = lumen / (4 * math.pi ^ 2 * flame_radius ^ 2)
			flame_material:SetEmissiveMultiplier(
				Color(
					1,
					1,
					1,
					luminance / (candle_color:GetLuminance() * render3d.EMISSIVE_REFERENCE_LUMINANCE)
				)
			)
		end

		update_candle()
		seg:Station("inside", Vec3(0, 0, 1.3), {"sealed: gallery.Goto another segment to leave"})

		commands.Add("calibration_lumen=number", function(value)
			lumen = value
			update_candle()
		end)

		commands.Add("calibration_emissive_lights=boolean", function(enabled)
			emissive_lights_room = enabled
			update_candle()
		end)

		commands.Add("calibration_eye=boolean", function(enabled)
			local look = import("goluwa/render3d/post/look.lua")

			for _, name in ipairs(look.eye_steps) do
				look.Override(name, enabled and (look.eye_settings[name] or {}) or false)
			end
		end)

		commands.Add("calibration_report", function()
			local previous = post_source.GetExposureTexture(true):Download()
			local current = post_source.GetExposureTexture():Download()
			local previous_exposure = previous:GetPixelFloat(0, 0)
			local _, _, previous_adapted = current:GetPixelFloat(0, 0)
			local exposure_value, metered_ev = current:GetPixelFloat(0, 0)
			local paper_white = pvars.Get("r_hdr_paper_white")
			local display_scale = math.min(2 ^ (previous_adapted - 3) / 64, 1) ^ exposure.Get("eye.viewer_adaptation")
			local scene = post_source.GetRawSceneSourceTexture():Download()
			local camera = render3d.GetCamera()
			local intensity = lumen / (4 * math.pi)
			print(
				(
					"candle: %.2f lm, %.2f cd, flame %.0f cd/m2"
				):format(lumen, intensity, lumen / (4 * math.pi ^ 2 * flame_radius ^ 2))
			)
			print(
				(
					"metered EV %.2f, exposure %.4g per cd/m2, paper white %d nits x viewer scale %.3f"
				):format(metered_ev, exposure_value, paper_white, display_scale)
			)
			local spots = {}

			for _, card in ipairs(cards) do
				list.insert(
					spots,
					{
						(
							"%s card (%.0f%%)"
						):format(card[1], card[2] * 100),
						card[2],
						Vec3(card[3], table_height, 0.18),
					}
				)
			end

			list.insert(
				spots,
				{
					(
						"back wall (%.0f%%)"
					):format(wall_albedo * 100),
					wall_albedo,
					Vec3(0, 1.3, -d / 2),
				}
			)

			for _, spot in ipairs(spots) do
				local offset = spot[3] - flame_position
				local distance = offset:GetLength()
				local normal_component = spot[1]:find("wall") and math.abs(offset.z) or math.abs(offset.y)
				local direct = intensity * normal_component / distance ^ 3 * spot[2] / math.pi
				local screen = camera:WorldPositionToScreen(seg.origin + spot[3], scene.width, scene.height, true)
				local r, g, b = scene:GetPixelFloat(math.floor(screen.x), math.floor(screen.y))
				local rendered = (0.2126 * r + 0.7152 * g + 0.0722 * b) * 32 / previous_exposure
				print(
					(
						"%-18s direct-light estimate %.4f cd/m2, rendered %.4f cd/m2 (with bounce), shown at %.3f nits"
					):format(spot[1], direct, rendered, rendered * exposure_value * paper_white * display_scale)
				)
			end
		end)
	end,
}
