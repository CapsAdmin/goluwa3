-- pores, fine lines, uneven shine and the creases of an expression, on skin whose places on the face are known. The map
-- gives the place for a uv and the params are of one character, see animation/face_map.lua and components/face_skin.lua
return {
	name = "skin_detail",
	category = "Skin Detail",
	block = "own",
	active = function(material)
		return material:GetSkinFaceMap() ~= nil
	end,
	params = {
		-- the params are an address, which is of no use to what is saved
		{
			name = "SkinFaceMap",
			kind = "texture",
			type = "render_texture",
			storable = false,
		},
		{name = "SkinFaceParamsLow", kind = "int", default = 0, storable = false},
		{name = "SkinFaceParamsHigh", kind = "int", default = 0, storable = false},
	},
}
