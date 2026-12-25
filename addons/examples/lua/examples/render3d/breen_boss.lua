-- luajit glw --3d lua ./addons/examples/lua/examples/render3d/breen_boss.lua
-- a boss fight in the virtual arena: an intro (space or enter skips it), three phases and another try when you lose.
-- BOSS_INTRO=0 starts with the fight. Your saved weapons, xp and level are left as they were
local event = import("goluwa/event.lua")
local players = import("goluwa/network/players.lua")
local steam = import("goluwa/steam/steam.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local View = import("goluwa/render3d/core/view.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
steam.MountSourceGame("gmod")
local npcs = import("lua/npcs.lua")
local actors = import("lua/actors.lua")
local jrpg = import("lua/jrpg/jrpg.lua")
local duelist = import("lua/jrpg/duelist.lua")
local effects = import("lua/jrpg/effects.lua")
local area_damage = import("lua/jrpg/area_damage.lua")
local weapon_stats = import("lua/jrpg/weapon_stats.lua")
local battlecam = import("lua/battlecam.lua")
local targeting = import("lua/targeting.lua")
local subtitles = import("lua/subtitles.lua")
local kit = import("lua/hud/kit.lua")
local boss_bar = import("lua/hud/boss_bar.lua")
local player_inventory = import("lua/player_inventory.lua")
local AIController = import("lua/components/ai_controller.lua")
local magic_strike = import("lua/components/magic_strike.lua")
local magic_projectile = import("lua/components/magic_projectile.lua")
import("lua/components/boss.lua")
import("lua/examples/render3d/virtual_arena.lua")
local KIND = "breen_boss"
local TITLE = "Keeper of the Empty Hall"
local HEALTH = 2400
local BOSS_POSITION = Vec3(0, 0.05, 6)
local BOSS_YAW = math.pi
local ARENA_RADIUS = 44
-- frames
local CAMERA_WAIT = 3
local BEST = weapon_stats.Rarities[#weapon_stats.Rarities].name
local LOADOUT = {
	{"weapon_sword", {rarity = BEST, bonus = 2, names = {"fire"}}},
	{"weapon_shield", {rarity = BEST, bonus = 0, names = {}}},
	{"weapon_staff", {rarity = BEST, bonus = 2, names = {"ice"}}},
	{"weapon_hl2_357"},
	{"weapon_hl2_shotgun"},
	{"weapon_hl2_physcannon"},
	{"weapon_potion_health"},
	{"weapon_potion_mana"},
}
local STATS = {
	health = 300,
	mana = 150,
	stamina = 75,
	physical_attack = 1.6,
	physical_defense = 1.5,
	magic_attack = 1.6,
	magic_defense = 1.5,
}
local WARM = Color(1, 0.55, 0.2, 1)
local COLD = Color(0.35, 0.75, 1, 1)
local VOID = Color(0.6, 0.3, 1, 1)

do
	local info = table.copy(npcs.Definitions.breen)
	info.Dummy = nil
	info.RefillDelay = nil
	-- he has lines of his own here
	info.Taunts = nil
	info.Hidden = true
	info.Health = HEALTH
	npcs.Register(KIND, info)
end

local abilities = {}

do
	local function strike(boss, position, radius, delay, damage, elements)
		local ground, normal = area_damage.FindGround(position + Vec3(0, 1, 0), 6)

		if not ground or Vec3(ground.x, 0, ground.z):GetLength() > ARENA_RADIUS then
			return
		end

		magic_strike.Cast{
			Position = ground,
			Normal = normal,
			Radius = radius,
			Delay = delay,
			Damage = damage,
			Impulse = 5,
			Knockback = 3,
			Elements = elements,
			Attacker = boss.Owner,
		}
	end

	local function nova(boss, radius, delay, damage, elements)
		magic_strike.Cast{
			Position = boss.Owner.transform:GetPosition():Copy(),
			Normal = Vec3(0, 1, 0),
			Radius = radius,
			Delay = delay,
			Damage = damage,
			Impulse = 8,
			Knockback = 7,
			Elements = elements,
			Attacker = boss.Owner,
			Anchor = boss.Owner,
		}
	end

	local function circle(color, size)
		return function(boss)
			effects.ShowMagicCircle(boss.Owner, color, size, boss.casting.Cast, 1, false)
		end
	end

	-- marks where the target is, one after another: standing still is what gets you hit
	abilities.dictation = {
		Name = "Dictation",
		Cast = 0.8,
		Cooldown = 7,
		Range = {0, 45},
		Weight = 2,
		Begin = circle(COLD, 1.6),
		Release = function(boss, target)
			for i = 0, 4 do
				boss:After(i * 0.45, function()
					if actors.IsAlive(target) then
						strike(boss, target.transform:GetPosition(), 2.4, 0.75, 26, {"lightning"})
					end
				end)
			end
		end,
	}
	abilities.shove = {
		Name = "Personal Space",
		Cast = 0.5,
		Cooldown = 11,
		Range = {0, 4.5},
		Weight = 2,
		Release = function(boss)
			nova(boss, 5.5, 0.6, 30, {"wind"})
		end,
	}
	abilities.volley = {
		Name = "Five Objections",
		Cast = 0.9,
		Cooldown = 8,
		Range = {7, 45},
		Weight = 2,
		Begin = circle(VOID, 1.6),
		Release = function(boss, target)
			local owner = boss.Owner

			for i = -2, 2 do
				boss:After((i + 2) * 0.12, function()
					if not actors.IsAlive(target) then return end

					local origin = actors.GetCenter(owner) + Vec3(0, 0.6, 0)
					local direction = (actors.GetCenter(target) - origin):GetNormalized()
					local angle = i * 0.35
					local c, s = math.cos(angle), math.sin(angle)
					local fan = Vec3(direction.x * c - direction.z * s, direction.y + 0.1, direction.x * s + direction.z * c):GetNormalized()
					magic_projectile.Cast(origin + fan * 0.8, owner, fan, target, nil, "dark", 20)
				end)
			end
		end,
	}
	-- comes out behind the target and leaves a mark there
	abilities.shortcut = {
		Name = "Shortcut",
		Cast = 0.45,
		Cooldown = 7,
		Range = {5, 45},
		Weight = 3,
		Begin = circle(VOID, 1.2),
		Release = function(boss, target)
			local owner = boss.Owner
			local behind = target.transform:GetPosition() - actors.GetForward(target) * 2.2
			effects.AddOverlay(owner, VOID, 1, 0.6)
			owner.character_movement:Blink(behind.x, behind.z)
			nova(boss, 3, 0.55, 24, {"dark"})
		end,
	}
	-- rings that run outwards, there is room between them
	abilities.ripples = {
		Name = "Ripple Effect",
		Cast = 1.2,
		Cooldown = 16,
		Range = {0, 20},
		Weight = 2,
		Begin = circle(WARM, 2.4),
		Release = function(boss)
			local center = boss.Owner.transform:GetPosition():Copy()

			for ring = 1, 3 do
				boss:After((ring - 1) * 0.5, function()
					local radius = ring * 4.5
					local count = ring * 6

					for i = 1, count do
						local angle = (i + ring * 0.5) / count * math.pi * 2
						strike(
							boss,
							center + Vec3(math.cos(angle) * radius, 0, math.sin(angle) * radius),
							1.6,
							0.8,
							28,
							{"fire"}
						)
					end
				end)
			end
		end,
	}
	-- fills most of the arena. It is over when he is staggered in time, or there is just enough time to run
	abilities.final_word = {
		Name = "The Last Word",
		Cast = 6,
		Cooldown = 28,
		Range = {0, 45},
		Weight = 4,
		Begin = circle(VOID, 5),
		Release = function(boss)
			nova(boss, 17, 0.7, 170, {"dark", "lightning"})
		end,
	}
end

local say

local function burst(boss)
	say(
		boss.phase == 2 and
			"Very well. I will put down the paperwork." or
			"Then nobody gets the hall. Not even me."
	)
	effects.ShowMagicCircle(boss.Owner, boss.phase == 2 and COLD or VOID, 4, 1.6, 1, true)
	magic_strike.Cast{
		Position = boss.Owner.transform:GetPosition():Copy(),
		Normal = Vec3(0, 1, 0),
		Radius = 7,
		Delay = 1.6,
		Damage = 25,
		Impulse = 8,
		Knockback = 9,
		Elements = {boss.phase == 2 and "lightning" or "dark"},
		Attacker = boss.Owner,
		Anchor = boss.Owner,
	}
end

local PHASES = {
	{From = 1, Pause = {3.5, 6}, Abilities = {"dictation", "shove"}},
	{
		From = 0.65,
		Pause = {2.5, 4.5},
		Abilities = {"dictation", "shove", "volley", "shortcut", "ripples"},
		Enter = function(boss)
			burst(boss)
			boss.Owner.ai_controller:SetRunSpeed(boss.Owner.ai_controller:GetRunSpeed() * 1.15)
		end,
	},
	{
		From = 0.3,
		Pause = {1.4, 2.8},
		Abilities = {"dictation", "volley", "shortcut", "ripples", "final_word"},
		Enter = function(boss)
			burst(boss)
			boss.Owner.ai_controller:SetRunSpeed(boss.Owner.ai_controller:GetRunSpeed() * 1.15)
			boss.Owner.ai_controller:SetFireInterval(boss.Owner.ai_controller:GetFireInterval() * 0.6)
		end,
	},
}
local NOTCHES = {PHASES[2].From, PHASES[3].From}
local state, state_time = "wait", 0
local boss, player, camera_wait
local banner, banner_time
local bark, bark_time
local BARK_TIME = 4

function say(text)
	bark, bark_time = text, 0
end

local function set_state(name)
	state, state_time = name, 0
end

local function show_banner(title, text, color)
	banner, banner_time = {title = title, text = text, color = color}, 0
end

local function spawn_boss()
	if boss and boss:IsValid() then boss:Remove() end

	boss = npcs.Spawn(
		KIND,
		BOSS_POSITION,
		BOSS_YAW,
		{Faction = AIController.FreeForAll, FearCap = 0, AngerCap = 0, Health = HEALTH}
	)
	boss:SetParent(_G.virtual_arena)
	boss:SetName("Dr. Breen")
	boss.usable:SetEnabled(false)
	boss.ai_controller:SetAttackRange(120)
	boss.ai_controller:SetPhysicsDistance(400)
	boss.weapon_holder:Give("weapon_greatsword", {rarity = BEST, bonus = 0, names = {"lightning"}})
	duelist.Enable(boss)
	boss.rpg.stats.physical_attack = 0.75
	boss:AddComponent("boss", {Phases = PHASES, Abilities = abilities})
end

local function draw_blade()
	local holder = boss.weapon_holder
	local blade = holder:FindWeapon("weapon_greatsword")
	holder:Equip(blade, "right")
	blade.weapon:SetDrawn(true)
	effects.ShowMagicCircle(boss, COLD, 2, 1.4, 1, true)
end

local function begin_fight()
	if not boss.weapon_holder:GetWeapon("right") then draw_blade() end

	local ai = boss.ai_controller
	ai:SetAngerCap(1)
	ai:SetGrudge(player)
	ai:SetAnger(1)
	boss.boss:Start()
	boss_bar.Show(boss, {Name = "Dr. Breen", Title = TITLE, Phases = NOTCHES})
	battlecam.SetEnabled(false)
	camera_wait = CAMERA_WAIT
	set_state("fight")
end

-- a camera that goes from one place to another while it looks at a point that does the same, Line is said during it
local INTRO = {
	{
		Time = 4.5,
		From = Vec3(26, 15, 30),
		To = Vec3(11, 5, 19),
		Look = Vec3(0, 1.5, 6),
		LookTo = Vec3(0, 1.4, 6),
		FOV = 50,
	},
	{
		Time = 4.5,
		From = Vec3(1.3, 1.9, 23),
		To = Vec3(0.9, 1.8, 22),
		Look = Vec3(0, 1.4, 6),
		LookTo = Vec3(0, 1.4, 6),
		FOV = 38,
		Line = "You took the stairs. All of them. I do admire a person with nothing better to do.",
	},
	{
		Time = 5,
		From = Vec3(1.1, 1.3, 8.6),
		To = Vec3(0.6, 1.34, 8),
		Look = Vec3(0, 1.08, 6),
		LookTo = Vec3(0, 1.12, 6),
		FOV = 34,
		Line = "None of this is real, you know. Light, arithmetic, and a floor that is very easy to clean.",
	},
	{
		Time = 3.6,
		From = Vec3(-1.6, 0.35, 9),
		To = Vec3(-1.9, 0.5, 9.8),
		Look = Vec3(0, 1.2, 6),
		LookTo = Vec3(0, 1.5, 6),
		FOV = 55,
		Line = "The sword, however, I had made properly.",
		Begin = draw_blade,
	},
	{
		Time = 3,
		From = Vec3(3.5, 1.4, 11),
		To = Vec3(5.5, 2.2, 16),
		Look = Vec3(0, 1.4, 6),
		LookTo = Vec3(0, 1.3, 9),
		FOV = 48,
		Card = true,
	},
}
local intro_view, intro_shot, intro_time

local function begin_shot(index)
	intro_shot, intro_time = index, 0
	render3d.CutCamera()

	if INTRO[index].Begin then INTRO[index].Begin() end
end

local function end_intro()
	intro_view:Remove()
	intro_view = nil
	render3d.CutCamera()
	begin_fight()
end

local function begin_intro()
	intro_view = View.New{Priority = 100, HideHud = true, HidePlayer = false, ExposureSnap = true}
	set_state("intro")
	begin_shot(1)
	intro_view:Activate()
end

local function update_intro(dt)
	intro_time = intro_time + dt

	if intro_time >= INTRO[intro_shot].Time then
		if not INTRO[intro_shot + 1] then return end_intro() end

		begin_shot(intro_shot + 1)
	end

	local shot = INTRO[intro_shot]
	local t = intro_time / shot.Time
	t = t * t * (3 - 2 * t)
	local position = shot.From:GetLerped(t, shot.To)
	local rotation = Quat()
	rotation:SetLookDirection((shot.Look:GetLerped(t, shot.LookTo) - position):GetNormalized())
	intro_view:SetPosition(position)
	intro_view:SetRotation(rotation)
	intro_view:SetFOV(math.rad(shot.FOV))
end

local inventory
player_inventory.SetStorage{
	Load = function()
		return inventory
	end,
	Save = function(_, data)
		inventory = data
	end,
	Delete = function()
		inventory = nil
	end,
}

local function keep_nothing() end

local function setup_player(rig)
	local holder = rig.weapon_holder

	if not rig.rpg then jrpg.SetEnabled(rig, true) end

	rig.rpg.Save = keep_nothing

	for name, value in pairs(STATS) do
		rig.rpg.stats[name] = value
	end

	rig.rpg:ApplyStats()
	rig.health:Revive()
	rig.rpg:SetMana(rig.rpg:GetMaxMana())
	rig.rpg:SetStamina(rig.rpg:GetMaxStamina())

	for _, item in ipairs(LOADOUT) do
		if not holder:FindWeapon(item[1]) then holder:Give(item[1], item[2]) end
	end

	holder:Equip(holder:FindWeapon("weapon_sword"), "right")
	holder:Equip(holder:FindWeapon("weapon_shield"), "left")
	battlecam.SetEnabled(false)
end

event.AddListener("PlayerRespawn", "breen_boss", function(entity)
	if entity ~= player then return end

	banner = nil
	set_state("again")
end)

event.AddListener("EntityKilled", "breen_boss", function(victim)
	if state ~= "fight" then return end

	if victim == boss then
		set_state("won")
		boss_bar.Hide()
		say("How untidy. Do turn the lights off when you leave.")
		show_banner("The Hall Is Empty", "Enter to do it all again", kit.HEALTH)
	elseif victim == player then
		set_state("lost")
		say("Do take your time getting up. I have nowhere to be.")
		show_banner("Overruled", "Attack to appeal", kit.DANGER)
	end
end)

event.AddListener("BossCastBroken", "breen_boss", function(entity, ability)
	effects.Text(entity, ability.Name .. " broken", kit.HOT)
end)

event.AddListener(
	"KeyInput",
	"breen_boss",
	function(key, press)
		if not press then return end

		if state == "intro" and (key == "space" or key == "enter") then
			end_intro()
			return false
		elseif state == "won" and key == "enter" then
			banner = nil
			set_state("again")
			return false
		end
	end,
	{priority = 1000}
)

event.AddListener("Update", "breen_boss", function(dt)
	if not _G.virtual_arena:IsValid() then
		boss_bar.Hide()

		if intro_view then intro_view:Remove() end

		event.RemoveListener("PlayerRespawn", "breen_boss")
		event.RemoveListener("EntityKilled", "breen_boss")
		event.RemoveListener("BossCastBroken", "breen_boss")
		event.RemoveListener("KeyInput", "breen_boss")
		event.RemoveListener("Draw2D", "breen_boss")
		return event.destroy_tag
	end

	state_time = state_time + dt

	if banner then banner_time = banner_time + dt end

	if bark then
		bark_time = bark_time + dt

		if bark_time > BARK_TIME then bark = nil end
	end

	local rig = players.GetLocal()

	if state == "wait" then
		if not rig then return end

		player = rig
		setup_player(rig)
		spawn_boss()

		if os.getenv("BOSS_INTRO") == "0" then begin_fight() else begin_intro() end
	elseif state == "intro" then
		update_intro(dt)
	elseif state == "again" then
		setup_player(rig)
		spawn_boss()
		begin_fight()
		say("Again? I will need the floor reset.")
	elseif state == "fight" then
		local ability, fraction = boss.boss:GetCast()
		boss_bar.SetCast(ability and ability.Name, fraction)
	end

	if camera_wait then
		camera_wait = camera_wait - 1

		if camera_wait == 0 then
			camera_wait = nil
			battlecam.SetEnabled(true)
			targeting.Set(boss.rigid_body)
		end
	end
end)

local function draw_card(w, h, alpha)
	local S = h / 1080
	kit.Push(w * 0.08, h * 0.72, S)
	render2d.PushAlphaMultiplier(alpha)
	kit.Shade(260, 10, 1100, 320, 0.7)
	kit.Text("Dr. Breen", 0, 0, 84, kit.WHITE, 1, 0)
	kit.Line(0, 52, 560, 52, 1.5, kit.EDGE, 1)
	kit.Text(TITLE, 0, 78, 28, kit.LABEL, 1, 0)
	render2d.PopAlphaMultiplier()
	kit.Pop()
end

event.AddListener("Draw2D", "breen_boss", function()
	local w, h = render2d.GetSize()
	local S = h / 1080

	if state == "intro" then
		local bar = h * 0.11
		render2d.SetTexture(nil)
		render2d.SetColor(0, 0, 0, 1)
		render2d.DrawRect(0, 0, w, bar)
		render2d.DrawRect(0, h - bar, w, bar)
		local shot = INTRO[intro_shot]

		if shot.Line then subtitles.Draw("Dr. Breen", shot.Line, h * 0.86) end

		if shot.Card then draw_card(w, h, math.min(intro_time * 2, 1)) end

		kit.Push(w - 40 * S, h - bar / 2, S)
		kit.Text("Space to skip", 0, 0, 20, kit.MUTED, 0.9, 1)
		kit.Pop()
		return
	end

	if bark then subtitles.Draw("Dr. Breen", bark, h * 0.86) end

	if banner then
		local alpha = math.min(banner_time / 0.8, 1)
		kit.Push(w / 2, h * 0.4, S)
		render2d.PushAlphaMultiplier(alpha)
		kit.Shade(0, 0, 1700, 420, 0.8)
		kit.Text(banner.title, 0, 0, 96, banner.color, 1, 0.5)

		if banner_time > 1.5 then
			kit.Text(banner.text, 0, 84, 26, kit.WHITE, math.min(banner_time - 1.5, 1), 0.5)
		end

		render2d.PopAlphaMultiplier()
		kit.Pop()
	end
end)
