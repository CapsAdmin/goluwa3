local T = import("test/environment.lua")
local Tree = import("goluwa/render2d/ui/widgets/tree.lua")

local function make_items()
	return {
		{
			Key = "root",
			Text = "root",
			Children = {{Key = "a", Text = "a"}, {Key = "b", Text = "b"}},
		},
		{Key = "other", Text = "other"},
	}
end

T.Test2D("tree rebuilds its rows instead of adding another copy on every refresh", function()
	local tree = Tree{Items = make_items()}
	local count = #tree:GetChildren()
	T(count)[">"](0)

	for _ = 1, 3 do
		tree:SetItems(make_items())
		T(#tree:GetChildren())["=="](count)
	end

	tree:Remove()
end)

T.Test2D("rows added when a branch is rebuilt keep the lines of the levels above them", function()
	local tree = Tree{
		Items = {
			{
				Key = "root",
				Text = "root",
				Children = {
					{Key = "a", Text = "a", Children = {{Key = "a1", Text = "a1"}}},
					{Key = "b", Text = "b"},
				},
			},
			{Key = "other", Text = "other"},
		},
	}
	tree:ExpandAll()
	local before = tree._row_infos.a1.meta.continuations
	T(before[1])["=="](true)
	T(before[2])["=="](true)
	tree:refresh_branch_children("a")
	local after = tree._row_infos.a1.meta.continuations
	T(after[1])["=="](true)
	T(after[2])["=="](true)
	tree:Remove()
end)
