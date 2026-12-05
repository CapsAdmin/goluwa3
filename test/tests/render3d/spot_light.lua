local T = import("test/environment.lua")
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

T.Test("Graphics render3d spot cutoff keeps the flux in the part of the cone it lets through", function()
	local ent = Entity.New{Name = "spot_cutoff_test"}
	ent:AddComponent("transform")
	local spot = ent:AddComponent("light_spot")
	spot:SetInnerCone(10)
	spot:SetOuterCone(30)
	local whole = spot:GetEmissionSolidAngle()
	spot:SetCutoff(true)
	T(spot:GetEmissionSolidAngle() / whole)["~"](0.5, 0.01)
	spot:SetCutoffAngle(-40)
	T(spot:GetEmissionSolidAngle() / whole)["<"](0.01)
	ent:Remove()
end)

local function wall_rows(draw, cutoff, lumen)
	test_scene.Reset{sun = {elevation = -40, azimuth = 0}}
	test_scene.Box{
		pos = Vec3(0, 2, -6),
		size = Vec3(20, 20, 0.2),
		material = test_scene.Matte(0.5),
	}
	local ent = Entity.New{Name = "spot_cutoff_light", Parent = test_scene.GetRoot()}
	ent:AddComponent("transform"):SetPosition(Vec3(0, 2, 0))
	local spot = ent:AddComponent("light_spot")
	spot:SetColor(Color(1, 1, 1, 1))
	spot:SetLumen(lumen or 2000)
	spot:SetInnerCone(10)
	spot:SetOuterCone(30)
	spot:SetCutoff(cutoff)
	spot:SetOcclusionMap(false)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetPosition(Vec3(0, 2, 0))
	camera:SetAngles{x = 0, y = 0, z = 0}

	for _ = 1, 90 do
		draw()
	end

	local scene = post_source.GetRawSceneSourceTexture():Download()
	local pre_exposure = post_source.GetExposureTexture(true):Download():GetPixelFloat(0, 0) / post_source.PRE_EXPOSURE_HEADROOM
	local x = math.floor(scene.width / 2)

	local function at(y)
		local r, g, b = scene:GetPixelFloat(x, math.floor(scene.height * y))
		return (r * 0.2126 + g * 0.7152 + b * 0.0722) / pre_exposure
	end

	local above, below = at(0.4), at(0.6)
	test_scene.Reset()
	return above, below
end

T.Test3D("Graphics render3d spot cutoff darkens above its plane and doubles the light below", function(draw)
	local passes = {}

	for i, path in ipairs(PASSES) do
		passes[i] = import(path)
	end

	render3d.Initialize{passes = passes}
	local ambient_above, ambient_below = wall_rows(draw, false, 0)
	local above, below = wall_rows(draw, false)
	local cut_above, cut_below = wall_rows(draw, true)
	T(above - ambient_above)[">"](0)
	T((cut_above - ambient_above) / (above - ambient_above))["<"](0.02)
	T((cut_below - ambient_below) / (below - ambient_below))["~"](2, 0.1)
end)

local function lens_luminance(draw, yaw, visible)
	test_scene.Reset{sun = {elevation = -40, azimuth = 0}}
	local ent = Entity.New{Name = "lens_light", Parent = test_scene.GetRoot()}
	ent:AddComponent("transform"):SetPosition(Vec3(0, 2, -6))
	ent.transform:SetRotation(QuatDeg3(0, yaw, 0))
	local spot = ent:AddComponent("light_spot")
	spot:SetInnerCone(20)
	spot:SetOuterCone(40)
	spot:SetLumen(1000 * spot:GetEmissionSolidAngle())
	spot:SetOcclusionMap(false)
	spot:SetVisible(visible)
	local material = test_scene.Matte(1)
	material:SetAlbedoAlphaIsEmissive(true)
	material:SetEmissiveMultiplier(Color(1, 1, 1, 1 / render3d.EMISSIVE_REFERENCE_LUMINANCE))
	material:SetEmissiveLight(spot)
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

T.Test3D("Graphics render3d a lens driven by a spot shows its intensity toward the viewer over its area", function(draw)
	local passes = {}

	for i, path in ipairs(PASSES) do
		passes[i] = import(path)
	end

	render3d.Initialize{passes = passes}
	local off = lens_luminance(draw, 180, false)
	local toward = lens_luminance(draw, 180, true)
	local away = lens_luminance(draw, 0, true)
	T(toward - off)["~"](1000, 50)
	T(math.abs(away - off))["<"](5)
end)
