local T = import("test/environment.lua")
local editor_document = import("lua/editor_document.lua")

local function names(document)
	return table.concat(list.map(document.History:GetEntries(), |entry|->entry.Name), ",")
end

T.Test("an editor document names its steps after what changed and only merges changes of the same thing", function()
	local document = editor_document.New({Speed = {1, 2}, Size = 1, Layers = {{Alpha = 1}}}, {Speed = {1, 2}, Size = 1, Layers = {{Alpha = 1}}})
	T(document:IsDirty())["=="](false)
	T(document:Commit())["=="](false)
	document.Data.Size = 2
	document:Commit()
	document.Data.Size = 3
	document:Commit()
	document.Data.Speed[1] = 5
	document:Commit()
	document.Data.Speed[2] = 6
	document:Commit()
	document.Data.Layers[1].Alpha = 0
	document:Commit()
	document.Data.Layers[2] = {Alpha = 1}
	document:Commit(true)
	document.Data.Size = 4
	document:Commit(true)
	document.Data.Size = 5
	document:Commit(true)
	T(names(document))["=="]("Size,Speed,Layers 1 / Alpha,add to Layers,Size,Size")
	T(document:IsDirty())["=="](true)
	document:Step(false)
	T(document.Data.Size)["=="](4)
	document.History:GoTo(0)
	T(document.Data.Size)["=="](1)
	T(document.Data.Speed[1])["=="](1)
	T(document:IsDirty())["=="](false)
	document:Step(true)
	T(document.Data.Size)["=="](3)
	document:MarkSaved()
	T(document:IsDirty())["=="](false)
	document:Step(false)
	T(document:IsDirty())["=="](true)
	document.Data.Size = 9
	document:Commit()
	T(document.History:CanRedo())["=="](false)
	document:Adopt({Size = 1}, "revert to file")
	document:Step(false)
	T(document.Data.Size)["=="](9)
	T(document.Data.Speed[2])["=="](2)
end)

T.Test("an editor document outlives being closed until something else changes what is registered", function()
	local documents = {}
	local registered = {Size = 1}
	local create = ||->editor_document.New(table.copy(registered), {Size = 1})
	local document = editor_document.Open(documents, "a", registered, create)
	document.Data.Size = 2
	document:Commit()
	registered = {Size = 2}
	document.Applied = registered
	T(editor_document.Open(documents, "a", registered, create))["=="](document)
	registered = {Size = 7}
	local other = editor_document.Open(documents, "a", registered, create)
	T(other)["~="](document)
	T(other:IsDirty())["=="](true)
end)
