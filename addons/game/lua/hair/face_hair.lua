-- the hair on a face that is made to fit it: eyelashes, eyebrows and a beard
local face_hair = {}
-- the hair of a skeleton by kind and style: every character with the same model has the same
local built = table.weak("k")
local KINDS = {
	{key = "eyelashes", path = "lua/hair/eyelashes.lua"},
	{key = "eyebrows", path = "lua/hair/eyebrows.lua"},
	{key = "beard", path = "lua/hair/beard.lua"},
}

local function get_built(skeleton, visual, kind, style)
	local hairs = built[skeleton]

	if not hairs then
		hairs = {}
		built[skeleton] = hairs
	end

	local key = kind.key .. " " .. style
	local hair = hairs[key]

	if not hair then
		local mesh, material = import(kind.path).Build(visual, skeleton, style)
		hair = {mesh = mesh, material = material}
		hairs[key] = hair
	end

	return hair
end

-- styles has that of each kind the face has. primitives is what was added to it before, those that are still there are kept
function face_hair.Add(visual, skeleton, styles, primitives)
	for _, kind in ipairs(KINDS) do
		local style = styles[kind.key]
		local primitive = primitives[kind.key]

		if style and not (primitive and primitive:IsValid()) then
			local hair = get_built(skeleton, visual, kind, style)

			if hair.mesh then
				primitives[kind.key] = visual:AddModelPrimitive(hair.mesh, {material = hair.material})
			end
		end
	end
end

return face_hair
