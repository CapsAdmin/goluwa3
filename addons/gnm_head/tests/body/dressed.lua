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
