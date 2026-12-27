-- the clothes editor on an outfit, with one of its garments selected. Without an outfit it stays at what it had open
return function(outfit, garment)
	return import("lua/procedural/editor.lua")(
		import("lua/body/body.lua"),
		outfit or "tweed_suit",
		{Title = "CLOTHES EDITOR", Show = outfit ~= nil, Focus = garment}
	)
end
