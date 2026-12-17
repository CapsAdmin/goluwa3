local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local sounds = import("lua/sounds.lua")
local MATERIALS = {
	"models/humans/male/group01/joe_facemap",
	"models/humans/male/group01/van_facemap",
	"models/humans/male/group01/vance_facemap",
	"models/humans/male/group01/ted_facemap",
	"models/humans/male/group01/sandro_facemap",
	"models/humans/male/group01/mike_facemap",
	"models/humans/male/group01/eric_facemap",
	"models/humans/male/group01/erdim_facemap",
	"models/humans/male/group01/art_facemap",
	"models/police/barneyface",
	"models/monk/grigori_head",
	"models/kleiner/walter_face",
	"models/gman/gman_face_map3",
	"models/eli/eli_tex4z",
	"models/odessa/odessa_face",
	"models/humans/female/group01/chau_facemap",
	"models/humans/female/group01/joey_facemap",
	"models/humans/female/group01/kim_facemap",
	"models/humans/female/group01/lakeetra_facemap",
	"models/alyx/alyx_faceandhair",
}
local GREETINGS = {
	"vo/npc/female01/hi01.wav",
	"vo/npc/female01/hi02.wav",
	"vo/npc/male01/hi01.wav",
	"vo/npc/male01/hi02.wav",
}
-- wears the face of a random player model and greets when its npc idles (kind "tribal_figurines", which keeps it
-- together with the others: lua/fishing/prefabs/tribal_figurines.lua). The original greeted on one tick in ten, the
-- npc idles every five to fourteen seconds
local META = objects.CreateTemplate("fishing_tribal_figurines")

function META:GetItem()
	return self.Owner.fishing_item
end

function META:OnEntityConstructed()
	local item = self:GetItem()

	if network.HasAuthority() and item.Material == "" then
		item:SetMaterial(MATERIALS[math.random(#MATERIALS)])
	end
end

function META:OnNPCIdle()
	sounds.Emit(self.Owner, GREETINGS[math.random(#GREETINGS)], 70, math.randomf(2, 2.5))
end

return META:Register()
