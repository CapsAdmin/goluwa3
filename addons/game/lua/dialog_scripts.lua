local dialog = import("lua/dialog.lua")
local BARNEY = "vo/npc/barney/"
local ZOMBIE_IDLES = {}

for i = 1, 14 do
	ZOMBIE_IDLES[i] = "npc/zombie/zombie_voice_idle" .. i .. ".wav"
end

dialog.RegisterVoice("zombie", ZOMBIE_IDLES)

local function line(text, file)
	return {Text = text, Sound = BARNEY .. file .. ".wav"}
end

local function is_following(context)
	return context.npc.ai_controller.leader == context.user
end

local function toggle_follow(context)
	local agent = context.npc.ai_controller

	if agent:HasAuthority() then agent:ToggleLeader(context.user) end
end

local function follow_text(context)
	return is_following(context) and "Wait here." or "Follow me."
end

local function follow_node(context)
	return is_following(context) and "following" or "waiting"
end

dialog.Register(
	"barney",
	{
		Name = "Barney",
		Start = "greeting",
		Nodes = {
			greeting = {
				Say = {
					line("Oh, yeah!", "ba_ohyeah"),
					line("Just like old times, huh?", "ba_oldtimes"),
				},
				Choices = {
					{Text = "What are you up to?", Next = "busy"},
					{Text = "Seen any trouble around?", Next = "trouble"},
					{Text = follow_text, Do = toggle_follow, Next = follow_node},
					{Text = "Never mind.", Next = "bye"},
				},
			},
			busy = {
				Say = {
					line("Could use a little help here.", "ba_littlehelphere"),
					line("Hurry up!", "ba_hurryup"),
				},
				Choices = {
					{Text = "Take it easy.", Next = "laugh"},
					{Text = "Let's talk about something else.", Next = "greeting"},
				},
			},
			trouble = {
				Say = {
					line("Soldiers!", "ba_soldiers"),
					line("Here they come!", "ba_heretheycome01"),
					line("Look out!", "ba_lookout"),
				},
				Choices = {
					{Text = "Where?", Next = "danger"},
					{Text = "I was only asking.", Next = "laugh"},
					{Text = "Let's talk about something else.", Next = "greeting"},
				},
			},
			danger = {
				Say = {
					line("Get down!", "ba_getdown"),
					line("Damn it!", "ba_damnit"),
				},
				Choices = {
					{Text = "Cover me.", Next = "bringiton"},
					{Text = "Let's talk about something else.", Next = "greeting"},
				},
			},
			bringiton = {
				Say = {
					line("Bring it on!", "ba_bringiton"),
				},
				Choices = {
					{Text = "Right.", End = true},
					{Text = "Let's talk about something else.", Next = "greeting"},
				},
			},
			laugh = {
				Say = {line("Ha ha ha!", "ba_laugh02")},
				Choices = {
					{Text = "Let's talk about something else.", Next = "greeting"},
					{Text = "See you around.", Next = "bye"},
				},
			},
			following = {
				Say = {
					line("I'm with you.", "ba_imwithyou"),
					line("Let's go.", "ba_letsgo"),
				},
				Choices = {{Text = "Come on.", End = true}},
			},
			waiting = {
				Say = {line("No problem.", "ba_no02")},
				Choices = {{Text = "Thanks.", End = true}},
			},
			bye = {
				Say = {line("Let's do it.", "ba_letsdoit")},
				Choices = {{Text = "Bye.", End = true}},
			},
		},
	}
)
dialog.Register(
	"zombie",
	{
		Name = "Zombie",
		Voice = "zombie",
		Start = "greeting",
		Nodes = {
			greeting = {
				Say = {"Uhhhh... Hrrrngh.", "Hungry. Uhhh."},
				Choices = {
					{Text = "How are you feeling?", Next = "feeling"},
					{Text = "What is your name?", Next = "name"},
					{Text = follow_text, Do = toggle_follow, Next = follow_node},
					{Text = "Goodbye.", Next = "bye"},
				},
			},
			feeling = {
				Say = {"Hrrrr... always hungry. Always. Uuuuh.", "Cold. Hnnngh."},
				Choices = {
					{Text = "I will find you something to eat.", Next = "greeting"},
					{Text = "Let's talk about something else.", Next = "greeting"},
				},
			},
			name = {
				Say = {"Nnnnn... name? Mmmm. Hrrr... Gordon?", "Gordon! Hrrrrr. Gordon."},
				Choices = {
					{Text = "No, I am Gordon.", Next = "confused"},
					{Text = "Let's talk about something else.", Next = "greeting"},
				},
			},
			confused = {
				Say = {"Uhhh?! Grrrrh... uh."},
				Choices = {{Text = "Let's talk about something else.", Next = "greeting"}},
			},
			following = {
				Say = {"Hnnnn. Grrh. Uhhh."},
				Choices = {{Text = "Come on.", End = true}},
			},
			waiting = {
				Say = {"Uuuuuh... hrrrnnn."},
				Choices = {{Text = "Stay.", End = true}},
			},
			bye = {
				Say = {"Nnnnghhh..."},
				Choices = {{Text = "Bye.", End = true}},
			},
		},
	}
)
