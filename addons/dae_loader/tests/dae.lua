local T = import("test/environment.lua")
local dae = import("lua/codecs/dae.lua")

local function document(primitives, nodes)
	return [[<?xml version="1.0"?>
<COLLADA version="1.4.1">
	<asset><unit meter="0.01"/><up_axis>Z_UP</up_axis></asset>
	<library_geometries><geometry id="shape" name="shape"><mesh>
		<source id="points">
			<float_array id="points-array" count="15">0 0 0 1 0 0 1 1 0 0 1 0 -5e-1 .5 +0</float_array>
			<technique_common><accessor source="#points-array" count="5" stride="3"/></technique_common>
		</source>
		<source id="uvs">
			<float_array id="uvs-array" count="4">0 0 1 1</float_array>
			<technique_common><accessor source="#uvs-array" count="2" stride="2"/></technique_common>
		</source>
		<vertices id="vertices"><input semantic="POSITION" source="#points"/></vertices>
		]] .. primitives .. [[
	</mesh></geometry></library_geometries>
	<library_nodes><node id="shared"><translate>0 0 2</translate><instance_geometry url="#shape"/></node></library_nodes>
	<library_visual_scenes><visual_scene id="scene">]] .. nodes .. [[</visual_scene></library_visual_scenes>
	<scene><instance_visual_scene url="#scene"/></scene>
</COLLADA>]]
end

local INPUTS = [[<input semantic="VERTEX" source="#vertices" offset="0"/><input semantic="TEXCOORD" source="#uvs" offset="1" set="0"/>]]

-- the positions the triangles are made of, as in "0 1 2, 0 2 3"
local function get_triangles(primitive)
	local out = {}

	for i = 0, primitive.CornerCount - 1, 3 do
		local corners = {}

		for k = 0, 2 do
			corners[k + 1] = primitive.Indices[primitive.Corners[i + k] * primitive.Stride + primitive.Inputs.POSITION.Offset]
		end

		out[#out + 1] = table.concat(corners, " ")
	end

	return table.concat(out, ", ")
end

local function decode(primitives, nodes)
	local data = dae.Decode(document(primitives, nodes or ""))
	return data.Geometries.shape.Primitives[1], data
end

T.Test("collada polygons of any size become triangles", function()
	T(
		get_triangles(decode([[<triangles count="1">]] .. INPUTS .. [[<p>0 0 1 1 2 0</p></triangles>]]))
	)["=="]("0 1 2")
	T(
		get_triangles(
			decode(
				[[<polylist count="2">]] .. INPUTS .. [[<vcount>4 3</vcount><p>0 0 1 0 2 0 3 0 0 1 3 1 4 1</p></polylist>]]
			)
		)
	)["=="]("0 1 2, 0 2 3, 0 3 4")
	T(
		get_triangles(
			decode(
				[[<polygons count="2">]] .. INPUTS .. [[<p>0 0 1 0 2 0 3 0</p><p>0 1 3 1 4 1</p></polygons>]]
			)
		)
	)["=="]("0 1 2, 0 2 3, 0 3 4")
	T(
		get_triangles(
			decode([[<tristrips count="1">]] .. INPUTS .. [[<p>0 0 1 0 3 0 2 0</p></tristrips>]])
		)
	)["=="]("0 1 3, 3 1 2")
end)

T.Test("collada numbers and asset settings", function()
	local primitive, data = decode([[<triangles count="1">]] .. INPUTS .. [[<p>0 0 1 1 2 0</p></triangles>]])
	T(data.UpAxis)["=="]("Z_UP")
	T(data.Unit)["=="](0.01)
	T(primitive.Inputs.POSITION.Source.Data[12])["=="](-0.5)
	T(primitive.Inputs.POSITION.Source.Data[13])["=="](0.5)
	local numbers, count = dae.ParseNumbers(" 1.17549435e-38\n-3 0.12345678901234567 ")
	T(count)["=="](3)
	T(numbers[0])["=="](1.17549435e-38)
	T(numbers[1])["=="](-3)
	T(numbers[2])["=="](0.12345678901234567)
end)

T.Test("collada node transforms apply in order and nodes are instanced", function()
	local _, data = decode(
		"",
		[[<node id="a"><translate>1 0 0</translate><rotate>0 0 1 90</rotate><scale>2 2 2</scale><instance_node url="#shared"/></node>]]
	)
	T(#data.Nodes)["=="](2)
	local m = data.Nodes[1].Matrix
	-- 1 0 0 is scaled to 2 0 0, turned to 0 2 0 and moved to 1 2 0
	T(math.abs(m[1] + m[4] - 1))["<"](1e-9)
	T(math.abs(m[5] + m[8] - 2))["<"](1e-9)
	T(data.Nodes[2].Parent)["=="](1)
	T(data.Nodes[2].Matrix[12])["=="](2)
	T(data.Nodes[2].Instances[1].Geometry)["=="]("shape")
end)
