local commands = import("goluwa/cli/commands.lua")
local players = import("goluwa/network/players.lua")
import("lua/components/ai_controller.lua")
-- an npc's brain on the buttons of a player, who stays a player to everything else
local autopilot = {}
local restore = setmetatable({}, {__mode = "k"})

function autopilot.IsEnabled(player)
	return player.player_controller:GetSource() == "ai"
end

function autopilot.Enable(player, properties)
	local movement = player.character_movement
	restore[player] = {
		source = player.player_controller:GetSource(),
		ground_speed = movement:GetGroundSpeed(),
		stop_speed = movement:GetStopSpeed(),
	}
	player:AddComponent("ai_controller", properties or {})
	player.player_controller:SetSource("ai")
end

function autopilot.Disable(player)
	local movement, before = player.character_movement, restore[player]
	restore[player] = nil
	player.player_controller:SetSource(before.source)
	player:RemoveComponent("ai_controller")
	movement:SetGroundSpeed(before.ground_speed)
	movement:SetStopSpeed(before.stop_speed)
end

commands.Add("autopilot", function()
	local player = players.GetLocal()

	if autopilot.IsEnabled(player) then
		autopilot.Disable(player)
	else
		autopilot.Enable(player)
	end
end)

return autopilot
