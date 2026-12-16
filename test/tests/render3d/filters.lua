local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local pvars = import("goluwa/cli/pvars.lua")
local filters = import("goluwa/render3d/post/filters.lua")
local look = import("goluwa/render3d/post/look.lua")
import("goluwa/render3d/post/blit_pass.lua")
import("goluwa/render3d/post/filters_pass.lua")
-- changes nothing, what comes out is the round trip through signal space
filters.Register{
	Name = "test_identity",
	Domain = "both",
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

local function shoot(draw)
	draw()
	look.Wait()
	draw()
	draw()
	draw()
	local texture = look.GetOutputTexture()
	return texture and texture:Download()
end

-- runs with an empty chain that is not written to disk, and puts the chain back after
local function with_empty_chain(callback)
	look.SetAutosave(false)
	local before = look.GetConfig()
	look.Clear()
	local ok, err = xpcall(callback, debug.traceback)
	look.Clear()
	look.Apply(before)
	look.SetAutosave(true)
	assert(ok, err)
end

T.Test3D("Graphics render3d the look runs its steps in the order of the chain", function(draw)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/lighting/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
			import("goluwa/render3d/post/filters_pass.lua"),
		},
	}
	pvars.SetSession("r_test_chart", true)
	pvars.SetSession("r_dither", false)
	local ok, err = pcall(with_empty_chain, function()
		T(shoot(draw))["=="](nil)
		local picture = get_picture()
		local identity = look.Add("test_identity")
		T(largest_difference(shoot(draw), picture))["<"](0.005)
		look.Remove(identity)

		-- every post step changes the picture, and not at a mix of 0
		for _, filter in ipairs(filters.GetAll()) do
			if
				not filter.Engine and
				not filter.Renderer and
				filter.Domain ~= "pre" and
				filter.Name ~= "test_identity"
			then
				local step = look.Add(filter.Name)

				-- on a still picture trails change nothing, bars need a wide one and the table step needs a table
				if
					filter.Name == "persistence" or
					filter.Name == "frame_hold" or
					filter.Name == "bars" or
					filter.Name == "lut"
				then
					shoot(draw)
				else
					local params = (
							{
								interlace = {lines = 240},
								saturation = {amount = -1},
								curve = {all = "0 0.15, 1 1"},
								scanlines = {lines = 120},
							}
						)[filter.Name] or
						{}

					for key, value in pairs(params) do
						look.Set(step, key, value)
					end

					local filtered = shoot(draw)
					T(largest_difference(filtered, picture))[">"](0.02)
					look.SetMix(step, 0)
					T(largest_difference(shoot(draw), picture))["<"](0.005)
				end

				look.Remove(step)
			end
		end

		-- the pre steps change what is tonemapped. The chart takes the scene's place, so it has to be off
		pvars.SetSession("r_test_chart", false)
		shoot(draw)
		local scene = get_picture()

		for _, filter in ipairs(filters.GetAll()) do
			if not filter.Engine and filter.Domain ~= "post" and filter.Name ~= "test_identity" then
				local step = look.Add(filter.Name, nil, {stage = "pre"})
				shoot(draw)
				T(step.stage)["=="]("pre")
				T(look.GetStepTexture(step) ~= nil)["=="](true)

				if filter.Name == "gain" or filter.Name == "vignette" then
					logn("pre ", filter.Name, " ", largest_difference(get_picture(), scene))
				end

				look.Remove(step)
				shoot(draw)
				logn("removed ", filter.Name, " ", largest_difference(get_picture(), scene))
			end
		end

		pvars.SetSession("r_test_chart", true)
		shoot(draw)
		-- the same filter twice, each with its own settings
		local first = look.Add("curvature")
		look.Set(first, "amount", 1)
		local once = shoot(draw)
		local second = look.Duplicate(first)
		T(second.params.amount)["=="](1)
		T(largest_difference(shoot(draw), once))[">"](0.1)
		look.Set(second, "amount", 0)
		T(first.params.amount)["=="](1)
		look.Clear()
		-- order: a picture curved and then blocked up is not one blocked up and then curved
		local video = look.Add("mpeg")
		local screen = look.Add("curvature", nil, {params = {amount = 1}})
		local video_first = shoot(draw)
		look.Move(screen, 1)
		T(look.GetIndex(screen))["=="](look.GetStageRange("post"))
		T(largest_difference(shoot(draw), video_first))[">"](0.1)
		-- seen at the first step, the ones after it are left out
		look.SetViewStep(screen)
		local at_screen = shoot(draw)
		look.SetViewStep(nil)
		look.SetEnabled(video, false)
		T(largest_difference(shoot(draw), at_screen))["<"](0.005)
		-- left of the wipe the picture is as it was
		look.SetWipe(1)
		T(largest_difference(shoot(draw), picture))["<"](0.005)
		look.SetWipe(0)
		look.SetBypass(true)
		T(shoot(draw))["=="](nil)
		look.SetBypass(false)
		look.SetEnabled(screen, false)
		T(shoot(draw))["=="](nil)
		look.Clear()
		-- on a still picture the codec closes in on it, over key frames and predicted ones
		local codec = look.Add("mpeg", nil, {params = {compression = 0, lines = 512}})

		for i = 1, 3 do
			local r, g, b = shoot(draw):GetPixelFloat(256, 140)
			local wr, wg, wb = picture:GetPixelFloat(256, 140)
			T(math.max(math.abs(r - wr), math.abs(g - wg), math.abs(b - wb)))["<"](0.03)
		end

		look.Remove(codec)
		look.Add("bars")
		local boxed = shoot(draw)
		local r, g, b = boxed:GetPixelFloat(2, math.floor(boxed.height / 2))

		if boxed.width / boxed.height > 4 / 3 + 0.01 then T(r + g + b)["=="](0) end
	end)
	pvars.SetSession("r_test_chart", false)
	pvars.SetSession("r_dither", true)
	assert(ok, err)
end)

T.Test("Graphics render3d a look keeps its steps on their side of the tonemapper", function()
	with_empty_chain(function()
		local first, last = look.GetStageRange("pre")
		-- the renderer's effects that every look has are there already
		local defaults = last - first + 1
		local grain = look.Add("grain")
		local color = look.Add("saturation")
		local gain = look.Add("gain")
		T(look.GetIndex(gain))["=="](first + defaults)
		T(grain.stage)["=="]("post")
		-- a filter of the tonemapped picture cannot go before the tonemapper
		look.Move(color, 1, "pre")
		T(color.stage)["=="]("post")
		T(look.GetIndex(color))["=="](first + defaults + 1)
		-- one that works on both can
		look.Move(grain, 1, "pre")
		T(grain.stage)["=="]("pre")
		T(look.GetIndex(grain))["=="](first)
		-- and the renderer's effects move among them
		local bloom

		for _, step in ipairs(look.GetSteps()) do
			if step.filter == "bloom" then bloom = step end
		end

		look.Move(bloom, look.GetIndex(gain))
		T(look.GetIndex(bloom))["=="](look.GetIndex(gain) + 1)
		-- most of them there is one of
		T(look.Add("white_balance") == look.Add("white_balance"))["=="](true)
		look.ApplyPreset(grain, "default")
		look.Set(grain, "amount", 0.7)
		look.SetMix(grain, 0.5)
		look.Save("test look")
		T(not not table.has_value(look.GetSaved(), "test look"))["=="](true)
		look.Clear()
		look.Load("test look")
		local steps = look.GetSteps()
		local names = {}

		for i = first, #steps do
			names[#names + 1] = steps[i].filter
		end

		T(table.concat(names, ","))["=="]("grain,motion_blur,white_balance,local_adaptation,gain,bloom,saturation")
		T(steps[first].stage)["=="]("pre")
		T(steps[first].params.amount)["=="](0.7)
		T(steps[first].mix)["=="](0.5)
		look.Undo()
		-- the renderer's steps that every look has are all that is left
		T(#look.GetSteps())["=="](first - 1 + defaults)
		look.Delete("test look")
		T(not not table.has_value(look.GetSaved(), "test look"))["=="](false)

		for _, name in ipairs(look.GetRegistered()) do
			look.Load(name)
		end
	end)
end)

T.Test("Graphics render3d a look sets the renderer and gives it back", function()
	with_empty_chain(function()
		local engine = import("goluwa/render3d/post/filters/engine.lua")
		look.Apply{{"tonemap", curve = "aces"}, {"bloom", strength = 2}, {"dof"}}
		T(engine.tonemap:Get("curve"))["=="]("aces")
		T(engine.bloom:Get("strength"))["=="](2)
		T(engine.dof:IsOn())["=="](true)
		look.Override("bloom", false)
		T(engine.bloom:Get("strength"))["=="](0)
		look.Override("bloom")
		T(engine.bloom:Get("strength"))["=="](2)
		look.Clear()
		T(engine.tonemap:Get("curve"))["=="]("neutral")
		T(engine.dof:IsOn())["=="](false)
		-- a config with a mistake changes nothing
		T(pcall(look.Apply, {{"tonemap", curve = "nothing"}}))["=="](false)
		T(engine.tonemap:Get("curve"))["=="]("neutral")
		local lens_step = look.Add("lens")
		T(engine.lens:Get("design"))["=="]("double_gauss")
		look.Remove(lens_step)
		T(engine.lens:Get("design"))["=="]("none")
	end)
end)

T.Test("Graphics render3d a look switches each thing the eye does on its own", function()
	with_empty_chain(function()
		local engine = import("goluwa/render3d/post/filters/engine.lua")
		local exposure = import("goluwa/render3d/post/exposure.lua")
		local afterimage = import("goluwa/render3d/post/afterimage.lua")
		local lens_flare = import("goluwa/render3d/post/lens_flare.lua")

		local function on()
			local out = {}

			for _, name in ipairs(look.eye_steps) do
				if engine[name]:IsOn() then out[#out + 1] = name end
			end

			return table.concat(out, " ")
		end

		for _, name in ipairs(look.eye_steps) do
			look.Apply{{name}}
			T(on())["=="](name)
			T(exposure.IsEye())["=="](name == "eye_adaptation")
			T(exposure.Get("eye.night_vision"))["=="](name == "night_vision")
			T(exposure.Get("eye.viewer_adaptation") > 0)["=="](name == "viewer_adaptation")
		end

		look.Apply{{"afterimage"}}
		T(on())["=="]("")
		T(afterimage.IsEnabled())["=="](true)
		-- the lens stays while the eye meters
		look.Apply{{"lens"}, {"eye_adaptation"}}
		T(lens_flare.GetLens() ~= nil)["=="](true)
		look.Apply{{"screen", display_fov = 60}}
		T(exposure.Get("eye.display_fov"))["=="](60)
		look.Load("Human eye")
		T(on())["=="](table.concat(look.eye_steps, " "))
	end)
end)

T.Test3D("Graphics render3d the renderer's effects run where they are in the chain", function(draw)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/lighting/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
			import("goluwa/render3d/post/filters_pass.lua"),
		},
	}
	local ok, err = pcall(with_empty_chain, function()
		local function shoot_scene()
			shoot(draw)
			return get_picture()
		end

		-- each has pipelines that compile and draws
		for _, filter in ipairs(filters.GetEngine()) do
			if filter.Renderer then
				local step = look.Add(filter.Name)
				shoot(draw)
				T(look.GetStepTexture(step) ~= nil)["=="](true)

				if look.CanRemove(step) then look.Remove(step) end
			end
		end

		look.Clear()
	end)
	assert(ok, err)
end)

T.Test("Graphics render3d a look can have bloom more than once, on either side of the tonemapper", function()
	with_empty_chain(function()
		local engine = import("goluwa/render3d/post/filters/engine.lua")
		look.Apply{{"bloom", strength = 2}, {"bloom", stage = "post", radius = 13}}
		local blooms = {}

		for _, step in ipairs(look.GetSteps()) do
			if step.filter == "bloom" then blooms[#blooms + 1] = step end
		end

		T(#blooms)["=="](2)
		T(blooms[1].stage .. " " .. blooms[2].stage)["=="]("pre post")
		-- the first is the one the renderer is bound to
		T(engine.bloom:Get("strength"))["=="](2)
		-- the extra one can go, the default one cannot
		T(look.CanRemove(blooms[1]))["=="](false)
		T(look.CanRemove(blooms[2]))["=="](true)
		look.Remove(blooms[2])
		T(look.CanRemove(blooms[1]))["=="](false)
		T(look.Add("bloom", nil, {stage = "post"}).stage)["=="]("post")
		-- the default one is not replaced by one after the tonemapper, and stays before it
		look.Apply{{"bloom", stage = "post", radius = 13}}
		local count = {pre = 0, post = 0}

		for _, step in ipairs(look.GetSteps()) do
			if step.filter == "bloom" then count[step.stage] = count[step.stage] + 1 end
		end

		T(count.pre .. " " .. count.post)["=="]("1 1")
	end)
end)
