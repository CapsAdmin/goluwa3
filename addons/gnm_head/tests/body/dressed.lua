local T = import("test/environment.lua")

T.Test3D("an outfit has the same triangles on any body and is as wide as it", function()
	local dressing = import("lua/body/dressing.lua")
	local files = import("lua/body/garment_files.lua")
	local triangles, widths = {}, {}

	-- it is cut on the male body
	for i, build in ipairs{
		{body = "male", muscle = 0.5, weight = 0},
		{body = "male", muscle = 0.5, weight = 1},
		{body = "female", muscle = 0.5, weight = 0},
		{body = "female", muscle = 0.5, weight = 1},
	} do
		local parts = dressing.Build(build, dressing.Resolve(files.Outfits:Read("t_shirt")), {finest = true})
		triangles[i], widths[i] = 0, 0

		for _, part in ipairs(parts) do
			-- men have other lashes and brows than women
			if part.id ~= "eyelashes" and not part.id:find("^eyebrow") then
				triangles[i] = triangles[i] + part.mesh.packed.index_count / 3
			end

			if part.material == "cotton_white" then
				for vertex = 0, part.mesh.packed.vertex_count - 1 do
					local p = part.mesh.packed.vertices[vertex].position

					-- around the belly
					if p[1] > 0.82 and p[1] < 0.86 then widths[i] = math.max(widths[i], p[2]) end
				end
			end
		end
	end

	for i = 1, 3, 2 do
		T(triangles[i])["=="](triangles[1])
		T(triangles[i + 1])["=="](triangles[1])
		T(widths[i])[">"](0.08)
		T(widths[i + 1])[">"](widths[i] + 0.01)
	end
end)

T.Test("every outfit is made of what exists", function()
	local body = import("lua/body/body.lua")
	local dressing = import("lua/body/dressing.lua")
	local garments = import("lua/body/garments.lua")
	local files = import("lua/body/garment_files.lua")

	for _, name in ipairs(files.GetNames(files.Outfits)) do
		local outfit = dressing.Resolve(files.Outfits:Read(name))
		garments.Plan(outfit)

		for _, garment in ipairs(outfit.layers) do
			T(body.GetMaterial(garment.material) ~= nil)["=="](true)
		end

		-- "skin" is that of the body itself
		if outfit.skin.material ~= "skin" then
			T(body.GetMaterial(outfit.skin.material) ~= nil)["=="](true)
		end
	end
end)

T.Test("a body can wear nothing", function()
	local dressing = import("lua/body/dressing.lua")
	local files = import("lua/body/garment_files.lua")
	local outfit = dressing.Resolve(files.Outfits:Read("body"))
	-- the skin, the head, the eyes, the mouth, the lashes, the brows and the sheet below them
	T(#dressing.Build(outfit.build, outfit, {finest = true}))["=="](7)
end)

T.Test("somebody who was changed is written into the file of an outfit, and the rest of the file stays as it is", function()
	local outfit_writer = import("lua/body/outfit_writer.lua")
	local source = [[
-- who it is
return {
	body = "female",
	build = {
		muscle = 0.40,
		eyes_color = 0.5, -- green
		hair = "bun",
		-- the face
		skin_tone = 0.1,
	},
	skin = {material = "skin"},
	layers = {"jeans", "t_shirt"},
}
]]
	T(
		outfit_writer.ChangeSource(
			source,
			{
				body = "female",
				build = {muscle = 0.4, eyes_color = 0.625, eyes_fold = 0.8, skin_tone = 0.1},
				skin = {material = "skin"},
				layers = {"t_shirt"},
			}
		)
	)["=="](
		(
			source:gsub("0%.5, %-%- green", "0.625, -- green\n\t\teyes_fold = 0.8,"):gsub("\t\thair = \"bun\",\n", ""):gsub("\"jeans\", ", "")
		)
	)
	-- a change of one outfit as the file of it, and the build as it was where nothing was changed
	local data = outfit_writer.GetData{
		Outfit = "aerith",
		Build = {eyes_fold = 0.5},
		Garments = {},
		Head = "",
		Person = 0,
	}
	local before = import("lua/body/garment_files.lua").Outfits:Read("aerith")
	before.build.eyes_fold = 0.5
	T(table.serialize_sorted(data))["=="](table.serialize_sorted(before))
	T(outfit_writer.GetData{Outfit = "nobody"})["=="](nil)
end)

T.Test("a shirt that is sewn out of panels falls around either body", function()
	local bodies = import("lua/body/bodies.lua")
	local draping = import("lua/body/draping.lua")
	local garments = import("lua/body/garments.lua")
	local files = import("lua/body/garment_files.lua")
	local data = table.shallow_copy(files.Garments:Read("sewn_t_shirt").pieces[1].sewn)
	data.fabric = garments.Fabric

	for _, name in ipairs{"male", "female"} do
		local body = bodies.Get(name)
		local cloth = draping.Drape(
			data,
			{trunk = body.Trunk, arm = body.Arm, leg = body.Leg, neck = body.Neck},
			body,
			true
		)
		local deepest, lowest, highest = math.huge, math.huge, -math.huge

		for i = 0, cloth.point_count - 1 do
			local x, y, z = cloth.P[i * 3], cloth.P[i * 3 + 1], cloth.P[i * 3 + 2]
			local side = math.abs(z)
			deepest = math.min(deepest, body.Trunk(x, y, side), body.Arm(x, y, side))
			lowest, highest = math.min(lowest, y), math.max(highest, y)
		end

		T(deepest)[">"](-0.004)
		-- it hangs from the shoulders down over the hips
		T(highest)[">"](body.Joints.shoulder[2])
		T(lowest)["<"](body.Joints.hip[2])
		T(lowest)[">"](body.Joints.knee[2])
	end
end)
