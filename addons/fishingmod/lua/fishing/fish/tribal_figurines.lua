local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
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
local FISH = {
	ClassName = "tribal_figurines",
	Type = "fish",
	Model = "models/dav0r/hoverball.mdl",
	Mass = 1,
	BuoyancyDensity = 700,
	Forward = false,
	Rareness = 0.8,
	FlockRange = fishing.Units(2000),
	FlockAcceleration = 1,
	-- the original greeted on one tick in ten, here about once every ten seconds per figurine
	GreetInterval = 10,
	Description = "An ancient fish that has the\nability to mimic the\nappearance of all the\nplayer models.",
}

function FISH:PostInit()
	if network.HasAuthority() then
		self:SetMaterial(MATERIALS[math.random(#MATERIALS)])
	end
end

-- figurines swim toward the middle of the others nearby
function FISH:PreMove(body, dt)
	local definition = self:GetDefinition()

	if math.random() < dt / definition.GreetInterval then
		sounds.Emit(self.Owner, GREETINGS[math.random(#GREETINGS)], 70, math.randomf(2, 2.5))
	end

	local position = self:GetPosition()
	local center = Vec3()
	local count = 0

	for _, component in ipairs(fishing.FindInRadius(position, definition.FlockRange, "fish")) do
		if component.Class == self.Class then
			center = center + component:GetPosition()
			count = count + 1
		end
	end

	if count > 1 and self:IsInWater() then
		local offset = center / count - position
		local jitter = Vec3(math.randomf(-1, 1), math.randomf(-1, 1), math.randomf(-1, 1)) * 2
		self:Accelerate(offset * definition.FlockAcceleration + jitter, dt)
		self:Damp(3, dt)
	end
end

return fishing.Register(FISH)
