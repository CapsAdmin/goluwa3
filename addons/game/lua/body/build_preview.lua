local system = import("goluwa/system.lua")
local body_pose = import("lua/body/pose.lua")
local posed_meshes = import("lua/body/posed_meshes.lua")
-- a body that is made whole again with every change of its build, for lua/procedural/editor.lua
local build_preview = {}
local META = {}
META.__index = META

-- config has the name of a body. build(config) returns {id, mesh, material} for each part and the bones they need on top
-- of those of the body
function build_preview.New(config, build)
	return setmetatable(
		{
			Config = config,
			build = build,
			poses = {},
			parts = {},
			seconds = 0,
		},
		META
	)
end

function META:Update()
	local body = self.Config.body

	if not self.poses[body] then
		local pose = body_pose.New(body)
		self.poses[body] = {pose, posed_meshes.New(pose)}
	end

	self.Pose, self.posed = unpack(self.poses[body])
	self.dirty = true
end

function META:Step()
	if not self.dirty then return false end

	local started = system.GetTime()
	self.parts, self.extra = self.build(self.Config)
	self.seconds = system.GetTime() - started
	self.dirty = false
	return true
end

function META:IsDone()
	return not self.dirty
end

function META:IsWhole()
	return self.parts[1] ~= nil
end

function META:GetParts()
	if not self.Pose:IsPosed() then return self.parts end

	local parts = {}

	for i, part in ipairs(self.parts) do
		parts[i] = {
			id = part.id,
			mesh = self.posed:Get(part.id, part.mesh, self.extra),
			material = part.material,
		}
	end

	return parts
end

function META:GetStatus()
	return ("built in %.0f ms"):format(self.seconds * 1000)
end

return build_preview
