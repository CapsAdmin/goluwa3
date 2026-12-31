local Color = import("goluwa/structs/color.lua")
-- pores, fine lines, uneven shine and the creases of an expression, on skin whose places on the face are known. The map
-- gives the place for a uv and the params are of one character, see animation/face_map.lua and components/face_skin.lua.
-- The color of the skin of a head can be mixed out of textures that all heads share, see material/skin_layers.lua. The albedo
-- texture is what stands in for that where it is not mixed, as for rays
return {
	name = "skin_detail",
	category = "Skin Detail",
	block = "own",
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
		{name = "SkinBaseTexture", kind = "texture", type = "render_texture"},
		{name = "SkinMarksTexture", kind = "texture", type = "render_texture"},
		{name = "SkinPlacesTexture", kind = "texture", type = "render_texture"},
		{name = "SkinHairsTexture", kind = "texture", type = "render_texture"},
		-- patches of skin that repeat: its pores, and the net of fine lines with the bumps between them. Red and green are the slopes, blue is how
		-- deep or high it is
		{name = "SkinPoresTexture", kind = "texture", type = "render_texture"},
		{name = "SkinLinesTexture", kind = "texture", type = "render_texture"},
		-- which way the lines of the skin run and how much of it has pores, for skin whose lines are drawn out along one way (skin_along). It is not
		-- filtered. The two above are of another kind with it: the slopes, how deep a pore or a line is, and the square of the slope
		{name = "SkinWaysTexture", kind = "texture", type = "render_texture"},
		-- the grooves of the lips, the same way, and where they are on the texture of the head: from where and how large, along u and v
		{name = "SkinLipsTexture", kind = "texture", type = "render_texture"},
		{name = "SkinLipsPlace", kind = "vec4", default = Color(0, 0, 1, 1)},
		-- a normal map that goes on the one of the material
		{name = "SkinReliefTexture", kind = "texture", type = "render_texture"},
		-- the creases of skin that is pushed together, see skin_drawn_folds: their slopes along u and v, and how much of them stays at rest and how
		-- deep they are
		{name = "SkinFoldsTexture", kind = "texture", type = "render_texture"},
		{name = "SkinFoldsDepthTexture", kind = "texture", type = "render_texture"},
		-- where they are on the texture of the head: from where and how large, along u and v
		{name = "SkinFoldsPlace", kind = "vec4", default = Color(0, 0, 1, 1)},
		-- how much there is of what is only of living skin: pores, lines, creases, fine hairs and the uneven shine
		{
			name = "SkinDetail",
			default = 1.0,
			min = 0,
			max = 1,
			slider = true,
			requires = "SkinBaseTexture",
		},
		-- how much of the color of the skin, with the lips and all that is on it, is painted over with one color
		{
			name = "SkinPaint",
			default = 0.0,
			min = 0,
			max = 1,
			slider = true,
			callback = "InvalidateRayMaterial",
			requires = "SkinBaseTexture",
		},
		{
			name = "SkinPaintColor",
			kind = "vec4",
			type = "color",
			default = Color(0.5, 0.48, 0.45, 1),
			callback = "InvalidateRayMaterial",
			requires = "SkinPaint",
		},
		-- the members of SkinLooks
		{name = "SkinTint", kind = "vec4", default = Color(0, 0, 0, 0)},
		{name = "SkinWear", kind = "vec4", default = Color(0, 0, 0, 0)},
		{name = "SkinGrown", kind = "vec4", default = Color(0, 0, 0, 0)},
		{name = "SkinHair", kind = "vec4", default = Color(1, 1, 1, 1)},
		{name = "SkinFinish", kind = "vec4", default = Color(0, 0, 1, 1)},
		{name = "SkinLids", kind = "vec4", default = Color(0, 0, 1, 0)},
		-- see skin_get_eye_fold
		{name = "SkinFold", kind = "vec4", default = Color(0, 1, 1, 0)},
		-- see skin_get_eye_pouch
		{name = "SkinPouch", kind = "vec4", default = Color(0, 1, 0, 0)},
		-- how the brows are bent, see skin_get_brow_place
		{name = "SkinBrowMove", kind = "vec4", default = Color(0, 0, 0, 0)},
		{name = "SkinBrowForm", kind = "vec4", default = Color(0, 0, 0, 1)},
		-- how much of the width the textures have, how many pixels all of it is and where the middle of the face is
		{name = "SkinShare", default = 1.0},
		{name = "SkinSize", default = 1.0},
		{name = "SkinMiddle", default = 0.0},
	},
}
