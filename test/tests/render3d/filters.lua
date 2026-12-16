local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local pvars = import("goluwa/cli/pvars.lua")
local filters = import("goluwa/render3d/post/filters.lua")
import("goluwa/render3d/post/blit_pass.lua")
-- changes nothing, what comes out is the round trip through signal space
filters.Register{
	Name = "test_identity",
	Stage = "camera",
	Passes = {
		{
			Name = "copy",
			Shader = [[float3 filter_pixel(float2 uv) { return read_input(uv); }]],
		},
	},
}

local function get_picture()
	return render3d.pipelines.blit_compute:GetFramebuffer():GetAttachment("color"):Download()
end

local function largest_difference(a, b)
	local worst = 0

	for y = 0, a.height - 1, 7 do
		for x = 0, a.width - 1, 7 do
			local ar, ag, ab = a:GetPixelFloat(x, y)
			local br, bg, bb = b:GetPixelFloat(x, y)
			worst = math.max(worst, math.abs(ar - br), math.abs(ag - bg), math.abs(ab - bb))
		end
	end

	return worst
end

T.Test3D("Graphics render3d filters run in stage order over the finished picture", function(draw)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/lighting/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
			import("goluwa/render3d/post/filters_pass.lua"),
		},
	}
	local names = {}

	for _, filter in ipairs(filters.GetAll()) do
		names[#names + 1] = filter.Name
	end

	T(table.concat(names, ","))["=="]("dv,test_identity,vhs,mpeg,crt")
	local ok, err = pcall(function()
		pvars.SetSession("r_test_chart", true)
		pvars.SetSession("r_dither", false)

		for _, name in ipairs(names) do
			pvars.SetSession(filters.GetEnabledKey(name), false)
		end

		local function shoot()
			draw()
			draw()
			draw()
			local texture = filters.GetOutputTexture()
			return texture and texture:Download()
		end

		T(shoot())["=="](nil)
		local picture = get_picture()
		pvars.SetSession(filters.GetEnabledKey("test_identity"), true)
		T(largest_difference(shoot(), picture))["<"](0.005)

		for _, name in ipairs{"dv", "vhs", "mpeg", "crt"} do
			pvars.SetSession(filters.GetEnabledKey(name), true)
			local filtered = shoot()
			T(largest_difference(filtered, picture))[">"](0.1)
			filtered:SaveWithoutAlpha("tmp/filter_" .. name .. ".png")
			pvars.SetSession(filters.GetEnabledKey(name), false)
		end

		-- on a still picture the codec closes in on it, over key frames and predicted ones
		pvars.SetSession(filters.GetEnabledKey("mpeg"), true)
		pvars.SetSession(filters.GetParamKey("mpeg", "compression"), 0)
		pvars.SetSession(filters.GetParamKey("mpeg", "lines"), 512)

		for i = 1, 3 do
			local r, g, b = shoot():GetPixelFloat(256, 140)
			local wr, wg, wb = picture:GetPixelFloat(256, 140)
			T(math.max(math.abs(r - wr), math.abs(g - wg), math.abs(b - wb)))["<"](0.03)
		end

		pvars.SetSession(filters.GetEnabledKey("mpeg"), false)
		pvars.SetSession(filters.GetEnabledKey("crt"), true)
		pvars.SetSession(filters.GetParamKey("crt", "pillarbox"), true)
		pvars.SetSession(filters.GetParamKey("crt", "curvature"), 0)
		local boxed = shoot()
		local r, g, b = boxed:GetPixelFloat(2, math.floor(boxed.height / 2))

		if boxed.width / boxed.height > 4 / 3 + 0.01 then T(r + g + b)["=="](0) end
	end)

	for _, name in ipairs(names) do
		pvars.SetSession(filters.GetEnabledKey(name), false)
	end

	pvars.SetSession("r_test_chart", false)
	pvars.SetSession("r_dither", true)
	assert(ok, err)
end)

T.Test("Graphics render3d filter presets set every setting and are recognized again", function()
	filters.ApplyPreset("vhs", "worn tape")
	T(filters.GetPreset("vhs"))["=="]("worn tape")
	T(pvars.Get("r_filter_vhs_softness"))["=="](0.8)
	pvars.Set("r_filter_vhs_softness", 0.1)
	T(filters.GetPreset("vhs"))["=="](nil)
	filters.ApplyPreset("vhs", "default")
	T(filters.GetPreset("vhs"))["=="]("default")
	T(pvars.Get("r_filter_vhs_softness"))["=="](0.5)
end)
