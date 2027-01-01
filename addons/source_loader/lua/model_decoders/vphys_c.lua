local model_loader = import("goluwa/render3d/model/loader.lua")
local vphys = import("lua/source_loader/source2/vphys.lua")
model_loader.AddThreadedDecoder("vphys_c", vphys.Decoder)
