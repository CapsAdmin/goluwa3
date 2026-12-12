local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local test_scene = import("goluwa/render3d/tools/test_scene.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local PASSES = {
	"goluwa/render3d/lighting/light_grid_pass.lua",
	"goluwa/render3d/gbuffer/pass.lua",
	"goluwa/render3d/lighting/pass.lua",
	"goluwa/render3d/aa/taa_pass.lua",
	"goluwa/render3d/post/blit_pass.lua",
}

local function luminance(texture, x, y)
	local r, g, b = texture:GetPixelFloat(x, y)
	return r * 0.2126 + g * 0.7152 + b * 0.0722
end

T.Test3D("Graphics render3d taa keeps the sun disc filled and its surroundings free of dark and hot pixels", function(draw)
	local passes = {}

	for i, path in ipairs(PASSES) do
		passes[i] = import(path)
	end

	render3d.Initialize{passes = passes}
	local elevation = 25
	test_scene.Reset{sun = {elevation = elevation, azimuth = 0}}
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(20))
	camera:SetPosition(Vec3(0, 3, 0))
	camera:SetAngles{x = math.rad(elevation), y = 0, z = 0}

	for _ = 1, 40 do
		draw()
	end

	local scene = render3d.GetSceneColor("effects_post"):Download()
	local cx, cy = math.floor(scene.width / 2), math.floor(scene.height / 2)
	local sky = luminance(scene, cx + 200, cy + 200)
	local disc_max = 0
	local dark, hot = 0, 0

	for y = cy - 30, cy + 30 do
		for x = cx - 30, cx + 30 do
			local v = luminance(scene, x, y)
			disc_max = math.max(disc_max, v)
			local distance = math.sqrt((x - cx) ^ 2 + (y - cy) ^ 2)

			if v < sky * 0.5 then dark = dark + 1 end

			if distance > 14 and v > sky * 20 then hot = hot + 1 end
		end
	end

	test_scene.Reset()
	T(disc_max > sky * 20)["=="](true)
	T(dark)["=="](0)
	T(hot)["=="](0)
end)

T.Test3D("Graphics render3d taa follows a reactive surface whose emission flips every frame", function(draw)
	local Material = import("goluwa/render3d/material/material.lua")
	local Color = import("goluwa/structs/color.lua")
	local passes = {}

	for i, path in ipairs(PASSES) do
		passes[i] = import(path)
	end

	render3d.Initialize{passes = passes}
	test_scene.Reset{sun = {elevation = 30, azimuth = 0}}
	local material = Material.FromConfig{
		Color = Color(1, 1, 1, 1),
		AlbedoAlphaIsEmissive = true,
		EmissiveMultiplier = Color(1, 1, 1, 50),
		Reactive = 1,
	}
	test_scene.Box{
		name = "reactive_panel",
		pos = Vec3(0, 3, -4),
		size = Vec3(4, 4, 0.1),
		material = material,
	}
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(40))
	camera:SetPosition(Vec3(0, 3, 0))
	camera:SetAngles{x = 0, y = 0, z = 0}
	local bright, dark

	for i = 1, 40 do
		local lit = i % 2 == 0
		material:SetEmissiveMultiplier(Color(1, 1, 1, lit and 50 or 0))
		draw()

		if i > 36 then
			local scene = render3d.GetSceneColor("effects_post"):Download()
			local value = luminance(scene, math.floor(scene.width / 2), math.floor(scene.height / 2))

			if lit then bright = value else dark = value end
		end
	end

	test_scene.Reset()
	T(dark < bright * 0.1)["=="](true)
end)

T.Test3D("Graphics render3d taa keeps the edges of a still reactive surface steady", function(draw)
	local Material = import("goluwa/render3d/material/material.lua")
	local Color = import("goluwa/structs/color.lua")
	local Quat = import("goluwa/structs/quat.lua")
	local passes = {}

	for i, path in ipairs(PASSES) do
		passes[i] = import(path)
	end

	render3d.Initialize{passes = passes}
	test_scene.Reset{sun = {elevation = 30, azimuth = 0}}
	local material = Material.FromConfig{
		Color = Color(1, 1, 1, 1),
		AlbedoAlphaIsEmissive = true,
		EmissiveMultiplier = Color(1, 1, 1, 20),
		Reactive = 1,
	}

	for i = 1, 8 do
		test_scene.Box{
			name = "reactive_bar" .. i,
			pos = Vec3(-3.5 + i * 0.8, 3, -6),
			rotation = Quat():SetAngles(Deg3(0, 0, 7)),
			size = Vec3(0.12, 3, 0.1),
			material = material,
		}
	end

	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(40))
	camera:SetPosition(Vec3(0, 3, 0))
	camera:SetAngles{x = 0, y = 0, z = 0}
	local previous
	local flicker, level = 0, 0

	for i = 1, 40 do
		draw()

		if i > 30 then
			local scene = render3d.GetSceneColor("effects_post"):Download()
			local current = {}
			local cx, cy = math.floor(scene.width / 2), math.floor(scene.height / 2)

			for y = cy - 60, cy + 60, 4 do
				for x = cx - 200, cx + 200 do
					current[#current + 1] = luminance(scene, x, y)
				end
			end

			if previous then
				for j, v in ipairs(current) do
					flicker = flicker + math.abs(v - previous[j])
					level = level + v
				end
			end

			previous = current
		end
	end

	test_scene.Reset()
	T(flicker / level < 0.004)["=="](true)
end)
