local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local pvars = import("goluwa/cli/pvars.lua")

local function index_of(passes, name)
	for i, pass in ipairs(passes) do
		if pass:GetName() == name then return i end
	end
end

local function expect_error(pattern, callback)
	local ok, err = pcall(callback)
	T(ok)["=="](false)
	T(tostring(err):find(pattern, 1, true) ~= nil)["=="](true)
end

T.Test3D("Graphics render3d passes are drawn in the order of the default pass files", function()
	local sorted = render3d.GetSortedPasses()
	T(sorted[1]:GetName())["=="]("light_grid")
	T(index_of(sorted, "gbuffer") < index_of(sorted, "lighting"))["=="](true)
	T(index_of(sorted, "caustics") < index_of(sorted, "lighting"))["=="](true)
	T(index_of(sorted, "lighting") < index_of(sorted, "taa"))["=="](true)
	T(index_of(sorted, "blit"))["=="](#sorted - 1)
	T(index_of(sorted, "filters"))["=="](#sorted)
end)

T.Test3D("Graphics render3d a pass registered before the pass it comes after is sorted behind it", function()
	RenderPass.RegisterPass{Name = "render_pass_test_late", After = {"render_pass_test_early"}}
	RenderPass.RegisterPass{Name = "render_pass_test_early"}
	local sorted = RenderPass.GetSorted({})
	T(
		index_of(sorted, "render_pass_test_early") < index_of(sorted, "render_pass_test_late")
	)["=="](true)
end)

T.Test3D("Graphics render3d passes that come after each other are an error", function()
	RenderPass.RegisterPass{Name = "render_pass_test_cycle_a", After = {"render_pass_test_cycle_b"}}
	RenderPass.RegisterPass{Name = "render_pass_test_cycle_b", After = {"render_pass_test_cycle_a"}}

	expect_error("render_pass_test_cycle_a", function()
		RenderPass.GetSorted({})
	end)

	RenderPass.RegisterPass{Name = "render_pass_test_cycle_b"}
	RenderPass.GetSorted({})
end)

T.Test3D("Graphics render3d a bundle without a pass another one requires is an error", function()
	local dependent = RenderPass.New{Name = "render_pass_test_dependent", Requires = {"lighting"}}

	expect_error("lighting", function()
		render3d.CreatePipelineBundle{passes = {dependent}}
	end)
end)

T.Test3D("Graphics render3d a pass is inactive while a pass it requires is switched off", function()
	local base = RenderPass.RegisterPass{Name = "render_pass_test_base"}
	local dependent = RenderPass.RegisterPass{Name = "render_pass_test_needs_base", Requires = {"render_pass_test_base"}}
	T(dependent:IsActive())["=="](true)
	pvars.SetSession("r_pass_render_pass_test_base", false)
	T(base:IsActive())["=="](false)
	T(dependent:IsActive())["=="](false)
	pvars.SetSession("r_pass_render_pass_test_base", true)
	T(dependent:IsActive())["=="](true)
end)

T.Test3D("Graphics render3d a pass with an unknown key is an error", function()
	expect_error("Bogus", function()
		RenderPass.New{Name = "render_pass_test_unknown", Bogus = true}
	end)
end)

T.Test3D("Graphics render3d a pass with an enabled var uses it as its only switch", function()
	pvars.StartGroup("Rendering", "Passes", {store = false})
	local var = pvars.Setup2{key = "r_render_pass_test_switch", default = true, help = "test switch"}
	pvars.EndGroup()
	local pass = RenderPass.RegisterPass{Name = "render_pass_test_switched", EnabledVar = var}
	T(pvars.Get("r_pass_render_pass_test_switched"))["=="](nil)
	T(pass:IsActive())["=="](true)
	pvars.SetSession("r_render_pass_test_switch", false)
	T(pass:IsActive())["=="](false)
	pvars.SetSession("r_render_pass_test_switch", true)
end)

T.Test3D("Graphics render3d pass state survives registering the pass again", function()
	local state = RenderPass.GetState("render_pass_test_state", {count = 0})
	state.count = 3
	RenderPass.RegisterPass{Name = "render_pass_test_state"}
	RenderPass.RegisterPass{Name = "render_pass_test_state"}
	T(RenderPass.GetState("render_pass_test_state", {count = 0}).count)["=="](3)
end)

T.Test3D("Graphics render3d a pass's draw condition gates every pipeline it adds", function()
	local drawn = false
	local pass = RenderPass.New{
		Name = "render_pass_test_drawn",
		ShouldDraw = function()
			return drawn
		end,
		Pipelines = {
			{
				Name = "render_pass_test_drawn_a",
				ComputePass = true,
				OnDraw = function() end,
			},
			{
				Name = "render_pass_test_drawn_b",
				ComputePass = true,
				OnDraw = function() end,
			},
		},
	}
	local bundle = render3d.CreatePipelineBundle{passes = {pass}}
	T(bundle.pipelines.render_pass_test_drawn_a.is_enabled())["=="](false)
	T(bundle.pipelines.render_pass_test_drawn_b.is_enabled())["=="](false)
	drawn = true
	T(bundle.pipelines.render_pass_test_drawn_a.is_enabled())["=="](true)
	T(bundle.pipelines.render_pass_test_drawn_b.is_enabled())["=="](true)
	render3d.RemovePipelineBundle(bundle)
end)

T.Test3D("Graphics render3d a pass reads the scene color of the last earlier pass that produced it", function()
	local produced = {}

	local function producer(name, after)
		return RenderPass.RegisterPass{
			Name = name,
			After = after and {after} or nil,
			SceneColorFramebuffer = function()
				return produced[name]
			end,
			Pipelines = {{
				Name = name,
				ComputePass = true,
				OnDraw = function() end,
			}},
		}
	end

	local first = producer("render_pass_test_color_first")
	local second = producer("render_pass_test_color_second", "render_pass_test_color_first")
	local reader = producer("render_pass_test_color_reader", "render_pass_test_color_second")
	render3d.Initialize{passes = {first, second, reader}}
	produced.render_pass_test_color_first = "first framebuffer"
	produced.render_pass_test_color_second = "second framebuffer"
	T(render3d.GetSceneColorFramebuffer("render_pass_test_color_reader"))["=="]("second framebuffer")
	T(render3d.GetSceneColorFramebuffer("render_pass_test_color_second"))["=="]("first framebuffer")
	T(render3d.GetSceneColorFramebuffer("render_pass_test_color_second", true))["=="]("second framebuffer")
	produced.render_pass_test_color_second = nil
	T(render3d.GetSceneColorFramebuffer("render_pass_test_color_reader"))["=="]("first framebuffer")
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}
end)
