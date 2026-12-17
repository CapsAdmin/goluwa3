local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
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
-- wears the face of a random player model, greets now and then and swims toward the middle of the others nearby
local META = objects.CreateTemplate("fishing_tribal_figurines")
META:StartStorable()
META:GetSet("FlockRange", fishing.Units(2000))
META:GetSet("FlockAcceleration", 1)
-- the original greeted on one tick in ten, here about once every ten seconds per figurine
META:GetSet("GreetInterval", 10)
META:EndStorable()

function META:GetItem()
	return self.Owner.fishing_item
end

function META:OnEntityConstructed()
	local item = self:GetItem()

	if network.HasAuthority() and item.Material == "" then
		item:SetMaterial(MATERIALS[math.random(#MATERIALS)])
	end
end

function META:OnFishMove(body, dt)
	local item = self:GetItem()

	if math.random() < dt / self.GreetInterval then
		sounds.Emit(self.Owner, GREETINGS[math.random(#GREETINGS)], 70, math.randomf(2, 2.5))
	end

	local position = item:GetPosition()
	local center = Vec3()
	local count = 0

	for _, other in ipairs(FishingItem.FindInRadius(position, self.FlockRange, "fish")) do
		if other:GetClass() == item:GetClass() then
			center = center + other:GetPosition()
			count = count + 1
		end
	end

	if count > 1 and item:IsInWater() then
		local offset = center / count - position
		local jitter = Vec3(math.randomf(-1, 1), math.randomf(-1, 1), math.randomf(-1, 1)) * 2
		item:Accelerate(offset * self.FlockAcceleration + jitter, dt)
		item:Damp(3, dt)
	end
end

return META:Register()
