local T = import("test/environment.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local utf8 = import("goluwa/string/utf8.lua")
local pretext = import("goluwa/pretext/init.lua")

local function new_mock_font()
	local font = {}

	function font:GetTextSize(str)
		str = tostring(str or "")
		local lines = str:split("\n", true)
		local width = 0

		for _, line in ipairs(lines) do
			local line_width = 0

			for _, char in ipairs(utf8.to_list(line)) do
				if char == "\t" then
					line_width = line_width + 32
				else
					line_width = line_width + 8
				end
			end

			width = math.max(width, line_width)
		end

		return width, math.max(1, #lines) * 8
	end

	function font:MeasureText(str)
		return self:GetTextSize(str)
	end

	function font:GetLineHeight()
		return 8
	end

	function font:GetSpaceAdvance()
		return 8
	end

	function font:GetTabAdvance(space_width, tab_size, current_width)
		return (space_width or 8) * (tab_size or 4)
	end

	function font:GetGlyphAdvance(char)
		return 8
	end

	function font:GetSpacing()
		return 0
	end

	function font:GetAscent()
		return 8
	end

	function font:GetDescent()
		return 0
	end

	function font:DrawText() end

	function font:WrapString(str, width)
		return pretext.wrap_text(str, width, self)
	end

	return font
end

T.Test2D("text component wrapped caret movement uses layout", function()
	local pnl = Panel.New{
		Name = "wrapped_text_component",
		transform = true,
		text = true,
	}
	pnl.transform:SetSize(Vec2(16, 64))
	pnl.text:SetFont(new_mock_font())
	pnl.text:SetEditable(true)
	pnl.text:SetWrap(true)
	pnl.text:SetText("abcdefgh")
	local second_line = pnl.text.wrap_layout_info.ranges[2]
	pnl.text.editor:SetCursor(1)
	T(pnl.text:GetLineColFromIndex(1))["=="](1, 1)
	pnl.text.editor:OnKeyInput("down")
	T(pnl.text.editor.Cursor)["=="](second_line.start)
	T(pnl.text:GetLineColFromIndex(pnl.text.editor.Cursor))["=="](2, 1)
	pnl:Remove()
end)

T.Test2D("text component wrapped hit testing uses layout", function()
	local pnl = Panel.New{
		Name = "wrapped_text_hit_test",
		transform = true,
		text = true,
	}
	pnl.transform:SetSize(Vec2(16, 64))
	pnl.text:SetFont(new_mock_font())
	pnl.text:SetWrap(true)
	pnl.text:SetText("abcdefgh")
	local lx, ly = pnl.text:GetTextOffset()
	local font = pnl.text:GetFont()
	local third_line = pnl.text.wrap_layout_info.ranges[3]
	local y = ly + font:GetLineHeight() * 2 + font:GetLineHeight() * 0.5
	local index = pnl.text:GetIndexAtPosition(lx + 1, y)
	T(index)["=="](third_line.start)
	T(pnl.text:GetLineColFromIndex(index))["=="](3, 1)
	pnl:Remove()
end)

T.Test2D("text component justified hit testing respects stretched spaces", function()
	local pnl = Panel.New{
		Name = "justified_text_hit_test",
		transform = true,
		text = true,
	}
	pnl.text:SetFont(new_mock_font())
	pnl.text:SetWrap(true)
	pnl.text:SetJustify(true)
	pnl.text:SetText("a b c d e f g h")
	pnl.transform:SetSize(Vec2(60, 64))
	local lx, ly = pnl.text:GetTextOffset()
	local line = pnl.text.wrap_layout_info.display_lines[1]
	assert(line and line.justified, "expected first line to be justified")
	local x_between_c_and_d = lx + line.positions[7] - 1
	local index = pnl.text:GetIndexAtPosition(x_between_c_and_d, ly + 4)
	T(index)["=="](7)
	pnl:Remove()
end)

T.Test2D("wrapped editable text preserves repeated trailing spaces", function()
	local parent = Panel.New{
		Name = "wrapped_editable_text_spaces_parent",
		transform = true,
	}
	local child = Panel.New{
		Name = "wrapped_editable_text_spaces",
		transform = true,
		text = true,
	}
	parent:AddChild(child)
	parent.transform:SetSize(Vec2(128, 32))
	child.text:SetWrapToParent(true)
	child.text:SetFont(new_mock_font())
	child.text:SetEditable(true)
	child.text:SetWrap(true)
	child.text:SetText("hello   ")
	T(child.text.wrap_layout_info.lines[1])["=="]("hello   ")
	T(child.text:GetLineColFromIndex(9))["=="](1, 9)
	child:Remove()
	parent:Remove()
end)

T.Test2D("wrapped editable text preserves tabs in layout positions", function()
	local parent = Panel.New{
		Name = "wrapped_editable_text_tabs_parent",
		transform = true,
	}
	local child = Panel.New{
		Name = "wrapped_editable_text_tabs",
		transform = true,
		text = true,
	}
	parent:AddChild(child)
	parent.transform:SetSize(Vec2(128, 32))
	child.text:SetWrapToParent(true)
	child.text:SetFont(new_mock_font())
	child.text:SetEditable(true)
	child.text:SetWrap(true)
	child.text:SetText("\t\tX")
	local line = child.text.wrap_layout_info.display_lines[1]
	T(child.text.wrap_layout_info.lines[1])["=="]("\t\tX")
	T(line.positions[2])["=="](32)
	T(line.positions[3])["=="](64)
	child:Remove()
	parent:Remove()
end)

T.Test2D("wrapped text layout measure respects current width", function()
	local pnl = Panel.New{
		Name = "wrapped_text_layout_measure",
		transform = true,
		layout = true,
		text = true,
	}
	pnl.text:SetFont(new_mock_font())
	pnl.text:SetWrap(true)
	pnl.text:SetText("wrap should not widen the parent layout to the full sentence")
	pnl.transform:SetSize(Vec2(60, 64))
	local size = pnl.layout:Measure()
	T(size.x)["=="](60)
	assert(size.y > 8, "expected wrapped text height to grow beyond one line")
	pnl:Remove()
end)

T.Test2D("wrapped text layout measure respects parent width when WrapToParent is enabled", function()
	local parent = Panel.New{
		Name = "wrapped_text_parent",
		transform = true,
		layout = true,
	}
	local child = Panel.New{
		Name = "wrapped_text_child",
		transform = true,
		layout = true,
		text = true,
	}
	parent:AddChild(child)
	child.text:SetFont(new_mock_font())
	child.text:SetWrap(true)
	child.text:SetWrapToParent(true)
	child.text:SetText("wrap should follow the parent width")
	parent.transform:SetSize(Vec2(120, 80))
	local size = child.layout:Measure()
	T(size.x)["=="](120)
	assert(size.y > 8, "expected wrapped text height to grow beyond one line")
	child:Remove()
	parent:Remove()
end)

T.Test2D("text component caret moves to new line after trailing newline", function()
	local pnl = Panel.New{
		Name = "caret_newline_test",
		transform = true,
		text = true,
	}
	pnl.transform:SetSize(Vec2(100, 64))
	pnl.text:SetFont(new_mock_font())
	pnl.text:SetEditable(true)
	pnl.text:SetWrap(true)
	pnl.text:SetWrapToParent(true)
	pnl.text:SetText("foo")
	pnl.text.editor:SetCursor(#pnl.text:GetText() + 1)
	pnl.text.editor:OnKeyInput("enter")
	T(pnl.text:GetText())["=="]("foo\n")
	T(pnl.text.editor.Cursor)["=="](5)
	local line, col = pnl.text:GetLineColFromIndex(pnl.text.editor.Cursor)
	T(line)["=="](2)
	T(col)["=="](1)
	T(#pnl.text.wrap_layout_info.lines)["=="](2)
	T(pnl.text.wrap_layout_info.lines[2])["=="]("")
	pnl:Remove()
end)

T.Test2D("changing a text without changing its size does not dirty the layout", function()
	local Text = import("goluwa/render2d/ui/elements/text.lua")
	local fixed = Text{Text = "abc", Elide = true, Size = Vec2(100, 20), layout = {FitWidth = false}}
	fixed:SetParent(Panel.World)
	fixed.layout:UpdateLayout()
	T(fixed.layout.Dirty)["=="](false)
	fixed.text:SetText("abd")
	T(fixed.layout.Dirty)["=="](false)
	local fit = Text{Text = "abc"}
	fit:SetParent(Panel.World)
	fit.layout:UpdateLayout()
	T(fit.layout.Dirty)["=="](false)
	fit.text:SetText("a much longer text")
	T(fit.layout.Dirty)["=="](true)
	fixed:Remove()
	fit:Remove()
end)

T.Test2D("the numpad enter types a newline into a focused text like enter", function()
	local objects = import("goluwa/objects/objects.lua")
	local pnl = Panel.New{
		Parent = Panel.World,
		Name = "numpad_enter_test",
		transform = true,
		text = true,
	}
	pnl.transform:SetSize(Vec2(100, 64))
	pnl.text:SetFont(new_mock_font())
	pnl.text:SetEditable(true)
	pnl.text:SetText("foo")
	pnl.text.editor:SetCursor(#pnl.text:GetText() + 1)
	objects.SetFocusedObject(pnl)
	pnl:CallLocalEvent("OnKeyInput", "numpad_enter", true)
	T(pnl.text:GetText())["=="]("foo\n")
	objects.SetFocusedObject(NULL)
	pnl:Remove()
end)
