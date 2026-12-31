import("lua/gnm/hair/textures.lua")
-- the materials of the hair, eyebrows.lua and eyelashes.lua add their own
local hair = import("goluwa/render3d/procedural/library.lua").New("gnm_hair", "lua/gnm/hair/library.lua")
import.loaded["lua/gnm/hair/library.lua"] = hair
import("lua/hair/colors.lua").AddKind(hair)
hair.RegisterAll()
return hair
