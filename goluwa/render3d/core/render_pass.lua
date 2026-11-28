local objects = import("goluwa/objects/objects.lua")
local pvars = import("goluwa/cli/pvars.lua")
local event = import("goluwa/event.lua")
local quality = import("goluwa/render3d/core/quality.lua")
local RenderPass = objects.CreateTemplate("render3d_pass")
RenderPass:GetSet("Name", "")
RenderPass:GetSet("Group", "")
RenderPass:GetSet("Optional", false)
RenderPass:GetSet("Requires", {})
RenderPass:GetSet("After", {})
RenderPass:GetSet("Pipelines", {})
RenderPass:GetSet("EnabledVar", nil)
local CONFIG_KEYS = {
	"Name",
	"Group",
	"Optional",
	"Requires",
	"After",
	"Pipelines",
	"EnabledVar",
	"ShouldBuild",
	"ShouldDraw",
	"SceneColorFramebuffer",
}
local registered = {}
local registration_order = {}

function RenderPass:ShouldBuild()
	return not self.Optional or self.enabled_var:Get()
end

function RenderPass:ShouldDraw()
	return true
end

function RenderPass:IsSwitchedOn()
	return (
			not self.enabled_var or
			self.enabled_var:Get()
		) and
		not quality.Get().disabled_passes[self.Name]
end

function RenderPass:IsActive()
	if not self:IsSwitchedOn() then return false end

	for _, name in ipairs(self.Requires) do
		if not registered[name]:IsActive() then return false end
	end

	return true
end

local function apply_config(self, config)
	local known = {}

	for _, key in ipairs(CONFIG_KEYS) do
		known[key] = true
		self[key] = config[key]
	end

	for key in pairs(config) do
		if not known[key] then
			error(
				"RenderPass: unknown key " .. tostring(key) .. " in pass " .. tostring(config.Name),
				3
			)
		end
	end

	if self.Name == "" then error("RenderPass: a pass needs a Name", 3) end
end

function RenderPass.New(config)
	local self = RenderPass:CreateObject()
	apply_config(self, config)
	self.enabled_var = self.EnabledVar
	return self
end

function RenderPass.RegisterPass(config)
	local self = registered[config.Name]

	if self then
		apply_config(self, config)
		self.enabled_var = self.EnabledVar or self.pass_var
		return self
	end

	self = RenderPass:CreateObject()
	apply_config(self, config)
	registered[self.Name] = self
	registration_order[#registration_order + 1] = self.Name

	if self.EnabledVar then
		self.enabled_var = self.EnabledVar
		return self
	end

	pvars.StartGroup("Rendering", "Passes", {store = false, prefix = "pass_"})
	self.pass_var = pvars.Setup2{
		key = "r_pass_" .. self.Name,
		default = not self.Optional,
		friendly = self.Name,
		help = self.Optional and
			"run the " .. self.Name .. " pass, off skips every pipeline it adds. its pipelines are only built while it is on, so turning it on rebuilds the pipelines" or
			"run the " .. self.Name .. " pass, off skips every pipeline it adds",
		callback = function(value, initial)
			event.Call("Render3DPassToggled", self.Name, value, initial)
		end,
	}
	pvars.EndGroup()
	self.enabled_var = self.pass_var
	return self
end

function RenderPass.Get(name)
	return registered[name]
end

do
	local states = {}

	function RenderPass.GetState(name, defaults)
		local state = states[name]

		if not state then
			state = {}
			states[name] = state
		end

		for key, value in pairs(defaults) do
			if state[key] == nil then state[key] = value end
		end

		return state
	end
end

function RenderPass.GetSorted(leading_names)
	local position = {}
	local names = {}

	for _, name in ipairs(leading_names) do
		if not position[name] then
			names[#names + 1] = name
			position[name] = #names
		end
	end

	for _, name in ipairs(registration_order) do
		if not position[name] then
			names[#names + 1] = name
			position[name] = #names
		end
	end

	local incoming = {}
	local outgoing = {}

	for _, name in ipairs(names) do
		incoming[name] = 0
		outgoing[name] = {}
	end

	for _, name in ipairs(names) do
		local pass = registered[name]

		for _, required in ipairs(pass.Requires) do
			if not registered[required] then
				error(
					"RenderPass: " .. name .. " requires " .. required .. ", which is not a registered pass",
					2
				)
			end
		end

		for _, before in ipairs(pass.After) do
			if position[before] then
				table.insert(outgoing[before], name)
				incoming[name] = incoming[name] + 1
			end
		end
	end

	local ready = {}

	for _, name in ipairs(names) do
		if incoming[name] == 0 then ready[#ready + 1] = name end
	end

	local sorted = {}

	while ready[1] do
		table.sort(ready, function(a, b)
			return position[a] < position[b]
		end)

		local name = table.remove(ready, 1)
		sorted[#sorted + 1] = registered[name]

		for _, after in ipairs(outgoing[name]) do
			incoming[after] = incoming[after] - 1

			if incoming[after] == 0 then ready[#ready + 1] = after end
		end
	end

	if #sorted ~= #names then
		local stuck = {}

		for _, name in ipairs(names) do
			if incoming[name] > 0 then stuck[#stuck + 1] = name end
		end

		error(
			"RenderPass: the After of these passes form a cycle: " .. table.concat(stuck, ", "),
			2
		)
	end

	return sorted
end

return RenderPass:Register()
