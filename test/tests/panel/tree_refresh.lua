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

T.Test2D("a tree with one root can show it as a header with what is under it at the left edge", function()
	local items = {
		{
			Key = "root",
			Text = "root",
			Children = {
				{Key = "a", Text = "a", Children = {{Key = "a1", Text = "a1"}}},
				{Key = "b", Text = "b"},
			},
		},
	}
	local tree = Tree{Items = items, FlattenSingleRoot = true}
	local root = tree._row_infos.root
	-- the header is open without having been opened
	T(tree:is_expanded(root.node, root.path, "root", true))["=="](true)
	T(tree:is_header(root.node))["=="](true)
	tree:ExpandAll()
	-- a1 is two levels down and is drawn one level down, beside the line of a, which has b after it
	local guides = tree:get_guide_meta(tree._row_infos.a1.meta)
	T(guides.level)["=="](1)
	T(guides.continuations[1])["=="](true)
	T(guides.continuations[2])["=="](nil)
	-- only the rows right under the header have a line up to it
	T(tree:get_guide_meta(tree._row_infos.a.meta).joined)["=="](true)
	T(guides.joined)["=="](false)
	-- with a second root it is a tree as usual
	items[2] = {Key = "other", Text = "other"}
	tree:SetItems(items)
	T(tree:get_guide_meta(tree._row_infos.a.meta).level)["=="](1)
	T(tree:is_header(tree._row_infos.root.node))["=="](false)
	tree:Remove()
end)
