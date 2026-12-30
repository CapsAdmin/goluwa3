local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local scene = import("goluwa/entities/scene.lua")
local entity_mix = import("lua/entity_mix.lua")

T.Test("Solo and mute hide in the editor and are not in what is saved", function()
	local root = Entity.New{Name = "root", transform = {}, visual = {}, Transient = false}
	local body = Entity.New{Name = "body", Parent = root, transform = {}, visual = {}}
	local hat = Entity.New{Name = "hat", Parent = body, transform = {}, visual = {}}
	local feather = Entity.New{Name = "feather", Parent = hat, transform = {}, visual = {}}
	local shoe = Entity.New{Name = "shoe", Parent = body, transform = {}, visual = {}}
	local sun = Entity.New{Name = "sun", transform = {}, light_sun = {}}
	local mix = entity_mix.New()

	local function seen()
		local out = {}

		for _, entity in ipairs{root, body, hat, feather, shoe} do
			if entity.visual.Visible then out[#out + 1] = entity:GetName() end
		end

		return table.concat(out, " ")
	end

	local before = table.serialize_sorted(scene.SerializeEntities{root})
	mix:Toggle("Mute", {body})
	T(seen())["=="]("root")
	T(table.serialize_sorted(scene.SerializeEntities{root}))["=="](before)
	mix:Toggle("Mute", {body})
	-- what is above it is hidden without what is under that
	mix:Toggle("Solo", {hat})
	T(seen())["=="]("hat feather")
	T(sun.visibility_hidden or false)["=="](false)
	T(table.serialize_sorted(scene.SerializeEntities{root}))["=="](before)
	mix:Toggle("Mute", {feather})
	T(seen())["=="]("hat")
	mix:Toggle("Solo", {shoe})
	T(seen())["=="]("hat shoe")
	mix:SetPaused(true)
	T(seen())["=="]("root body hat feather shoe")
	mix:SetPaused(false)
	-- one that comes later
	local belt = Entity.New{Name = "belt", Parent = body, transform = {}, visual = {}}
	mix:Update()
	T(belt.visual.Visible)["=="](false)
	mix:Remove()
	T(seen())["=="]("root body hat feather shoe")
	T(belt.visual.Visible)["=="](true)
	root:Remove()
	sun:Remove()
end)
