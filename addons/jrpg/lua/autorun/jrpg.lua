import("lua/components/rpg.lua")
import("lua/jrpg/fairy.lua")
import("lua/jrpg/jrpg.lua")
local AIController = import("lua/components/ai_controller.lua")
local duelist = import("lua/jrpg/duelist.lua")
local magic_projectile = import("lua/components/magic_projectile.lua")

function AIController:Cast(position, direction, target, aim, element, amount)
	magic_projectile.Cast(position, self.Owner, direction, target, nil, element, amount)
end

function AIController:PlanMelee(target, melee, reach)
	return duelist.Plan(self, target, melee, reach)
end
