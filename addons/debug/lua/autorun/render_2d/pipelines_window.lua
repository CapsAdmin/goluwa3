local commands = import("goluwa/cli/commands.lua")
local objects = import("goluwa/objects/objects.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local pipeline_manifest = import("goluwa/render/pipeline_manifest.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local POLL_INTERVAL = 0.5
local FILTER_HEIGHT = 26
local READY = {live = 4, compiled = 4, ["on disk"] = 3, ["spir-v missing"] = 2, ["never built"] = 1}
local CATEGORIES = {
	{key = "registered", text = "registered"},
	{key = "passes", text = "render3d passes"},
	{key = "variants", text = "material variants"},
	{key = "one_off", text = "one off"},
}

local function get_live_names()
	local live = {}

	for obj in pairs(objects.GetCreated()) do
		if
			(
				obj.Type == "render_easy_pipeline_compute" or
				obj.Type == "render_easy_pipeline_graphics"
			)
			and
			obj.config and
			obj.config.Name and
			not obj.__removed
		then
			live[obj.config.Name] = true
		end
	end

	return live
end

local function get_record_state(name, live)
	if live[name] then return "live" end

	if pipeline_manifest.IsCompiledThisSession(name) then return "compiled" end

	local record = pipeline_manifest.entries[name]

	if not record or not record.shaders then return "never built" end

	if pipeline_manifest.HasShadersOnDisk(record) then return "on disk" end

	return "spir-v missing"
end

local function get_state(compile_name, names, live)
	local status = compile_name and pipeline_registry.status[compile_name]

	if status then return status end

	if not names[1] then return "never built" end

	local state

	for _, name in ipairs(names) do
		local member_state = get_record_state(name, live)

		if not state or READY[member_state] < READY[state] then state = member_state end
	end

	return state
end

local function record_row(name, live, compile_name, owner)
	local record = pipeline_manifest.entries[name]
	return {
		Key = name,
		Text = name,
		Owner = owner,
		State = get_state(compile_name, {name}, live),
		Cold = record and record.cold_milliseconds,
		Seen = record and record.last_seen,
		compile = compile_name,
		names = {name},
	}
end

local function get_rows()
	local live = get_live_names()
	local categories = {registered = {}, passes = {}, variants = {}, one_off = {}}
	local members = {}
	local claimed = {}

	for name, record in pairs(pipeline_manifest.entries) do
		local recipe = record.recipe

		if recipe and recipe.kind == "registry" and pipeline_registry.entries[recipe.entry] then
			members[recipe.entry] = members[recipe.entry] or {}
			list.insert(members[recipe.entry], name)
			claimed[name] = true
		end
	end

	for name, entry in pairs(pipeline_registry.entries) do
		local names = members[name] or {}

		if pipeline_manifest.entries[name] and not claimed[name] then
			list.insert(names, name)
			claimed[name] = true
		end

		table.sort(names)
		local category = entry.group:starts_with("render3d ") and categories.passes or categories.registered
		local owner = entry.group:gsub("^render3d ", "")

		if #names > 1 or (names[1] and names[1] ~= name) then
			local children = {}
			local cold, seen = 0, nil

			for i, member in ipairs(names) do
				local row = record_row(member, live, name, owner)
				children[i] = row
				cold = cold + (row.Cold or 0)
				seen = math.max(seen or 0, row.Seen or 0)
			end

			list.insert(
				category,
				{
					Key = "entry:" .. name,
					Text = name,
					Owner = owner,
					State = get_state(name, names, live),
					Cold = cold > 0 and cold or nil,
					Seen = seen,
					IsFolder = true,
					Children = children,
					compile = name,
					names = names,
				}
			)
		else
			list.insert(category, record_row(name, live, name, owner))
		end
	end

	for name, record in pairs(pipeline_manifest.entries) do
		if not claimed[name] then
			local recipe = record.recipe

			if recipe and recipe.kind == "variant" then
				local compile = pipeline_registry.GetCreate(name) and name or nil
				list.insert(categories.variants, record_row(name, live, compile, recipe.builder))
			else
				list.insert(categories.one_off, record_row(name, live, nil, record.kind))
			end
		end
	end

	local items = {}

	for i, category in ipairs(CATEGORIES) do
		local children = categories[category.key]
		local names = {}

		for _, row in ipairs(children) do
			for _, name in ipairs(row.names) do
				list.insert(names, name)
			end
		end

		items[i] = {
			Key = "category:" .. category.key,
			Text = category.text,
			Owner = #children .. " rows",
			IsFolder = true,
			Children = children,
			names = names,
		}
	end

	return {items = items, compiling = pipeline_registry.IsCompiling(), progress = pipeline_registry.progress}
end

local function for_each_row(node, callback)
	if node.Children then
		for _, child in ipairs(node.Children) do
			for_each_row(child, callback)
		end
	end

	callback(node)
end

local function needs_compile(state)
	return READY[state] and READY[state] < READY.compiled or state:starts_with("failed")
end

local function compile_rows(node)
	local queued = {}

	for_each_row(node, function(row)
		if row.compile and not queued[row.compile] and needs_compile(row.State) then
			queued[row.compile] = true
			pipeline_registry.Compile(row.compile)
		end
	end)
end

local function forget_rows(node)
	for_each_row(node, function(row)
		if row.Children then return end

		if node == row or not row.compile and row.State ~= "live" and row.State ~= "compiled" then
			pipeline_manifest.Remove(row.Key)
		end
	end)
end

local function matches(node, filter)
	if filter == "" then return true end

	return node.Text:lower():find(filter, 1, true) or
		node.Owner and
		node.Owner:lower():find(filter, 1, true) or
		node.State and
		node.State:find(filter, 1, true)
end

local function filter_items(items, filter)
	if filter == "" then return items end

	local out = {}

	for _, node in ipairs(items) do
		if node.Children then
			local children = filter_items(node.Children, filter)

			if children[1] or matches(node, filter) then
				out[#out + 1] = table.merge(table.copy(node), {Children = children[1] and children or node.Children})
			end
		elseif matches(node, filter) then
			out[#out + 1] = node
		end
	end

	return out
end

local function format_age(time)
	if not time then return "" end

	local seconds = os.time() - time

	if seconds < 60 then return "now" end

	if seconds < 3600 then return math.floor(seconds / 60) .. " min" end

	if seconds < 86400 then return math.floor(seconds / 3600) .. " h" end

	return math.floor(seconds / 86400) .. " d"
end

local COLUMNS = {
	{Key = "Text", Text = "Name", Grow = true, MinWidth = 220},
	{Key = "Owner", Text = "Owner", Width = 150},
	{Key = "State", Text = "State", Width = 120},
	{
		Key = "Cold",
		Text = "Driver ms",
		Width = 80,
		Format = |value|->value and string.format("%.0f", value) or "",
	},
	{Key = "Seen", Text = "Last seen", Width = 80, Format = format_age},
}
local PipelinesView = react.Component(
	||-> do
		local snapshot = react.UsePoll(get_rows, POLL_INTERVAL)
		local filter, set_filter = react.UseState("")
		local selected, set_selected = react.UseState(nil)
		local all = {Children = snapshot.items}
		local progress = snapshot.progress
		local summary = snapshot.compiling and
			string.format("compiling %d / %d", progress.done + progress.failed, progress.total) or
			progress.total > 0 and
			string.format("compiled %d, failed %d", progress.done, progress.failed) or
			""
		return ui.Window{
			Title = "PIPELINES",
			Pinnable = true,
			HudFitHeight = false,
			Size = Vec2(760, 560),
			MinSize = Vec2(560, 300),
			layout = {FitHeight = false, FitWidth = false},
		}{
			ui.Column{layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, AlignmentX = "stretch", ChildGap = 6}}{
				ui.Row{layout = {GrowWidth = 1, ChildGap = 8, AlignmentY = "center"}}{
					ui.Button{Text = "Compile all", OnClick = ||->compile_rows(all)},
					ui.Button{
						Text = "Compile selected",
						Mode = "outline",
						Disabled = selected == nil,
						OnClick = ||->compile_rows(selected),
					},
					ui.Button{
						Text = "Forget selected",
						Mode = "outline",
						Disabled = selected == nil,
						OnClick = ||->forget_rows(selected),
					},
					ui.Text{Text = summary, Color = "text_disabled", IgnoreMouseInput = true},
				},
				ui.TextEdit{
					Hint = "filter by name, owner or state",
					Wrap = false,
					ScrollX = false,
					ScrollY = false,
					ScrollbarVisible = false,
					Size = Vec2(0, FILTER_HEIGHT),
					MinSize = Vec2(0, FILTER_HEIGHT),
					MaxSize = Vec2(0, FILTER_HEIGHT),
					OnTextChanged = |_,text|->set_filter(text:lower():match("^%s*(.-)%s*$")),
					layout = {GrowWidth = 1},
				},
				ui.TreeTable{
					Items = filter_items(snapshot.items, filter),
					Columns = COLUMNS,
					OnSelect = set_selected,
					layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false},
				},
			},
		}
	end
)
desktop.RegisterProgram{
	Name = "Pipelines",
	Icon = "layers",
	Create = function()
		return react.Mount(PipelinesView{}, Panel.World):GetEntity()
	end,
}

commands.Add("pipelines", function()
	desktop.Toggle("Pipelines")
end)

commands.Add("pipelines_compile_all", function()
	compile_rows({Children = get_rows().items})
end)
