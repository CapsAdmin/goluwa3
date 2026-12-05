local T = import("test/environment.lua")
local fs = import("goluwa/filesystem/fs.lua")
local ies = import("goluwa/render3d/lighting/ies.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local test_scene = import("goluwa/render3d/tools/test_scene.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local PASSES = {
	"goluwa/render3d/lighting/light_grid_pass.lua",
	"goluwa/render3d/gbuffer/pass.lua",
	"goluwa/render3d/lighting/pass.lua",
	"goluwa/render3d/post/blit_pass.lua",
}
local STREET_PROFILE = "addons/examples/ies/eoi_compass_crls_type3_2700k.ies"
local HEIGHT = 10
local CAMERA_HEIGHT = 40

local function floor_luminance(draw, visible, points)
	test_scene.Reset{sun = {elevation = -40, azimuth = 0}}
	test_scene.Ground{
		size = 200,
		material = Material.FromConfig{
			Color = Color(0.5, 0.5, 0.5, 1),
			Roughness = 1,
			Metallic = 0,
			SpecularMultiplier = 0,
			DiffuseRoughness = 0,
		},
	}
	local ent = Entity.New{Name = "ies_street_light", Parent = test_scene.GetRoot()}
	ent:AddComponent("transform"):SetPosition(Vec3(0, HEIGHT, 0))
	ent.transform:SetRotation(QuatDeg3(-90, 180, 0))
	local light = ent:AddComponent("light_point")
	light:SetProfile(STREET_PROFILE)
	light:SetLumen(ies.Load(STREET_PROFILE).lumens)
	light:SetRange(200)
	light:SetOcclusionMap(false)
	light:SetVisible(visible)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetPosition(Vec3(0, CAMERA_HEIGHT, 0))
	camera:SetAngles{x = math.rad(-90), y = 0, z = 0}

	for _ = 1, 30 do
		draw()
	end

	local scene = post_source.GetRawSceneSourceTexture():Download()
	local pre_exposure = post_source.GetExposureTexture(true):Download():GetPixelFloat(0, 0) / post_source.PRE_EXPOSURE_HEADROOM
	local span = 2 * CAMERA_HEIGHT * math.tan(math.rad(30))
	local values = {}

	for i, p in ipairs(points) do
		local r, g, b = scene:GetPixelFloat(
			math.floor((0.5 + p[1] / span) * scene.width),
			math.floor((0.5 + p[2] / span) * scene.height)
		)
		values[i] = (r * 0.2126 + g * 0.7152 + b * 0.0722) / pre_exposure
	end

	test_scene.Reset()
	return values
end

T.Test3D("Graphics render3d a street light's ies profile lights the road as measured", function(draw)
	local passes = {}

	for i, path in ipairs(PASSES) do
		passes[i] = import(path)
	end

	render3d.Initialize{passes = passes}
	local points = {{0, 0}, {8, 0}, {16, 0}, {-16, 0}, {0, 8}, {0, -8}}
	local off = floor_luminance(draw, false, points)
	local on = floor_luminance(draw, true, points)
	local data = ies.Parse(assert(fs.read_file(STREET_PROFILE)))
	local profile = ies.Load(STREET_PROFILE)
	local scale = profile.lumens / (profile.peak * profile.integral)

	for i, p in ipairs(points) do
		local x, z = p[1], p[2]
		local distance = math.sqrt(x * x + z * z + HEIGHT * HEIGHT)
		local gamma = math.deg(math.acos(HEIGHT / distance))
		local c = math.deg(math.atan2(x, z))
		local illuminance = ies.Intensity(data, gamma, c) * scale * (
				HEIGHT / distance
			) / (
				distance * distance
			)
		T(on[i] - off[i])["~"](illuminance * 0.5 / math.pi, illuminance * 0.5 / math.pi * 0.05)
	end
end)
