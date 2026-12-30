local T = import("test/environment.lua")

T.Test3D("the makehuman body stands on the ground on our bones, whatever its build", function()
	local body = import("lua/body/body.lua")
	local makehuman = import("lua/body/makehuman.lua")
	local bodies = import("lua/body/bodies.lua")
	local shape = import("lua/body/shape.lua")
	local prepared = false

	body.PrepareAssets("makehuman", function()
		prepared = true
	end)

	T.WaitUntilReal(function()
		return prepared
	end, 60, "downloading the makehuman body")

	local source = bodies.GetSource()

	for _, build in ipairs{
		{"male", 0.65, 0.5},
		{"male", 0, 0},
		{"male", 1, 1},
		{"female", 0.5, 0.5},
		{"female", 0, 0},
		{"female", 1, 1},
	} do
		local made = makehuman.GetShape(source, {body = build[1], muscle = build[2], weight = build[3]})
		local layout = makehuman.GetLayout(
			source,
			made,
			{
				is_suit = function(x, y)
					return 1.4 - y
				end,
			}
		)
		local meshes = makehuman.Build(layout, made)
		local low, high, elbow = math.huge, -math.huge, math.huge
		local J = shape.Get(build[1]).Joints.elbow

		for _, mesh in pairs(meshes) do
			for i = 0, mesh.packed.vertex_count - 1 do
				local p = mesh.packed.vertices[i].position
				local x, y, z = p[0] / shape.Scale, p[1] / shape.Scale, p[2] / shape.Scale
				low, high = math.min(low, y), math.max(high, y)
				elbow = math.min(elbow, math.sqrt((x - J[1]) ^ 2 + (y - J[2]) ^ 2 + (z - J[3]) ^ 2))
				local total = 0

				for slot = 0, 3 do
					total = total + mesh.Skin.BoneWeights[i * 4 + slot]
				end

				if math.abs(total - 1) > 1e-4 then error("the weights add up to " .. total) end
			end
		end

		T(math.abs(low))["<"](0.02)
		T(math.abs(high - (build[1] == "male" and 1.83 or 1.76)))["<"](0.04)
		T(elbow > 0.012 and elbow < 0.05)["=="](true)
	end
end)

T.Test("each slider changes the body both ways, but not where its fingers, toes and head are", function()
	local makehuman = import("lua/body/makehuman.lua")
	local bodies = import("lua/body/bodies.lua")
	local indices = import("lua/body/skeleton.lua").GetIndices()
	local source = bodies.GetSource()

	for _, body in ipairs{"male", "female"} do
		local base = makehuman.GetShape(source, {body = body, muscle = 0.5, weight = 0.5})
		local fixed = {}

		for i = 0, source.header.vertices - 1 do
			local bone, weight = unpack(base.skins[i][1])
			local is_end = bone == indices.R_Finger1 or bone == indices.L_Toe0 or bone == indices.Head1

			if is_end and weight > 0.999 then fixed[#fixed + 1] = i end
		end

		T(#fixed)[">"](500)

		for _, slider in ipairs(makehuman.Sliders) do
			for side = -1, 1, 2 do
				local made = makehuman.GetShape(source, {body = body, muscle = 0.5, weight = 0.5, [slider] = side})
				local most, most_fixed = 0, 0

				for i = 0, source.header.vertices - 1 do
					most = math.max(most, (made.positions[i] - base.positions[i]):GetLength())
				end

				for _, i in ipairs(fixed) do
					most_fixed = math.max(most_fixed, (made.positions[i] - base.positions[i]):GetLength())
				end

				-- fingers grow with the hand
				if slider == "arms_hands" then most_fixed = 0 end

				-- there is only one way to hold it, and nothing to hold on the male one
				if slider == "torso_lift" and (side < 0 or body == "male") then most = 1 end

				if most < 0.003 or most_fixed > 0.004 then
					error(
						(
							"%s %s %d: moves %.4f, the ends %.4f"
						):format(body, slider, side, most, most_fixed)
					)
				end
			end
		end
	end
end)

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

		T(body.GetMaterial(outfit.skin.material) ~= nil)["=="](true)
	end
end)

T.Test("a body can wear nothing", function()
	local dressing = import("lua/body/dressing.lua")
	local files = import("lua/body/garment_files.lua")
	local outfit = dressing.Resolve(files.Outfits:Read("body"))
	-- the skin, the head, the eyes, the teeth, the tongue, the lashes, the brows and the sheet below them, and the folds at the eyes
	T(#dressing.Build(outfit.build, outfit, {finest = true}))["=="](9)
end)

T.Test("every slider of the face is in the file and a seed always makes the same face", function()
	local source = import("lua/body/bodies.lua").GetSource()
	local face_shapes = import("lua/body/face_shapes.lua")
	local makehuman = import("lua/body/makehuman.lua")
	local found = {}

	for _, info in ipairs(source.face.header.faces) do
		found[info.slider .. info.side] = true
	end

	for _, info in ipairs(face_shapes.Sliders) do
		if
			not info.is_skin and
			not info.is_drawn and
			not info.is_hair and
			(
				not found[info.key .. "1"] or
				found[info.key .. "-1"] ~= (
					info.lowest < 0 or
					nil
				)
			)
		then
			error("the file has something else for " .. info.key)
		end
	end

	local function get_points(seed)
		return makehuman.GetShape(source, {body = "male", muscle = 0.5, weight = 0.5, face_seed = seed}).positions
	end

	local plain, a, b, other = get_points(0), get_points(3), get_points(3), get_points(4)
	local differs = 0

	for i = 0, source.header.vertices - 1 do
		if a[i] ~= b[i] then error("the same seed made another face") end

		if (a[i] - other[i]):GetLength() > 0.001 then differs = differs + 1 end

		-- the body below stays as it is
		if plain[i].y < 1.3 and (a[i] - plain[i]):GetLength() > 0.0001 then
			error("the face moved the body")
		end
	end

	T(differs)[">"](500)
end)
