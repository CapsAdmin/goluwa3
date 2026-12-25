local react = import("goluwa/render2d/ui/react.lua")
local HistoryView = import("lua/history_view.lua")
local editor_history = import("lua/editor_history.lua")
return function(props)
	props = table.shallow_copy(props or {})
	props.History = editor_history.history
	return react.OpenWindow("EditorHistoryWindow", HistoryView, props)
end
