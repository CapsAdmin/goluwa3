local Panel = import("goluwa/render2d/ui/panel.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local MenuSpacer = import("goluwa/render2d/ui/elements/menu_spacer.lua")

local function on_animation(item)
	if item.Pet:IsValid() then item.Pet:SetNewAnimation(item.AnimationID) end
end

local function on_spawn(item)
	if item.Pet:IsValid() then item.Pet:Play(item.Spawn) end
end

local function on_flip(item)
	if item.Pet:IsValid() then item.Pet:Flip() end
end

local function on_clone(item)
	if item.Pet:IsValid() then item.Pet:Clone() end
end

local function on_kill(item)
	if item.Pet:IsValid() then item.Pet:Kill() end
end

local function on_remove(item)
	if item.Pet:IsValid() then item.Pet:Remove() end
end

local GROUP_SIZE = 25

local function animation_label(def, id)
	local anim = def.animations[id]
	return "ID." .. id .. " - " .. (anim and anim.name or "?")
end

local function entry_label(def, entry)
	local text = animation_label(def, entry.id) .. "   (prob " .. entry.probability .. ", only " .. entry.only

	if entry.trigger ~= -1 then
		text = text .. ", trigger " .. animation_label(def, entry.trigger) .. ", " .. entry.direction
	end

	return text .. ")"
end

local function build_rows(pet, rows, first, last)
	local items = {}

	for i = first, last do
		local row = rows[i]
		items[#items + 1] = MenuItem{
			Text = row.text,
			Pet = pet,
			AnimationID = row.animation_id,
			Spawn = row.spawn,
			OnClick = row.spawn and on_spawn or on_animation,
		}
	end

	return items
end

local function rows_submenu(pet, text, rows)
	return MenuItem{
		Text = text .. " (" .. #rows .. ")",
		Disabled = #rows == 0,
		Items = function()
			if #rows <= GROUP_SIZE then return build_rows(pet, rows, 1, #rows) end

			local groups = {}

			for first = 1, #rows, GROUP_SIZE do
				local last = math.min(first + GROUP_SIZE - 1, #rows)
				groups[#groups + 1] = MenuItem{
					Text = first .. " - " .. last,
					Items = function()
						return build_rows(pet, rows, first, last)
					end,
				}
			end

			return groups
		end,
	}
end

local function transition_rows(def, entries)
	local rows = {}

	for i, entry in ipairs(entries or rows) do
		rows[i] = {text = entry_label(def, entry), animation_id = entry.id}
	end

	return rows
end

local function animation_rows(def)
	local ids = {}

	for id in pairs(def.animations) do
		ids[#ids + 1] = id
	end

	table.sort(ids)
	local rows = {}

	for i, id in ipairs(ids) do
		rows[i] = {text = animation_label(def, id), animation_id = id}
	end

	return rows
end

local function spawn_rows(def)
	local rows = {}

	for i, spawn in ipairs(def.spawns) do
		rows[i] = {
			text = "spawn " .. i .. ": " .. animation_label(def, spawn.next) .. "   (prob " .. spawn.probability .. ")",
			spawn = spawn,
		}
	end

	return rows
end

return function(pet)
	local def = pet.Definition
	local anim = pet._anim.def
	local window = pet._window
	local parent = pet:GetParent()
	local info = {
		def.title .. (
			pet:IsChild() and
			" (child " .. pet._child_depth .. ")" or
			""
		),
		animation_label(def, pet._anim.id) .. (
			pet._moving_left and
			", facing left" or
			", facing right"
		),
		"step " .. pet._step .. "/" .. pet._anim.total_steps .. ", interval " .. pet._interval .. " ms",
		"world " .. parent.Name .. (
			window and
			window:IsValid() and
			", on " .. window.Name or
			""
		),
	}
	local items = {}

	for _, text in ipairs(info) do
		items[#items + 1] = MenuItem{Text = text, Disabled = true}
	end

	items[#items + 1] = MenuSpacer{}
	items[#items + 1] = rows_submenu(pet, "Next", transition_rows(def, anim.next))
	items[#items + 1] = rows_submenu(pet, "Border", transition_rows(def, anim.border))
	items[#items + 1] = rows_submenu(pet, "Gravity", transition_rows(def, anim.gravity))
	items[#items + 1] = rows_submenu(pet, "Interact", transition_rows(def, anim.interact))
	items[#items + 1] = rows_submenu(pet, "Spawns", spawn_rows(def))
	items[#items + 1] = rows_submenu(pet, "All animations", animation_rows(def))
	items[#items + 1] = MenuSpacer{}
	items[#items + 1] = MenuItem{Text = "Flip direction", Pet = pet, OnClick = on_flip}
	items[#items + 1] = MenuItem{Text = "Spawn another", Pet = pet, OnClick = on_clone}
	items[#items + 1] = MenuItem{Text = "Kill", Pet = pet, OnClick = on_kill}
	items[#items + 1] = MenuItem{Text = "Remove", Pet = pet, OnClick = on_remove}
	return Panel.OpenContextMenu({}, items)
end
