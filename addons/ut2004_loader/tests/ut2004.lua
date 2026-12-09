local T = import("test/environment.lua")
local units = import("lua/ut2004_loader/units.lua")
local game = import("lua/ut2004_loader/game.lua")
local ut_scene = import("lua/ut2004_loader/scene.lua")
local model = import("lua/ut2004_loader/model.lua")
local static_mesh = import("lua/ut2004_loader/static_mesh.lua")
local ut_material = import("lua/ut2004_loader/material.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")

T.Test("ut2004 rotator yaw of a quarter turn faces unreal +y, which is engine +x", function()
	local t = units.ToEngineTransform(
		units.ActorTransform{
			Location = {x = 100, y = 200, z = 300},
			Rotation = {pitch = 0, yaw = 16384, roll = 0},
		}
	)
	T(t.position.x)["~"](200 * units.SCALE)
	T(t.position.z)["~"](-100 * units.SCALE)
	T(t.rotation:GetForward().x)["~"](1)
end)

T.Test("ut2004 PrePivot is subtracted in the scaled and rotated frame", function()
	local m = units.ActorTransform{
		Location = {x = 0, y = 0, z = 0},
		Rotation = {pitch = 0, yaw = 16384, roll = 0},
		DrawScale = 2,
		PrePivot = {x = 10, y = 0, z = 0},
	}
	T(m[4][1])["~"](0)
	T(m[4][2])["~"](-20)
end)

local function front_facing_ratio(submeshes)
	local front, back = 0, 0

	for _, s in ipairs(submeshes) do
		for i = 0, s.index_count - 3, 3 do
			local a, b, c = s.vertices[s.indices[i]], s.vertices[s.indices[i + 1]], s.vertices[s.indices[i + 2]]
			local x1, y1, z1 = b.position[0] - a.position[0], b.position[1] - a.position[1], b.position[2] - a.position[2]
			local x2, y2, z2 = c.position[0] - a.position[0], c.position[1] - a.position[1], c.position[2] - a.position[2]
			-- engine front faces have cross(b - a, c - a) against the normal (see shapes.BuildPlane)
			local d = (
					y1 * z2 - z1 * y2
				) * a.normal[0] + (
					z1 * x2 - x1 * z2
				) * a.normal[1] + (
					x1 * y2 - y1 * x2
				) * a.normal[2]

			if d < 0 then front = front + 1 elseif d > 0 then back = back + 1 end
		end
	end

	return front / math.max(front + back, 1)
end

T.Test("ut2004 DM-Rankin level, bsp, static meshes and materials decode", function()
	if not game.FindMap("DM-Rankin") then
		return T.Unavailable("Unreal Tournament 2004 is not installed")
	end

	local pkg = game.LoadPackage("DM-Rankin")
	local level = ut_scene.ReadLevel(pkg)
	T(#level.actors)[">"](1000)
	T(level.model.object_name)["=="]("Model1")
	local bsp = model.Read(pkg, level.model)
	T(bsp.node_count)["=="](2814)
	T(bsp.surf_count)["=="](1650)
	T(front_facing_ratio(model.BuildSubmeshes(bsp, function()
		return 256, 256
	end)))[">"](0.98)
	local meshes = 0

	for _, export in ipairs(level.actors) do
		local props = pkg:ReadExport(export)

		if export.class_name == "StaticMeshActor" and props.StaticMesh then
			local mesh_pkg, mesh_export = game.ResolveObject(pkg, props.StaticMesh)
			local mesh = static_mesh.Read(mesh_pkg, mesh_export)
			T(front_facing_ratio(static_mesh.BuildSubmeshes(mesh)))[">"](0.98)
			T(#mesh.materials)[">="](#mesh.sections)
			meshes = meshes + 1

			if meshes >= 20 then break end
		end
	end

	T(meshes)["=="](20)
	local desc = ut_material.Describe(game.ResolveObject(pkg, bsp.surfs[0].material))
	T(desc.texture ~= nil)["=="](true)
	local decoded = ut_texture.Decode(desc.texture.pkg, desc.texture.export)
	T(decoded.width)["=="](desc.usize)
	T(decoded.mip_info[#decoded.mip_info].offset + decoded.mip_info[#decoded.mip_info].size)["=="](decoded.data_size)
end)

T.Test("ut2004 struct arrays with a short stored size are read to their end", function()
	if not game.FindMap("ONS-Adara") then
		return T.Unavailable("Unreal Tournament 2004 is not installed")
	end

	local pkg = game.LoadPackage("ONS-Adara")

	for _, export in ipairs(pkg:FindExports("ONSPowerLinkOfficialSetup")) do
		T(pkg:ReadExport(export).Location ~= nil)["=="](true)
	end
end)

T.Test("ut2004 a one element struct array a byte short leaves the static mesh data aligned", function()
	if not game.FindMap("AS-Junkyard") then
		return T.Unavailable("Unreal Tournament 2004 is not installed")
	end

	local pkg = game.LoadPackage("AS-Junkyard")
	local mesh = static_mesh.Read(pkg, pkg:FindExport("vehiclespawn", "StaticMesh"))
	T(#mesh.sections)["=="](1)
	T(#static_mesh.BuildSubmeshes(mesh))["=="](1)
end)

T.Test("ut2004 ONS-Torlan terrain heights, holes and layers", function()
	if not game.FindMap("ONS-Torlan") then
		return T.Unavailable("Unreal Tournament 2004 is not installed")
	end

	local terrain = import("lua/ut2004_loader/terrain.lua")
	local pkg = game.LoadPackage("ONS-Torlan")
	local t = terrain.Read(pkg, pkg:FindExports("TerrainInfo")[1])
	T(t.width)["=="](128)
	T(#t.layers)["=="](7)
	T(t.visibility ~= nil)["=="](true)
	local starts = pkg:FindExports("PlayerStart")
	local on_ground = 0

	for _, export in ipairs(starts) do
		local p = pkg:ReadExport(export).Location
		local x = math.floor((p.x - t.location.x) / t.scale.x + t.width / 2 + 0.5)
		local y = math.floor((p.y - t.location.y) / t.scale.y + t.height / 2 + 0.5)
		local above = p.z - terrain.GetHeight(t, x, y)

		if above > 0 and above < 100 then on_ground = on_ground + 1 end
	end

	T(on_ground)[">="](#starts * 0.75)
end)

T.Test("ut2004 shaders and combiners describe their masks as expressions", function()
	if not game.FindMap("DM-Rankin") then
		return T.Unavailable("Unreal Tournament 2004 is not installed")
	end

	local pkg = game.LoadPackage("Phobos2_cp")
	local desc = ut_material.Describe(pkg, pkg:FindExportByPath("HardwareSkins.cp_rustceiling1shad", "Shader"))
	T(desc.node.texture ~= nil)["=="](true)
	T(desc.specular)["=="](true)
	T(desc.specular_mask ~= nil)["=="](true)
	T(desc.emissive ~= nil)["=="](true)
	T(desc.emissive_mask ~= nil)["=="](true)
	pkg = game.LoadPackage("SC_Froth")
	desc = ut_material.Describe(pkg, pkg:FindExportByPath("Combiner2", "Combiner"))
	T(desc.node.combine)["=="](5)
	T(desc.node.mask ~= nil)["=="](true)
	T(desc.texture ~= nil)["=="](true)
end)

T.Test("ut2004 sky zones are placed around the playable area and their painted sky is kept apart", function()
	if not game.FindMap("DM-Rankin") then
		return T.Unavailable("Unreal Tournament 2004 is not installed")
	end

	local sky = import("lua/ut2004_loader/sky.lua")
	local pkg = game.LoadPackage("DM-Rankin")
	local level = ut_scene.ReadLevel(pkg)
	local bsp = model.Read(pkg, level.model)

	local function describe(ref_pkg, ref)
		local desc_pkg, export = game.ResolveObject(ref_pkg, ref)
		return export and ut_material.Describe(desc_pkg, export)
	end

	local placements, zones = sky.Find(
		pkg,
		level.actors,
		bsp,
		{},
		{
			material = function(ref)
				local desc = describe(pkg, ref)
				return desc ~= nil and sky.IsAtmosphere(desc)
			end,
			bounds = function(export, props)
				local mesh_pkg, mesh_export = game.ResolveObject(pkg, props.StaticMesh)

				if not mesh_export then return nil end

				local mesh = static_mesh.Read(mesh_pkg, mesh_export)
				local m = units.ActorTransform(props)
				local min, max = {}, {}

				for c = 1, 3 do
					local a = mesh.min[1] * m[1][c] + mesh.min[2] * m[2][c] + mesh.min[3] * m[3][c] + m[4][c]
					local b = mesh.max[1] * m[1][c] + mesh.max[2] * m[2][c] + mesh.max[3] * m[3][c] + m[4][c]
					min[c], max[c] = math.min(a, b), math.max(a, b)
				end

				return min, max
			end,
			actor = function(export, props)
				local mesh_pkg, mesh_export = game.ResolveObject(pkg, props.StaticMesh)

				if not mesh_export then return false end

				local mesh = static_mesh.Read(mesh_pkg, mesh_export)
				return not sky.IsAtmosphere(describe(mesh_pkg, mesh.materials[1]))
			end,
		}
	)
	local placement = assert(placements[10])
	local sky_meshes = {}

	for export, zone in pairs(zones) do
		local props = pkg:ReadExport(export)

		if zone == 10 and props.StaticMesh then
			sky_meshes[pkg:GetObjectPath(props.StaticMesh):match("[^.]+$")] = true
		end
	end

	-- the tree line cards stand in the void around the sky camera, cut out shapes named after the sky: scenery
	T(sky_meshes.sepsky1)["=="](true)
	local mesh_pkg = game.LoadPackage("XceptOne")
	T(
		sky.IsAtmosphere(ut_material.Describe(mesh_pkg, mesh_pkg:FindExportByPath("SeppukuA.SepSkyFrontA")))
	)["=="](false)
	local ring_pkg = game.LoadPackage("skyline-epic")
	T(
		sky.IsAtmosphere(ut_material.Describe(ring_pkg, ring_pkg:FindExportByPath("sky-goo.skyline-skyring")))
	)["=="](true)
	-- the tree line cards are miniatures next to the sky camera (their pivots are far away in the void), so they are
	-- scaled up a lot to stand around the map, and the sky camera is at the players' eyes
	T(placement.scale)[">"](20)
	local _, _, z = placement:Transform(placement.origin[1], placement.origin[2], placement.origin[3])
	T(z)[">"](-1000)
	local submeshes, backdrop = model.BuildSubmeshes(bsp, function()
		return 256, 256
	end, placements)
	T(#backdrop)[">"](0)

	for _, polygon in ipairs(backdrop) do
		T(polygon.zone)["=="](10)
	end
end)

T.Test("ut2004 collision is the solid bsp in cells, mesh sections with collision and their mirrored winding", function()
	if not game.FindMap("DM-Rankin") then
		return T.Unavailable("Unreal Tournament 2004 is not installed")
	end

	local collision = import("lua/ut2004_loader/collision.lua")
	local Vec3 = import("goluwa/structs/vec3.lua")
	local pkg = game.LoadPackage("DM-Rankin")
	local bsp = model.Read(pkg, ut_scene.ReadLevel(pkg).model)
	local cells = {}
	collision.AddModel(cells, bsp)
	T(#cells)[">"](4)
	local triangles = 0

	for _, cell in ipairs(cells) do
		for _, index in ipairs(cell.indices) do
			T(index < #cell.vertices)["=="](true)
		end

		triangles = triangles + #cell.indices / 3
	end

	T(triangles)[">"](5000)
	local mesh_pkg = game.LoadPackage("AlleriaHardware")
	local mesh = static_mesh.Read(mesh_pkg, mesh_pkg:FindExport("jStaira01AL", "StaticMesh"))
	local shape = collision.GetMeshShape(mesh, Vec3(1, 1, 1))
	local mirrored = collision.GetMeshShape(mesh, Vec3(-1, 1, 1))
	T(collision.GetMeshShape(mesh, Vec3(1, 1, 1)) == shape)["=="](true)

	-- mirroring the vertices and swapping the winding gives every triangle the mirrored normal
	local function normal(source, i)
		local v, idx = source.Vertices, source.indices
		local a, b, c = v[idx[i] + 1], v[idx[i + 1] + 1], v[idx[i + 2] + 1]
		return (b - a):GetCross(c - a)
	end

	local same = 0

	for i = 1, #shape.Source.indices, 3 do
		local n, m = normal(shape.Source, i), normal(mirrored.Source, i)

		if -n.x * m.x + n.y * m.y + n.z * m.z > 0 then same = same + 1 end
	end

	T(same)["=="](#shape.Source.indices / 3)
	T(collision.ActorBlocks({}))["=="](true)
	T(collision.ActorBlocks({bBlockNonZeroExtentTraces = false}))["=="](false)
end)

T.Test("ut2004 maps get their game type and screenshot from the cache records", function()
	local map = game.FindMap("DM-Rankin")

	if not map then
		return T.Unavailable("Unreal Tournament 2004 is not installed")
	end

	local thumbnail = import("lua/ut2004_loader/thumbnail.lua")
	local category, game_type = game.GetMapCategory(map)
	T(category)["=="]("DeathMatch")
	T(game.GetMapCategory(game.FindMap("DOM-Core")))["=="]("Double Domination")
	T(game.GetMapCategory(game.FindMap("Entry")))["=="](nil)
	T(thumbnail.Get(map) ~= nil)["=="](true)
	T(thumbnail.GetCategory(game_type) ~= nil)["=="](true)
end)
