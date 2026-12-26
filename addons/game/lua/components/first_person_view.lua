local objects = import("goluwa/objects/objects.lua")
-- where its wearer sees from in first person: the entity it is on is the eye point, so it is put on a bone or an
-- attachment of the outfit's model and moved to taste. An outfit without one is seen from the eye point of the
-- capsule. The player camera reads it, it is no camera of its own
local META = objects.CreateTemplate("first_person_view")
META.Is3D = true
META:StartStorable()
META:GetSet(
	"Follow",
	"full",
	{
		enums = {"full", "horizontal", "none"},
		help = "how much of the movement of this entity the view takes on: all of it, all but up and down, or none",
	}
)
META:GetSet(
	"Smoothing",
	0.05,
	{help = "time constant in seconds that smooths the movement, 0 follows exactly"}
)
META:GetSet(
	"FollowRotation",
	0,
	{
		help = "how much of the way the animation tips and turns this entity is added to where one looks, 0 to 1",
	}
)
META:GetSet(
	"NearZ",
	0.05,
	{help = "near plane in meters, what is closer to the eye than this is not drawn"}
)
META:GetSet(
	"HiddenBones",
	{},
	{
		type = "table",
		help = "bones whose meshes, and what is on them, the wearer does not see. Empty is the head and neck",
	}
)
META:EndStorable()

function META:Initialize()
	self.Owner:EnsureComponent("transform")
end

-- the one that is under entity
function META.Find(entity)
	for _, view in ipairs(META.Instances or {}) do
		local node = view.Owner

		while node:IsValid() do
			if node == entity then return view end

			node = node:GetParent()
		end
	end
end

return META:Register()
