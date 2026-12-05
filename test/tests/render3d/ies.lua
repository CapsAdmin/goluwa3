local T = import("test/environment.lua")
local fs = import("goluwa/filesystem/fs.lua")
local ies = import("goluwa/render3d/lighting/ies.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local test_scene = import("goluwa/render3d/tools/test_scene.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local PASSES = {
	"goluwa/render3d/lighting/light_grid_pass.lua",
	"goluwa/render3d/gbuffer/pass.lua",
	"goluwa/render3d/lighting/pass.lua",
	"goluwa/render3d/post/blit_pass.lua",
}

local function lambertian_downlight(horizontal, scale_of)
	local vertical = {}

	for gamma = 0, 90, 5 do
		vertical[#vertical + 1] = gamma
	end

	local rows = {}

	for _, c in ipairs(horizontal) do
		local row = {}

		for _, gamma in ipairs(vertical) do
			row[#row + 1] = string.format("%.4f", 1000 * math.cos(math.rad(gamma)) * (scale_of and scale_of(c) or 1))
		end

		rows[#rows + 1] = table.concat(row, " ")
	end

	return table.concat(
		{
			"IESNA:LM-63-2002",
			"[TEST] lambertian downlight",
			"TILT=NONE",
			string.format("1 -1 1.0 %d %d 1 2 -0.2 -0.2 0.0", #vertical, #horizontal),
			"1.0 1.0 10",
			table.concat(vertical, " "),
			table.concat(horizontal, " "),
			table.concat(rows, "\n"),
		},
		"\n"
	)
end

T.Test("Graphics render3d ies profile integrates to its lumens and folds its symmetry", function()
	local profile = ies.Build(ies.Parse(lambertian_downlight{0}))
	T(profile.lumens)["~"](1000 * math.pi, 1000 * math.pi * 0.01)
	T(profile:Sample(0, 0))["~"](1, 0.01)
	T(profile:Sample(60, 123))["~"](0.5, 0.01)
	T(profile:Sample(120, 0))["~"](0, 0.001)
	T(profile.opening_area)["~"](math.pi * 0.01, 1e-4)
	local data = ies.Parse(lambertian_downlight({0, 90, 180}, function(c)
		return c == 90 and 2 or 1
	end))
	T(ies.Intensity(data, 45, 270))["~"](ies.Intensity(data, 45, 90), 1e-6)
	T(ies.Intensity(data, 45, 90) / ies.Intensity(data, 45, 0))["~"](2, 1e-6)
	local bilateral = ies.Build(data)
	T(bilateral:Sample(45, 270))["~"](bilateral:Sample(45, 90), 1e-4)
	T(bilateral:Sample(45, 90) / bilateral:Sample(45, 0))["~"](2, 0.06)
end)

local function lens_luminance(draw, path, pitch)
	test_scene.Reset{sun = {elevation = -40, azimuth = 0}}
	local ent = Entity.New{Name = "ies_light", Parent = test_scene.GetRoot()}
	ent:AddComponent("transform"):SetPosition(Vec3(0, 2, -6))
	ent.transform:SetRotation(QuatDeg3(pitch, 180, 0))
	local light = ent:AddComponent("light_point")
	light:SetProfile(path)
	light:SetLumen(1000 * math.pi)
	light:SetOcclusionMap(false)
	local material = test_scene.Matte(1)
	material:SetAlbedoAlphaIsEmissive(true)
	material:SetEmissiveMultiplier(Color(1, 1, 1, 1 / render3d.EMISSIVE_REFERENCE_LUMINANCE))
	material:SetEmissiveLight(light)
	test_scene.Box{pos = Vec3(0, 2, -6), size = Vec3(1, 1, 0.1), material = material}
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(30))
	camera:SetPosition(Vec3(0, 2, 0))
	camera:SetAngles{x = 0, y = 0, z = 0}

	for _ = 1, 30 do
		draw()
	end

	local scene = post_source.GetRawSceneSourceTexture():Download()
	local pre_exposure = post_source.GetExposureTexture(true):Download():GetPixelFloat(0, 0) / post_source.PRE_EXPOSURE_HEADROOM
	local r, g, b = scene:GetPixelFloat(math.floor(scene.width / 2), math.floor(scene.height / 2))
	test_scene.Reset()
	return (r * 0.2126 + g * 0.7152 + b * 0.0722) / pre_exposure
end

T.Test3D("Graphics render3d a light's ies profile sets its intensity by direction", function(draw)
	local passes = {}

	for i, path in ipairs(PASSES) do
		passes[i] = import(path)
	end

	render3d.Initialize{passes = passes}
	local path = os.tmpname() .. ".ies"
	assert(fs.write_file(path, lambertian_downlight{0}))
	local behind = lens_luminance(draw, path, 180)
	local on_axis = lens_luminance(draw, path, 0)
	local tilted = lens_luminance(draw, path, 60)
	T(on_axis - behind)["~"](1000, 50)
	T(tilted - behind)["~"](500, 30)
end)
