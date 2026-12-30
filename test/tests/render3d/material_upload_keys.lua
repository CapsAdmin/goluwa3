local T = import("test/environment.lua")
local ffi = require("ffi")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local Material = import("goluwa/render3d/material/material.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local model_pipeline = import("goluwa/render3d/gbuffer/model_pipeline.lua")

T.Test3D("model_pipeline material record follows the material as its properties change", function()
	local blocks = model_pipeline.GetPBRUniformBuffers()
	T(#blocks)["=="](1)
	local struct = ffi.typeof(glsl_meta.build_ffi_struct("scalar", glsl_meta.flatten_fields(blocks[1].Block)))
	local block = struct()
	local pipeline = {
		GetTextureIndex = function()
			return -1
		end,
		GetTextureIndexReleases = function()
			return 0
		end,
	}
	local material = Material.New()
	render3d.SetMaterial(material)
	material:SetRoughnessMultiplier(0.5)
	blocks[1].Write(pipeline, block)
	T(block.RoughnessMultiplier)["=="](0.5)
	ffi.fill(block, ffi.sizeof(block))
	blocks[1].Write(pipeline, block)
	T(block.RoughnessMultiplier)["=="](0.5)
	material:SetRoughnessMultiplier(0.25)
	blocks[1].Write(pipeline, block)
	T(block.RoughnessMultiplier)["=="](0.25)
	-- another material does not get the record of this one
	render3d.SetMaterial(Material.New())
	blocks[1].Write(pipeline, block)
	T(block.RoughnessMultiplier)["=="](1)
	render3d.SetMaterial(nil)
end)

T.Test3D("model_pipeline memo key is the material and its version, and nothing for an animated one", function()
	local material = Material.New()
	render3d.SetMaterial(material)
	local key, version = model_pipeline.GetMaterialMemoKey()
	T(key)["=="](material)
	T(version)["=="](material.property_version)
	material:SetRoughnessMultiplier(0.25)
	local _, changed_version = model_pipeline.GetMaterialMemoKey()
	T(changed_version ~= version)["=="](true)
	material:SetBending(1)
	T(model_pipeline.GetMaterialMemoKey())["=="](nil)
	render3d.SetMaterial(nil)
end)

T.Test("a pipeline with more uniform buffers than the device allows says which", function()
	local check = import("goluwa/render/easy_pipeline_base.lua").check_dynamic_uniform_buffers
	check("fits", {"a", "b"}, 2)
	local ok, err = pcall(check, "too_many", {"a", "b", "c"}, 2)
	T(ok)["=="](false)
	T(
		err:find("too_many has 3 uniform buffers and the device allows 2", 1, true) ~= nil
	)["=="](true)
	T(err:find("a, b, c", 1, true) ~= nil)["=="](true)
end)
