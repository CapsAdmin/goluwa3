return {
	name = "reactive",
	rich = true,
	category = "Emission",
	params = {
		{name = "Reactive", default = 0.0, getter = "get_reactive"},
	},
	fields = {
		{
			name = "reactive",
			kind = "unorm4",
			default = "0.0",
			material = "get_reactive()",
			readers = {"taa"},
		},
	},
}
