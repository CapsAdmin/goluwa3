local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local players = import("goluwa/network/players.lua")
local third_person = import("lua/third_person.lua")
local dialog = import("lua/dialog.lua")
local subtitles = import("lua/subtitles.lua")
local Speech = import("lua/components/speech.lua")
local EARSHOT = 20
local BOTTOM = 0.86
local GAP = 0.027

event.AddListener("DrawHUD", "speech_hud", function()
	local player = players.GetLocal()

	if dialog.IsActive() or third_person.IsHudHidden() or not player:IsValid() then
		return
	end

	local _, h = render2d.GetSize()
	local bottom = h * BOTTOM
	local position = player.transform:GetPosition()

	for _, speech in ipairs(Speech.Instances) do
		if
			speech:IsSpeaking() and
			speech.Owner.transform:GetPosition():Distance(position) < EARSHOT
		then
			bottom = subtitles.Draw(speech:GetSpeaker(), speech:GetText(), bottom) - h * GAP
		end
	end
end)
