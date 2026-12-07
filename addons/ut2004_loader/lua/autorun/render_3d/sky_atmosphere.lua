local commands = import("goluwa/cli/commands.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local skybox_estimate = import("goluwa/render3d/sky/skybox_estimate.lua")
local ut_scene = import("lua/ut2004_loader/scene.lua")
local CLOUD_HEIGHT = 1500
local CLOUD_THICKNESS = 1200

-- like skybox_atmosphere for source maps: draws the loaded ut2004 map's painted sky into a cubemap, fits the air
-- to it for the map's sun and lays out engine clouds like it; feel above 0 also takes its colour into the sky
commands.Add("ut2004_sky_atmosphere=number[0]", function(feel)
	local largest

	for _, backdrop in pairs(ut_scene.backdrops or {}) do
		if not largest or backdrop:GetTriangleCount() > largest:GetTriangleCount() then
			largest = backdrop
		end
	end

	assert(largest and largest:GetTriangleCount() > 0, "the loaded map has no painted sky")
	local cube = largest:BuildCube()

	if feel > 0 then
		atmosphere.SetSkyboxTexture(cube)
		atmosphere.SetSkyboxBlend(0)
	end

	atmosphere.SetSkyboxFeel(feel)
	local result = skybox_estimate.Estimate(cube, weather.GetSunDirection())
	weather.SetAerosolVisibility(result.aerosol_visibility)
	local coverage = skybox_estimate.ApplyClouds(cube, result, CLOUD_HEIGHT, CLOUD_THICKNESS)
	logf(
		"ut2004_sky_atmosphere: aerosol visibility %.0f km, cloud coverage %.0f%%\n",
		result.aerosol_visibility / 1000,
		coverage * 100
	)
end)
