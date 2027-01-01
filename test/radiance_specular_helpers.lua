local render3d = import("goluwa/render3d/render3d.lua")
local Entity = import("goluwa/entities/entity.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local path_trace = import("goluwa/render3d/raytraced/path_trace.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local pvars = import("goluwa/cli/pvars.lua")
local radiance_specular_helpers = {}
local PASSES = {
	"goluwa/render3d/gbuffer/pass.lua",
	"goluwa/render3d/raytraced/world_cache_pass.lua",
	"goluwa/render3d/raytraced/radiance_pass.lua",
	"goluwa/render3d/lighting/pass.lua",
	"goluwa/render3d/raytraced/path_trace_pass.lua",
	"goluwa/render3d/post/blit_pass.lua",
}

function radiance_specular_helpers.AddBox(polygon3d, created, min, max, material)
	local ent = Entity.New{Name = "radiance_specular_box"}
	created[#created + 1] = ent
	ent:AddComponent("transform")
	ent.transform:SetPosition((min + max) * 0.5)
	ent.transform:SetScale((max - min) * 0.5)
	ent:AddComponent("visual")
	local p = Entity.New{Name = "radiance_specular_box_p", Parent = ent}
	p:AddComponent("transform")
	p:AddComponent("visual_primitive"):SetPolygon3D(polygon3d)
	p.visual_primitive:SetMaterial(material)
	ent.visual:BuildAABB()
	return ent
end

function radiance_specular_helpers.Measure(draw, roughness, metallic, frames, build)
	local settings = {
		-- none of the passes here draws fog, so the paths must not go through any either
		path_trace_fog = false,
		r_pass_path_trace = true,
		path_trace_bounces = 2,
		path_trace_view = "path",
		screen_space_shadows = false,
	}
	-- the floors lie at sea level, where the waves would flood them after a while
	render3d.SetOceanEnabled(false)
	local saved = {}

	for key, value in pairs(settings) do
		saved[key] = pvars.Get(key)
		pvars.SetSession(key, value)
	end

	local polygon3d = Polygon3D.New()
	shapes.BuildCube(polygon3d, 1)
	polygon3d:BuildBoundingBox()
	polygon3d:Upload()
	local created = {}
	local modules = {}

	for i, path in ipairs(PASSES) do
		modules[i] = import(path)
	end

	render3d.Initialize{passes = modules}
	local result
	local ok, err = pcall(function()
		if build then
			build(polygon3d, created)

			for _ = 1, frames do
				draw()
			end

			result = path_trace.Compare(2)
			return
		end

		render3d.camera:SetPosition(Vec3(0, 3, 9))
		render3d.camera:SetAngles{x = math.rad(-18), y = 0, z = 0}
		radiance_specular_helpers.AddBox(
			polygon3d,
			created,
			Vec3(-60, -1, -60),
			Vec3(60, 0, 60),
			Material.New{
				ColorMultiplier = Color(0.8, 0.8, 0.8, 1),
				RoughnessMultiplier = roughness,
				MetallicMultiplier = metallic,
			}
		)
		radiance_specular_helpers.AddBox(
			polygon3d,
			created,
			Vec3(-4, 0, -6),
			Vec3(-2, 3, -4),
			Material.New{ColorMultiplier = Color(0.9, 0.15, 0.1, 1), MetallicMultiplier = 0}
		)
		radiance_specular_helpers.AddBox(
			polygon3d,
			created,
			Vec3(1, 0, -7),
			Vec3(3.5, 2, -5),
			Material.New{ColorMultiplier = Color(0.1, 0.4, 0.9, 1), MetallicMultiplier = 0}
		)
		local sun = Entity.New{
			Name = "radiance_specular_sun",
			transform = {},
			light_sun = {Color = Color(1, 0.95, 0.9), Lux = 100000},
		}
		sun.transform:SetRotation(weather.GetSunRotationFromDirection(Vec3(0.3, 0.6, 0.5):GetNormalized()))
		created[#created + 1] = sun

		for _ = 1, frames do
			draw()
		end

		result = path_trace.Compare(2)
	end)

	for _, e in ipairs(created) do
		if e:IsValid() then e:Remove() end
	end

	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}
	polygon3d:Remove()

	for key, value in pairs(saved) do
		pvars.SetSession(key, value)
	end

	if not ok then error(err, 0) end

	return result
end

return radiance_specular_helpers
