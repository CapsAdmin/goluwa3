local vfs = import("goluwa/vfs.lua")
local commands = import("goluwa/cli/commands.lua")
local message = import("goluwa/network/message.lua")
local network = import("goluwa/network/network.lua")
local players = import("goluwa/network/players.lua")
local timer = import("goluwa/timer.lua")
local weapons = import("lua/weapons.lua")
local fishing = import("lua/fishing.lua")
local spawning = import("lua/fishing/spawning.lua")
fishing.Mount()
import("lua/fishing/base_bait.lua")
import("lua/fishing/base_fish.lua")

for _, kind in ipairs{"bait", "fish"} do
	for _, file in ipairs(vfs.Find("lua/fishing/" .. kind .. "/%.lua$")) do
		import("lua/fishing/" .. kind .. "/" .. file)
	end
end

fishing.RegisterOutfit("bomb")
fishing.RegisterOutfit("rowing_zombie")

do
	local rod = import("lua/weapons/fishing_rod.lua")
	weapons.Register("weapon_fishing_rod", rod.Values, rod.Nodes, rod.Source, nil, rod.Components)
end

timer.Repeat(
	"fishing_spot_sampler",
	0.25,
	0,
	function()
		if network.HasAuthority() then spawning.SampleHooks() end
	end
)

timer.Repeat(
	"fishing_spawner",
	1,
	0,
	function()
		if network.HasAuthority() then
			spawning.SpawnFish()
			spawning.SpawnSeagull()
		end
	end
)

-- gives the rod and a few of every bait, like the original's fishing_test
local function give_test_kit(player)
	if not player.weapon_holder:FindWeapon("weapon_fishing_rod") then
		player.weapon_holder:Give("weapon_fishing_rod")
	end

	for _, class in ipairs(fishing.GetClasses("bait")) do
		fishing.SetItemCount(player, class, math.random(10, 50))
	end
end

if SERVER then
	message.AddListener("fishing_test", function(client)
		give_test_kit(players.Get(client))
	end)
end

commands.Add("fishing_test", function()
	if network.HasAuthority() then
		give_test_kit(players.GetLocal())
	else
		message.Send("fishing_test")
	end
end)
