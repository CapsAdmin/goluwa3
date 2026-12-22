local T = import("test/environment.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local EntityTree = import("goluwa/render2d/ui/widgets/entity_tree.lua")
local clients = import("goluwa/network/clients.lua")

T.Test2D("Entity tree groups the children of a root by owner", function()
	local other = clients.Create("tree_owner_other")
	other:SetNick("zed")
	local root = Entity.New{Name = "tree_owner_root"}
	local mine = Entity.New{Name = "mine", Parent = root}
	local theirs = Entity.New{Name = "theirs", Parent = root}
	local loose = Entity.New{Name = "loose", Parent = root}
	local nested = Entity.New{Name = "nested", Parent = theirs}
	mine:SetOwnedBy(clients.GetLocalClient())
	theirs:SetOwnedBy(other)
	local tree = EntityTree{RootEntities = {root}, GroupByOwner = true}
	tree:Refresh(true)
	local groups = tree:GetItems()[1].Children
	T(#groups)["=="](3)
	T(groups[1].Text)["=="]("you")
	T(groups[2].Text)["=="]("zed")
	T(groups[3].Text)["=="]("none")
	T(groups[1].Children[1].Entity)["=="](mine)
	T(groups[2].Children[1].Entity)["=="](theirs)
	T(groups[3].Children[1].Entity)["=="](loose)
	nested:SetOwnedBy(clients.GetLocalClient())
	tree:ExpandToEntity(nested)
	T(tree:GetItems()[1].Children[2].Children[1].Entity)["=="](theirs)
	loose:SetOwnedBy(other)
	tree:Refresh(true)
	T(#tree:GetItems()[1].Children)["=="](2)
	tree:Remove()
	root:Remove()
end)

T.Test2D("Entity tree without grouping lists children directly", function()
	local root = Entity.New{Name = "tree_plain_root"}
	local child = Entity.New{Name = "child", Parent = root}
	local tree = EntityTree{RootEntities = {root}}
	tree:Refresh(true)
	T(tree:GetItems()[1].Children[1].Entity)["=="](child)
	tree:Remove()
	root:Remove()
end)

T.Test3D("Entity tree lists the material of a shape under it", function()
	local shapes = import("goluwa/entities/shapes.lua")
	local root = Entity.New{Name = "tree_material_root"}
	local sphere = shapes.Sphere{
		Name = "ball",
		Parent = root,
		Material = {Color = Color(1, 0, 0, 1)},
		RigidBody = false,
	}
	local tree = EntityTree{RootEntities = {root}, ShowVirtualChildren = true}
	tree:ExpandToEntity(sphere)
	tree:Refresh(true)
	local node = tree:GetItems()[1].Children[1]
	T(node.Entity)["=="](sphere)
	T(node.Children[1].Text)["=="]("Material")
	T(node.Children[1].Object)["=="](sphere.model.material)
	tree:Remove()
	root:Remove()
end)

T.Test2D("Entity tree rows say what an entity is and whether it is hidden", function()
	local root = Entity.New{Name = "tree_look_root", transform = {}}
	local folder = Entity.New{Name = "folder", Parent = root, transform = {}, visibility = {}}
	local sound = Entity.New{
		Name = "sound",
		Parent = folder,
		transform = {},
		sound_emitter = {},
		look_at = {},
		script = {
			Source = [[
				local META = import("goluwa/objects/objects.lua").CreateTemplate("tree_badge_script")
				META.Icon = "bolt"
				function META:Describe() return "does a thing" end
				return META:Register()
			]],
		},
	}
	local part = Entity.New{Name = "part", Kind = "model", Parent = folder, transform = {}}
	local tree = EntityTree{RootEntities = {root}}
	tree:ExpandToEntity(sound)
	tree:Refresh(true)
	local folder_node = tree:GetItems()[1].Children[1]
	local sound_node, part_node = folder_node.Children[1], folder_node.Children[2]
	T(folder_node.Icon)["=="]("folder")
	T(sound_node.Icon)["=="]("sound")
	T(sound_node.IconColor)["=="]("green")
	-- what else it has is after its name, a script with the icon it says, and hovering says what each does
	T(#sound_node.Badges)["=="](2)
	T(sound_node.Badges[1].Icon)["=="]("target")
	T(sound_node.Badges[2].Icon)["=="]("bolt")
	T(sound_node.Tooltip(sound_node))["=="]("look_at\ntree_badge_script: does a thing")
	T(part_node.Badges)["=="](nil)
	-- an entity whose model is on a child says it is a model
	T(part_node.Icon)["=="]("cube")
	T(folder_node.IsDimmed(folder_node))["=="](nil)
	folder.visibility:AddHider("test")
	-- the hidden one is dimmed and marked, what is under it only dimmed, and both say why
	T(folder_node.IsDimmed(folder_node))["=="]("self")
	T(folder_node.Mark(folder_node))["=="]("eye_off")
	T(folder_node.Tooltip(folder_node))["=="]("hidden: test")
	T(sound_node.IsDimmed(sound_node))["=="]("parent")
	T(sound_node.Mark(sound_node))["=="](nil)
	T(sound_node.Tooltip(sound_node):match("[^\n]+$"))["=="]("hidden with folder: test")
	tree:Remove()
	root:Remove()
end)
