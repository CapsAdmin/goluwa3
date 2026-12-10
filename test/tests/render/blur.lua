local T = import("test/environment.lua")
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local blur = import("goluwa/render/blur.lua")
local FORMAT = "r32g32b32a32_sfloat"

local function impulse(width, height, x, y)
	local pixels = ffi.new("float[?]", width * height * 4)
	pixels[(y * width + x) * 4] = 1
	return Texture.New{
		width = width,
		height = height,
		format = FORMAT,
		buffer = pixels,
		sampler = {min_filter = "nearest", mag_filter = "nearest"},
	}
end

local function moments(texture, mip, texel)
	local data = texture:Download{mip_level = mip}
	local values = ffi.cast("float*", data.pixels)
	local mass, mx, my, mxx, myy = 0, 0, 0, 0, 0

	for y = 0, data.height - 1 do
		for x = 0, data.width - 1 do
			local v = values[(y * data.width + x) * 4]
			local px, py = (x + 0.5) * texel - 0.5, (y + 0.5) * texel - 0.5
			mass = mass + v
			mx, my = mx + v * px, my + v * py
			mxx, myy = mxx + v * px * px, myy + v * py * py
		end
	end

	mx, my = mx / mass, my / mass
	return {
		mass = mass * texel * texel,
		x = mx,
		y = my,
		sigma_x = math.sqrt(mxx / mass - mx * mx),
		sigma_y = math.sqrt(myy / mass - my * my),
	}
end

local function near(a, b, tolerance)
	if math.abs(a - b) > tolerance then
		error(string.format("expected %.5f to be within %.5f of %.5f", a, tolerance, b), 2)
	end
end

T.Test3D("blur pyramid levels have the widths the math says", function()
	local size = 256
	local source = impulse(size, size, 128, 128)
	local pyramid = blur.Pyramid{name = "test pyramid", format = FORMAT, min_size = 8}
	pyramid:Resize(size, size)

	render.ExecuteCommand(function(cmd)
		pyramid:Build(cmd, source)
	end)

	for level = 1, pyramid:GetLevelCount() do
		local m = moments(pyramid:GetTexture(), level - 1, 2 ^ level)
		near(m.mass, 1, 1e-4)
		near(m.x, 128, 1e-3)
		near(m.sigma_x, math.sqrt(blur.GetDownsampleVariance(level)), 0.02 * 2 ^ level)
	end

	pyramid:Remove()
	source:Remove()
end)

T.Test3D("blur cascade keeps the light and has the cascade width per level", function()
	local size = 256
	local source = impulse(size, size, 128, 128)
	local pyramid = blur.Pyramid{name = "test cascade", format = FORMAT, min_size = 16}
	pyramid:Resize(size, size)
	local levels = pyramid:GetLevelCount()

	for target = 1, levels do
		local weights = {}

		for level = 1, levels + 1 do
			local w = level == target and 1 or 0
			weights[level] = {w, w, w, 0}
		end

		render.ExecuteCommand(function(cmd)
			pyramid:Build(cmd, source)
			pyramid:Cascade(cmd, weights)
		end)

		local m = moments(pyramid:GetCascadeTexture(), 0, 2)
		near(m.mass, 1, 1e-3)
		near(m.x, 128, 1e-2)
		local expected = math.sqrt(blur.GetCascadeSigma(target) ^ 2 - 4 / 3)
		near(m.sigma_x, expected, 0.02 * expected)
		near(m.sigma_y, expected, 0.02 * expected)
	end

	pyramid:Remove()
	source:Remove()
end)

T.Test3D("blur far gaussian has its width and keeps the light", function()
	local size = 256
	local source = impulse(size, size, 128, 128)
	local pyramid = blur.Pyramid{name = "test far", format = FORMAT, min_size = 16}
	pyramid:Resize(size, size)
	local levels = pyramid:GetLevelCount()
	local weights = {}

	for level = 1, levels do
		weights[level] = {0, 0, 0, 0}
	end

	weights[levels + 1] = {1, 1, 1, 0}

	render.ExecuteCommand(function(cmd)
		pyramid:Build(cmd, source)
		pyramid:Cascade(cmd, weights)
	end)

	local m = moments(pyramid:GetCascadeTexture(), 0, 2)
	near(m.mass, 1, 2e-3)
	local expected = math.sqrt(blur.GetFarSigma(levels, blur.GetFarTexels(1)) ^ 2 - 4 / 3)
	near(m.sigma_x, expected, 0.03 * expected)
	pyramid:Remove()
	source:Remove()
end)

T.Test3D("blur mirror edges keep the light of a corner pixel", function()
	local size = 256
	local source = impulse(size, size, 1, 2)
	local pyramid = blur.Pyramid{name = "test corner", format = FORMAT, min_size = 16}
	pyramid:Resize(size, size)
	local levels = pyramid:GetLevelCount()
	local weights = {}

	for level = 1, levels + 1 do
		weights[level] = {1 / (levels + 1), 1 / (levels + 1), 1 / (levels + 1), 0}
	end

	render.ExecuteCommand(function(cmd)
		pyramid:Build(cmd, source)
		pyramid:Cascade(cmd, weights)
	end)

	near(moments(pyramid:GetCascadeTexture(), 0, 2).mass, 1, 2e-3)
	pyramid:Remove()
	source:Remove()
end)

T.Test3D("blur pyramid keeps the light of odd sizes", function()
	local source = impulse(201, 117, 100, 58)
	local pyramid = blur.Pyramid{name = "test odd", format = FORMAT, min_size = 8}
	pyramid:Resize(201, 117)

	render.ExecuteCommand(function(cmd)
		pyramid:Build(cmd, source)
	end)

	for level = 1, pyramid:GetLevelCount() do
		near(moments(pyramid:GetTexture(), level - 1, 2 ^ level).mass, 1, 1e-3)
	end

	pyramid:Remove()
	source:Remove()
end)

T.Test3D("blur gaussian has the asked width", function()
	local size = 64
	local source = impulse(size, size, 32, 32)
	local scratch = blur.MakeChain("test scratch", size, size, 1, FORMAT, "mirror")
	local target = blur.MakeChain("test target", size, size, 1, FORMAT, "mirror")

	render.ExecuteCommand(function(cmd)
		blur.Gaussian(cmd, source, scratch, target, 3, "mirror", FORMAT)
	end)

	local m = moments(target, 0, 1)
	near(m.mass, 1, 1e-4)
	near(m.sigma_x, 3, 0.03)
	near(m.sigma_y, 3, 0.03)
	source:Remove()
	scratch:Remove()
	target:Remove()
end)

T.Test3D("blur sigma read of a pyramid with its source level has the asked width", function()
	local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
	local size = 128
	local source = impulse(size, size, 64, 64)
	local pyramid = blur.Pyramid{name = "test sigma", format = FORMAT, min_size = 4, include_source = true}
	pyramid:Resize(size, size)
	local target = blur.MakeChain("test sigma target", size, size, 1, FORMAT, "mirror")
	local pipeline = EasyPipelineCompute.New{
		Name = "test_blur_sigma",
		DescriptorSetCount = 16,
		StorageImages = {{Name = "out_tex", Format = "rgba32f", Access = "writeonly"}},
		SampledImages = {{Name = "pyramid_tex"}},
		Block = {{"sigma", "float"}},
		Write = function(self, block)
			block.sigma = self.test_sigma
			return block
		end,
		Shader = blur.GetEdgeDefine("mirror") .. blur.GLSL .. [[
			void main() {
				int2 p = int2(gl_GlobalInvocationID.xy);
				float2 size = float2(imageSize(out_tex));
				imageStore(out_tex, p, blur_sample_sigma(pyramid_tex, (float2(p) + 0.5) / size, compute.sigma, size));
			}
		]],
	}

	for i, sigma in ipairs{0.3, 1, 2.5, 6, 13} do
		pipeline.test_sigma = sigma

		render.ExecuteCommand(function(cmd)
			pyramid:Build(cmd, source)
			blur.BindSampled(pipeline, i, "pyramid_tex", pyramid:GetTexture():GetView(), pyramid.sampler)
			blur.BindStorage(pipeline, i, "out_tex", target:GetView())
			pipeline:DispatchForSize(cmd, size, size, 1, i)
		end)

		local m = moments(target, 0, 1)
		near(m.mass, 1, 2e-3)
		near(m.sigma_x, sigma, 0.03 * sigma + 0.02)
	end

	pyramid:Remove()
	source:Remove()
	target:Remove()
end)
