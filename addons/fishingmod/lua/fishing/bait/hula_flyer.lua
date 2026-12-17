local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local UP = Vec3(0, 1, 0)
local BAIT = {
	ClassName = "hula_flyer",
	Type = "bait",
	Model = "models/props_lab/huladoll.mdl",
	Description = "Moves swiftly through\nwater as you pull it in.",
}

-- swings from side to side while it is reeled in, once per 7 meters of line
function BAIT:MoveHook(body, dt, hook, player)
	local rod = hook:GetRod()

	if not (player and rod and rod.reeling) then return end

	local speed = hook:GetVelocity():GetLength()
	self.hula_phase = (self.hula_phase or 0) + speed * dt * 0.87
	local side = (player.transform:GetPosition() - self:GetPosition()):GetCross(UP)

	if side:GetLength() < 1e-3 then return end

	self:Call(
		"AddHookAcceleration",
		side:GetNormalized() * (math.sin(self.hula_phase) * speed * 3),
		dt
	)
end

return fishing.Register(BAIT)
