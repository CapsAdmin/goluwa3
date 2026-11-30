local T = import("test/environment.lua")
local props = import("lua/props/props.lua")

T.Test3D("every props preset builds, is the same for the same seed and stands on the ground (at its height when it has one)", function()
	for category, presets in pairs(props.presets) do
		for name, entry in pairs(presets) do
			local parts = props.Build(entry.generator, entry.config)
			T(#parts > 0)["=="](true)
			local resolved = props.Resolve(entry.generator, entry.config)
			local low, high = math.huge, -math.huge

			for _, part in ipairs(parts) do
				T(part.material ~= nil)["=="](true)
				local vertices = part.mesh.packed.vertices

				for i = 0, part.mesh:GetVertexCount() - 1 do
					low, high = math.min(low, vertices[i].position[1]), math.max(high, vertices[i].position[1])
				end
			end

			T(math.abs(low) < 1e-4)["=="](true)

			if resolved.height then
				T(math.abs(high - resolved.height) < 0.01)["=="](true)
			end

			props.cache = {}
			local again = props.Build(entry.generator, entry.config)
			T(again[1].mesh:GetVertexCount())["=="](parts[1].mesh:GetVertexCount())
		end
	end
end)
