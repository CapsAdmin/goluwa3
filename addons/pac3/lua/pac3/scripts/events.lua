-- the source of the script that shows and hides a pac3 part as its event parts say
return [=[
local objects = import("goluwa/objects/objects.lua")
local pac_part = import("lua/pac3/part.lua")
local META = objects.CreateTemplate("pac_events")
META:StartStorable()
-- the events that hide the part while their condition holds, or while it does not with Invert, those of the parts
-- it is under first: {Event, Arguments, Operator, Invert} (event.lua)
META:GetSet(
	"Events",
	nil,
	{
		type = "table",
		shape = {
			list = {
				fields = {
					{key = "Event", type = "string"},
					{key = "Arguments", type = "string", optional = true},
					{key = "Operator", type = "string", optional = true},
					{key = "Invert", type = "boolean", optional = true},
				},
			},
			label = function(event)
				return (event.Invert and "show while " or "hide while ") .. tostring(event.Event)
			end,
		},
	}
)
META:EndStorable()
-- what lists that show the part's node draw for this script and say it does
META.Icon = "bolt"

function META:Describe()
	return pac_part.Brief(self.Events or {}, function(event)
		local text = (event.Invert and "show while " or "hide while ") .. tostring(event.Event)

		if event.Operator then text = text .. " " .. event.Operator end

		if event.Arguments and event.Arguments ~= "" then
			text = text .. " " .. event.Arguments:gsub("@@", " ")
		end

		return text
	end)
end

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function META:Update()
	local pac_event = import("lua/pac3/event.lua")
		self.event_memory = self.event_memory or {}
	local state = pac_event.GetState(pac_part.FindWearer(self.Owner))
	local hide = pac_event.IsHidden(self.Events, state, self.event_memory)

	if hide == self.event_hidden then return end

	self.event_hidden = hide

	-- a merged model is not under the part's node
	for _, entity in ipairs{self.Owner, pac_part.FindModel(self.Owner)} do
		if entity.visibility then
			if hide then
				entity.visibility:AddHider("pac_event")
			else
				entity.visibility:RemoveHider("pac_event")
			end
		end
	end
end

function META:OnLateUpdate()
	if self.Events then self:Update() end
end

return META:Register()
]=]
