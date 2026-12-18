local T = import("test/environment.lua")
local ffi = require("ffi")
local render3d = import("goluwa/render3d/render3d.lua")
local Entity = import("goluwa/entities/entity.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local radiance_cache = import("goluwa/render3d/raytraced/radiance_cache.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")

local function gi_mean()
	local downloaded = gi.GetScreenTexture():Download()
	local sum = {0, 0, 0, 0}
	local count = 0

	for y = 0, downloaded.height - 1, 16 do
		for x = 0, downloaded.width - 1, 16 do
			local r, g, b, a = downloaded:GetPixelFloat(x, y)
			sum[1], sum[2], sum[3], sum[4] = sum[1] + r, sum[2] + g, sum[3] + b, sum[4] + a
			count = count + 1
		end
	end

	return sum[1] / count, sum[2] / count, sum[3] / count, sum[4] / count
end

T.Test3DHardwareRayTracing("Graphics render3d radiance_cache builds its probe passes and traces them", function(draw)
	local polygon3d = Polygon3D.New()
	shapes.BuildCube(polygon3d, 1)
	polygon3d:BuildBoundingBox()
	polygon3d:Upload()
	local created = {}
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/raytraced/radiance_cache_pass.lua"),
			import("goluwa/render3d/lighting/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}

	local function restore()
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
	end

	local ok, err = pcall(function()
		render3d.camera:SetPosition(Vec3(0, 4, 10))
		render3d.camera:SetAngles{x = -15, y = 0, z = 0}
		local ent = Entity.New{Name = "radiance_cache_box"}
		created[#created + 1] = ent
		ent:AddComponent("transform")
		ent.transform:SetPosition(Vec3(0, 0, 0))
		ent.transform:SetScale(Vec3(2, 2, 2))
		ent:AddComponent("visual")
		local p = Entity.New{Name = "radiance_cache_box_p", Parent = ent}
		created[#created + 1] = p
		p:AddComponent("transform")
		p:AddComponent("visual_primitive"):SetPolygon3D(polygon3d)
		p.visual_primitive:SetMaterial(Material.New{Color = Color(0.8, 0.8, 0.8, 1), Roughness = 0.9, MetallicMultiplier = 0})
		ent.visual:BuildAABB()
		T(render3d.IsPassEnabled("radiance_cache"))["=="](true)
		T(render3d.pipelines.radiance_cache_irradiance ~= nil)["=="](true)
		T(render3d.pipelines.radiance_cache_resolve == nil)["=="](true)
		T(gi.GetMode())["=="]("radiance_cache")
		T(gi.GetScreenTexture() == nil)["=="](true)

		for _ = 1, 4 do
			draw()
		end
	end)
	restore()

	if not ok then error(err, 0) end
end)

do
	local function use_radiance_cache()
		render3d.Initialize{
			passes = {
				import("goluwa/render3d/gbuffer/pass.lua"),
				import("goluwa/render3d/raytraced/radiance_cache_pass.lua"),
			},
		}
	end

	local function use_gi()
		render3d.Initialize{
			passes = {
				import("goluwa/render3d/gbuffer/pass.lua"),
				import("goluwa/render3d/raytraced/radiance_cache_pass.lua"),
				import("goluwa/render3d/raytraced/radiance_pass.lua"),
				import("goluwa/render3d/lighting/pass.lua"),
				import("goluwa/render3d/post/blit_pass.lua"),
			},
		}
	end

	local function restore()
		render3d.Initialize{
			passes = {
				import("goluwa/render3d/gbuffer/pass.lua"),
				import("goluwa/render3d/post/blit_pass.lua"),
			},
		}
	end

	local function add_slab(polygon3d, created, min, max)
		local ent = Entity.New{Name = "radiance_cache_slab"}
		created[#created + 1] = ent
		ent:AddComponent("transform")
		ent.transform:SetPosition((min + max) * 0.5)
		ent.transform:SetScale((max - min) * 0.5)
		ent:AddComponent("visual")
		local p = Entity.New{Name = "radiance_cache_slab_p", Parent = ent}
		p:AddComponent("transform")
		p:AddComponent("visual_primitive"):SetPolygon3D(polygon3d)
		p.visual_primitive:SetMaterial(Material.New{ColorMultiplier = Color(0.8, 0.8, 0.8, 1), MetallicMultiplier = 0})
		ent.visual:BuildAABB()
	end

	T.Test3DHardwareRayTracing("Graphics render3d radiance_cache rays hit scene geometry", function(draw)
		local polygon3d = Polygon3D.New()
		shapes.BuildCube(polygon3d, 1)
		polygon3d:BuildBoundingBox()
		polygon3d:Upload()
		local created = {}
		use_radiance_cache()
		render3d.camera:SetPosition(Vec3(0, 4, 10))
		add_slab(polygon3d, created, Vec3(-100, -1, -100), Vec3(100, 0, 100))
		local ok, err = pcall(function()
			draw()
			local state = radiance_cache.GetFrameState()
			local hits = ffi.cast(
				"float*",
				radiance_cache.GetRayHitBuffer():Map(0, radiance_cache.GetRayHitBuffer():GetSize())
			)
			local cascade = state.cascades[1]
			local height = 2 * cascade.spacing
			local probe = 0 + cascade.size.x * (2 + cascade.size.y * 0)

			for ray = 0, radiance_cache.GetUniformRays() - 1 do
				local _, dy = radiance_cache.GetRayDirection(ray, radiance_cache.GetUniformRays(), state.rotation)
				local hit_t = hits[(
					probe * (
						radiance_cache.RAYS_PER_PROBE + radiance_cache.EMITTER_SAMPLES
					) + ray
				) * 4]

				if dy < -0.1 then
					T(hit_t)["~"](height / -dy, 0.01 * height / -dy)
				elseif dy > 1e-3 then
					T(hit_t)["=="](-1)
				end
			end
		end)

		for _, e in ipairs(created) do
			e:Remove()
		end

		restore()
		polygon3d:Remove()

		if not ok then error(err, 0) end
	end)

	T.Test3DHardwareRayTracing("Graphics render3d radiance_cache rays skip moving instances until they settle", function(draw)
		local polygon3d = Polygon3D.New()
		shapes.BuildCube(polygon3d, 1)
		polygon3d:BuildBoundingBox()
		polygon3d:Upload()
		local created = {}
		use_radiance_cache()
		render3d.camera:SetPosition(Vec3(0, 4, 10))
		local floor = Entity.New{Name = "radiance_cache_moving_slab"}
		created[#created + 1] = floor
		floor:AddComponent("transform")
		floor.transform:SetPosition(Vec3(0, -0.5, 0))
		floor.transform:SetScale(Vec3(100, 0.5, 100))
		floor:AddComponent(
			"rigid_body",
			{
				MotionType = "kinematic",
				Shape = import("goluwa/physics/shapes/box.lua").New(Vec3(1, 1, 1)),
			}
		)
		floor:AddComponent("visual")
		local p = Entity.New{Name = "radiance_cache_moving_slab_p", Parent = floor}
		p:AddComponent("transform")
		p:AddComponent("visual_primitive"):SetPolygon3D(polygon3d)
		p.visual_primitive:SetMaterial(Material.New{ColorMultiplier = Color(0.8, 0.8, 0.8, 1), MetallicMultiplier = 0})
		floor.visual:BuildAABB()
		local ok, err = pcall(function()
			local function probe_hits()
				local state = radiance_cache.GetFrameState()
				local hits = ffi.cast(
					"float*",
					radiance_cache.GetRayHitBuffer():Map(0, radiance_cache.GetRayHitBuffer():GetSize())
				)
				local cascade = state.cascades[1]
				local probe = 0 + cascade.size.x * (2 + cascade.size.y * 0)
				local count = 0

				for ray = 0, radiance_cache.GetUniformRays() - 1 do
					if
						hits[(
							probe * (
								radiance_cache.RAYS_PER_PROBE + radiance_cache.EMITTER_SAMPLES
							) + ray
						) * 4] >= 0
					then
						count = count + 1
					end
				end

				return count
			end

			for _ = 1, 4 do
				draw()
			end

			T(probe_hits())["=="](0)
			import("goluwa/system.lua").SetFrameNumber(import("goluwa/system.lua").GetFrameNumber() + 40)

			for _ = 1, 4 do
				draw()
			end

			T(probe_hits() > radiance_cache.GetUniformRays() / 4)["=="](true)
		end)

		for _, e in ipairs(created) do
			e:Remove()
		end

		restore()
		polygon3d:Remove()

		if not ok then error(err, 0) end
	end)

	T.Slow(T.Test3DHardwareRayTracing, "Graphics render3d radiance_cache a room lit through a pinhole is as bright as its slow average", function(draw)
		local polygon3d = Polygon3D.New()
		shapes.BuildCube(polygon3d, 1)
		polygon3d:BuildBoundingBox()
		polygon3d:Upload()
		local created = {}
		use_gi()
		render3d.camera:SetPosition(Vec3(0, 2, 3))
		render3d.camera:SetAngles{x = 0, y = 0, z = 0}
		local gap = 0.1
		add_slab(polygon3d, created, Vec3(-30, -0.5, -30), Vec3(30, 0, 30))
		add_slab(polygon3d, created, Vec3(-6, 0, -6), Vec3(-5.6, 5, 6))
		add_slab(polygon3d, created, Vec3(5.6, 0, -6), Vec3(6, 5, 6))
		add_slab(polygon3d, created, Vec3(-5.6, 0, -6), Vec3(5.6, 5, -5.6))
		add_slab(polygon3d, created, Vec3(-5.6, 0, 5.6), Vec3(5.6, 5, 6))
		add_slab(polygon3d, created, Vec3(-6, 5, -6), Vec3(6, 5.4, -gap / 2))
		add_slab(polygon3d, created, Vec3(-6, 5, gap / 2), Vec3(6, 5.4, 6))
		add_slab(polygon3d, created, Vec3(-6, 5, -gap / 2), Vec3(-gap / 2, 5.4, gap / 2))
		add_slab(polygon3d, created, Vec3(gap / 2, 5, -gap / 2), Vec3(6, 5.4, gap / 2))
		local pvars = import("goluwa/cli/pvars.lua")

		local function gi_average()
			local sum = 0

			for _ = 1, 24 do
				for _ = 1, 5 do
					draw()
				end

				local r, g, b = gi_mean()
				sum = sum + r + g + b
			end

			return sum / 24
		end

		local hysteresis = pvars.Get("radiance_cache_hysteresis")
		local change_power = pvars.Get("radiance_cache_change_power")
		local ok, err = pcall(function()
			gi.ResetHistory()

			for _ = 1, 400 do
				draw()
			end

			pvars.SetSession("radiance_cache_hysteresis", 0.998)
			pvars.SetSession("radiance_cache_change_power", 1)

			for _ = 1, 900 do
				draw()
			end

			local slow = gi_average()
			pvars.SetSession("radiance_cache_hysteresis", hysteresis)
			pvars.SetSession("radiance_cache_change_power", change_power)

			for _ = 1, 60 do
				draw()
			end

			local default = gi_average()
			T(slow > 0)["=="](true)
			T(default >= slow * 0.7)["=="](true)
			T(default <= slow * 1.35)["=="](true)
		end)
		pvars.SetSession("radiance_cache_hysteresis", hysteresis)
		pvars.SetSession("radiance_cache_change_power", change_power)

		for _, e in ipairs(created) do
			if e:IsValid() then e:Remove() end
		end

		restore()
		polygon3d:Remove()

		if not ok then error(err, 0) end
	end)

	T.Test3DHardwareRayTracing("Graphics render3d radiance_cache small emitter is registered in the emitter buffer", function(draw)
		local polygon3d = Polygon3D.New()
		shapes.BuildCube(polygon3d, 1)
		polygon3d:BuildBoundingBox()
		polygon3d:Upload()
		local created = {}
		use_radiance_cache()
		render3d.camera:SetPosition(Vec3(0, 3, 2))
		render3d.camera:SetAngles{x = 0, y = 0, z = 0}
		add_slab(polygon3d, created, Vec3(-6, -3, -6), Vec3(6, 0, 6))
		add_slab(polygon3d, created, Vec3(-6, 0, -6), Vec3(-3, 6, 6))
		add_slab(polygon3d, created, Vec3(3, 0, -6), Vec3(6, 6, 6))
		add_slab(polygon3d, created, Vec3(-3, 0, -6), Vec3(3, 6, -3))
		add_slab(polygon3d, created, Vec3(-3, 0, 3), Vec3(3, 6, 6))
		add_slab(polygon3d, created, Vec3(-6, 6, -6), Vec3(6, 9, 6))
		local emitter = Entity.New{Name = "radiance_cache_test_emitter"}
		created[#created + 1] = emitter
		emitter:AddComponent("transform")
		emitter.transform:SetPosition(Vec3(0, 1.5, 2.3))
		emitter.transform:SetScale(Vec3(0.05, 0.05, 0.05))
		emitter:AddComponent("visual")
		local p = Entity.New{Name = "radiance_cache_test_emitter_p", Parent = emitter}
		p:AddComponent("transform")
		p:AddComponent("visual_primitive"):SetPolygon3D(polygon3d)
		p.visual_primitive:SetMaterial(
			Material.New{
				ColorMultiplier = Color(1, 1, 1, 1),
				MetallicMultiplier = 0,
				AlbedoAlphaIsEmissive = true,
				EmissiveMultiplier = Color(1, 1, 1, 30),
			}
		)
		emitter.visual:BuildAABB()

		local function settle(position, draws)
			emitter.transform:SetPosition(position)
			radiance_cache.ResetHistory()

			for _ = 1, draws do
				draw()
			end
		end

		local ok, err = pcall(function()
			local outside = Vec3(0, 1.5, -1000)
			settle(outside, 6)
			local version = scene_emitters.GetActive().version
			settle(Vec3(0, 1.5, 2.3), 3)
			local emitters = scene_emitters.GetActive()
			T(emitters.version)["=="](version)
			local weight, count = scene_emitters.ReadBackHeader()
			T(emitters.count)["=="](12)
			T(count)["=="](12)
			T(weight / render3d.EMISSIVE_REFERENCE_LUMINANCE)["~"](6 * 0.01 * 30, 1e-3)
		end)

		for _, e in ipairs(created) do
			if e:IsValid() then e:Remove() end
		end

		restore()
		polygon3d:Remove()

		if not ok then error(err, 0) end
	end)
end

T.Test3DRayTracing("Graphics render3d radiance_cache material buffer marks materials without an albedo texture", function(draw)
	local ffi = require("ffi")
	local polygon3d = Polygon3D.New()
	shapes.BuildCube(polygon3d, 1)
	polygon3d:BuildBoundingBox()
	polygon3d:Upload()
	local material = Material.New{ColorMultiplier = Color(0.25, 0.5, 0.75, 1)}
	local ent = Entity.New{Name = "radiance_cache_material_box"}
	ent:AddComponent("transform")
	ent:AddComponent("visual")
	local p = Entity.New{Name = "radiance_cache_material_box_p", Parent = ent}
	p:AddComponent("transform")
	p:AddComponent("visual_primitive"):SetPolygon3D(polygon3d)
	p.visual_primitive:SetMaterial(material)
	ent.visual:BuildAABB()
	local ok, err = pcall(function()
		local id = import("goluwa/render3d/scene/materials.lua").GetID(material)
		local releases = 0
		local released = {}
		local pipeline = {
			GetTextureIndex = function()
				return 7
			end,
			GetTextureIndexReleases = function()
				return releases
			end,
			GetReleasedTexture = function(_, serial)
				return released[serial]
			end,
		}
		local buffer = ray_materials.WriteMaterialBuffer(pipeline)
		local entry = ray_materials.GetMaterialEntries(buffer) + id
		T(entry.albedo[2])["=="](0.75)
		T(entry.albedo_tex)["=="](-1)
		T(entry.metallic)["=="](1)
		T(entry.metallic_tex)["=="](-1)
		material:SetMetallicMultiplier(0.5)
		ray_materials.WriteMaterialBuffer(pipeline)
		T(entry.metallic)["=="](0.5)
		T(entry.roughness)["=="](1)
		T(entry.roughness_tex)["=="](-1)
		material:SetRoughnessMultiplier(0.25)
		ray_materials.WriteMaterialBuffer(pipeline)
		T(entry.roughness)["=="](0.25)
		entry.double_sided = 99
		T(ray_materials.WriteMaterialBuffer(pipeline) == buffer)["=="](true)
		T(entry.double_sided)["=="](99)
		material:SetColorMultiplier(Color(1, 0.5, 0.125, 1))
		ray_materials.WriteMaterialBuffer(pipeline)
		T(entry.albedo[2])["=="](0.125)
		T(entry.double_sided)["=="](0)
		entry.double_sided = 99
		releases = releases + 1
		released[releases] = {}
		ray_materials.WriteMaterialBuffer(pipeline)
		T(entry.double_sided)["=="](99)
		releases = releases + 1
		released[releases] = false
		ray_materials.WriteMaterialBuffer(pipeline)
		T(entry.double_sided)["=="](0)
	end)
	ent:Remove()
	polygon3d:Remove()

	if not ok then error(err, 0) end
end)

T.Test3DRayTracing("Graphics render3d radiance_cache material buffer carries media and the water volumes in its optical prefix", function(draw)
	local materials = import("goluwa/render3d/scene/materials.lua")
	local previous_ocean_enabled = render3d.IsOceanEnabled()
	local previous_fog_visibility = atmosphere.GetGroundFogVisibility()
	render3d.SetOceanEnabled(false)
	atmosphere.SetGroundFogVisibility(3000)
	local material = Material.New{Medium = "ice", MediumDensity = 2}
	local volume = Entity.New{
		Name = "radiance_cache_water_volume",
		transform = {Position = Vec3(0, 1, 0)},
		water_volume = {Size = Vec3(4, 2, 6), Medium = "lake"},
	}
	local fog = Entity.New{
		Name = "radiance_cache_fog_volume",
		transform = {Position = Vec3(0, 1, 0)},
		fluid_volume = {
			Simulation = "procedural",
			Fill = 1,
			Resolution = 32,
			Floor = false,
			Obstacles = false,
			Size = Vec3(8, 4, 8),
			Medium = "smoke",
			Density = 0.5,
			HeightFalloff = 3,
			EdgeSoftness = 1,
		},
	}
	local ok, err = pcall(function()
		local id = materials.GetID(material)
		local pipeline = {
			GetTextureIndex = function()
				return 7
			end,
			GetTextureIndexReleases = function()
				return 0
			end,
		}
		local system = import("goluwa/system.lua")
		system.SetFrameNumber(system.GetFrameNumber() + 1)
		local buffer = ray_materials.WriteMaterialBuffer(pipeline)
		local entries = ray_materials.GetMaterialEntries(buffer)
		local entry = entries[id]
		T(entry.medium_extinction[0])["~"](0.19 * 2, 1e-5)
		T(entry.medium_scattering[1])["~"](2, 1e-5)
		T(entry.medium_g)["~"](0.8, 1e-5)
		T(entry.medium_porous_scattering[2])["~"](300, 1e-3)
		local header, volumes = ray_materials.GetOpticalVolumes(buffer)
		T(header.media)["=="](1)
		T(volumes[header.water_first].shape[0])["=="](2)
		T(volumes[header.water_first].shape[1])["=="](2)
		T(volumes[header.water_first].shape[2])["=="](3)
		local wave_length, wave_bound = volume.water_volume:GetWindWaves(atmosphere.GetWind())
		T(volumes[header.water_first].wave)["~"](wave_bound, 1e-6)
		T(volumes[header.water_first].wave_length)["~"](wave_length, 1e-6)
		T(volumes[header.water_first].ior)["~"](1.333, 1e-6)
		T(volumes[header.water_first].extinction[0])["~"](0.5 + 0.00114 + 0.025, 1e-5)
		T(volumes[header.water_first].kind)["=="](0)
		T(header.water_first)["=="](1)
		T(volumes[0].kind)["=="](3)
		T(volumes[0].falloff)["~"](atmosphere.ground_fog_scale_height / atmosphere.METERS_TO_UNITS, 1e-2)
		T(volumes[0].shape[1])["~"](
			(
					atmosphere.GetGroundFogTopAltitude() - atmosphere.SEA_LEVEL_HEIGHT - atmosphere.GROUND_FOG_TOP_SOFTNESS / 2
				) / atmosphere.METERS_TO_UNITS,
			1e-2
		)
		T(header.layer)["=="](0)
		T(volumes[0].extinction[0] > 0)["=="](true)
		T(volumes[0].scattering[0] > 0)["=="](true)
		T(header.water_count)["=="](1)
		T(header.fog_first)["=="](header.water_first + 1)
		T(header.fog_count)["=="](1)
		T(header.volumes)["=="](header.fog_first + 1)
		T(volumes[header.water_first].surface_y)["~"](1, 1e-6)
		T(volumes[header.water_first].closed)["=="](1)
		T(volumes[header.water_first].absorption[0])["~"](0.5, 1e-6)
		T(volumes[header.fog_first].softness)["=="](1)
		T(volumes[header.fog_first].scattering[0])["~"](0.45 * 0.5, 1e-6)
		T(volumes[header.fog_first].g)["~"](0.4, 1e-6)
		T(volumes[header.fog_first].kind)["=="](1)
		T(volumes[header.fog_first].shape[1])["=="](2)
		T(volumes[header.fog_first].falloff)["=="](3)
		T(volumes[header.fog_first].extinction[0])["~"](0.5 * (0.55 + 0.45), 1e-5)
		T(ray_materials.HasVolumes())["=="](true)
		T(ray_materials.HasDirectTint())["=="](true)
	end)
	volume:Remove()
	fog:Remove()
	atmosphere.SetGroundFogVisibility(previous_fog_visibility)
	render3d.SetOceanEnabled(previous_ocean_enabled)

	if not ok then error(err, 0) end
end)

return T
