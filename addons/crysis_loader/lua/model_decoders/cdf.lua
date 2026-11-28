local model_loader = import("goluwa/render3d/model/model_loader.lua")
local chr = import("lua/crysis_loader/chr.lua")
model_loader.AddModelDecoder("cdf", chr.DecodeDefinition)
