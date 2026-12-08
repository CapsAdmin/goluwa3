local commands = import("goluwa/cli/commands.lua")
local light_fixtures = import("goluwa/render3d/lighting/light_fixtures.lua")

commands.Add("light_fixtures=string[apply]", function(mode)
	if mode == "revert" then
		light_fixtures.Revert()
		return
	end

	local state = light_fixtures.Apply{
		shape = mode ~= "noshape",
		housing = mode ~= "nohousing",
		strays = mode ~= "nostrays",
		drop_ambient = mode == "dropambient",
	}

	for _, line in ipairs(state.report) do
		logn(line)
	end
end)
