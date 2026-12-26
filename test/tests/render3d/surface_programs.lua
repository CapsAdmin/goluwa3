local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local readiness = import("goluwa/readiness.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local surface_programs = import("goluwa/render3d/material/surface_programs.lua")
local Material = import("goluwa/render3d/material/material.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local test_scene = import("goluwa/render3d/tools/test_scene.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local PASSES = {
	"goluwa/render3d/lighting/light_grid_pass.lua",
	"goluwa/render3d/gbuffer/pass.lua",
	"goluwa/render3d/lighting/pass.lua",
	"goluwa/render3d/post/blit_pass.lua",
}

T.Test3D("a surface program with params draws what it writes", function(draw)
	local passes = {}

	for i, path in ipairs(PASSES) do
		passes[i] = import(path)
	end

	render3d.Initialize{passes = passes}
	test_scene.Reset{sun = {elevation = -30, azimuth = 0}}
	local material = Material.New{DoubleSided = true}
	material:SetSurfaceProgram(
		surface_programs.Register(
			"surface program test",
			[[
				void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {
					r.albedo = float3(0.0);
					r.emissive = uv.x < 0.5 ? sp_param(0).rgb : sp_param(1).rgb;
				}
			]],
			"test"
		)
	)
	local buffer, low, high = surface_programs.CreateParams{{0, 50, 0, 0}, {50, 0, 0, 0}}
	material:SetSurfaceProgramParamsLow(low)
	material:SetSurfaceProgramParamsHigh(high)
	local mesh = MeshBuilder.New()
	mesh:Box(0, 0, 0, 2, 2, 0.1, 0, 1)
	local entity = Entity.New{Name = "surface_program_test"}
	entity:AddComponent("transform")
	entity:AddComponent("visual")
	entity.visual:CreatePrimitiveEntity(mesh:Build(), material, "surface_program_test_primitive")
	entity.visual:BuildAABB()
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(50))
	camera:SetPosition(Vec3(0, 0, 3))
	camera:SetAngles{x = 0, y = 0, z = 0}

	for _ = 1, 8 do
		draw()
	end

	while #readiness.GetBusy() > 0 do
		draw()
	end

	for _ = 1, 4 do
		draw()
	end

	local scene = post_source.GetRawSceneSourceTexture():Download()
	local green, red = 0, 0

	for x = 8, scene.width - 8, 8 do
		local r, g = scene:GetPixelFloat(x, math.floor(scene.height / 2))

		if g > r * 4 then green = green + 1 end

		if r > g * 4 then red = red + 1 end
	end

	entity:Remove()
	test_scene.Reset()
	T(buffer ~= nil)["=="](true)
	T(green > 5)["=="](true)
	T(red > 5)["=="](true)
end)
