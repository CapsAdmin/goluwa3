local lua_program = {}
-- turns a Lua function of a place into a list of simple steps that a shader can go through (lua_compute.lua), with all
-- it calls written out in place, so that one formula runs on both and nothing has to be compiled for a new one. It reads
-- the source of the function and the upvalues it has now. All that is known is worked out here: numbers from upvalues
-- and tables, and branches on them. What it can not do is an error: strings, changed upvalues, loops without a known
-- count, while, varargs
local lex, parse

do
	local KEYWORDS = {}

	for word in (
		"and break do else elseif end false for function goto if in local nil not or repeat return then true until while"
	):gmatch("%a+") do
		KEYWORDS[word] = true
	end

	function lex(code)
		local tokens, at, line = {}, 1, 1

		local function push(kind, value)
			tokens[#tokens + 1] = {kind = kind, value = value, line = line}
		end

		while at <= #code do
			local space = code:match("^[ \t\r]+", at)
			local level = code:match("^%-%-%[(=*)%[", at) or code:match("^%[(=*)%[", at)

			if space then
				at = at + #space
			elseif code:sub(at, at) == "\n" then
				at, line = at + 1, line + 1
			elseif level then
				local _, stop = code:find("]" .. level .. "]", at, true)
				stop = stop or #code

				if code:sub(at, at) == "[" then push("string", "") end

				for _ in code:sub(at, stop):gmatch("\n") do
					line = line + 1
				end

				at = stop + 1
			elseif code:sub(at, at + 1) == "--" then
				at = code:find("\n", at, true) or #code + 1
			else
				local word = code:match("^[%a_][%w_]*", at)
				local number = not word and
					(
						code:match("^0[xX]%x+", at) or
						code:match("^%d+%.?%d*[eE][+-]?%d+", at) or
						code:match("^%.%d+[eE][+-]?%d+", at) or
						code:match("^%d+%.?%d*", at) or
						code:match("^%.%d+", at)
					)
				local quote = code:match("^[\"']", at)

				if word then
					push(KEYWORDS[word] and "symbol" or "name", word)
					at = at + #word
				elseif number then
					push("number", tonumber(number))
					at = at + #number
				elseif quote then
					local stop = at + 1

					while code:sub(stop, stop) ~= quote do
						if stop > #code then error("unfinished string", 0) end

						stop = stop + (code:sub(stop, stop) == "\\" and 2 or 1)
					end

					push("string", code:sub(at + 1, stop - 1))
					at = stop + 1
				else
					local symbol = code:match("^%.%.%.", at) or
						code:match("^[=~<>]=", at) or
						code:match("^%.%.", at) or
						code:sub(at, at)
					push("symbol", symbol)
					at = at + #symbol
				end
			end
		end

		push("symbol", "<eof>")
		return tokens
	end

	local PRIORITY = {
		["or"] = {1, 1},
		["and"] = {2, 2},
		["<"] = {3, 3},
		[">"] = {3, 3},
		["<="] = {3, 3},
		[">="] = {3, 3},
		["=="] = {3, 3},
		["~="] = {3, 3},
		[".."] = {5, 4},
		["+"] = {6, 6},
		["-"] = {6, 6},
		["*"] = {7, 7},
		["/"] = {7, 7},
		["%"] = {7, 7},
		["^"] = {10, 9},
	}
	local UNARY = 8

	-- the function whose word is at a token
	function parse(tokens, at)
		local expression, block, body

		local function is(symbol)
			return tokens[at].kind == "symbol" and tokens[at].value == symbol
		end

		local function accept(symbol)
			if is(symbol) then
				at = at + 1
				return true
			end
		end

		local function expect(symbol)
			if not accept(symbol) then
				error(
					(
						"line %d: expected %s, got %s"
					):format(tokens[at].line, symbol, tostring(tokens[at].value)),
					0
				)
			end
		end

		local function name()
			if tokens[at].kind ~= "name" then
				error(("line %d: expected a name"):format(tokens[at].line), 0)
			end

			at = at + 1
			return tokens[at - 1].value
		end

		local function list()
			local out = {expression(0)}

			while accept(",") do
				out[#out + 1] = expression(0)
			end

			return out
		end

		local function suffixed()
			local line = tokens[at].line
			local node

			if accept("(") then
				node = {op = "paren", line = line, expression(0)}
				expect(")")
			else
				node = {op = "name", line = line, name = name()}
			end

			while true do
				line = tokens[at].line

				if accept(".") then
					node = {op = "index", line = line, node, {op = "constant", value = name()}}
				elseif accept("[") then
					node = {op = "index", line = line, node, expression(0)}
					expect("]")
				elseif accept("(") then
					local arguments = is(")") and {} or list()
					expect(")")
					node = {op = "call", line = line, node, arguments = arguments}
				elseif is(":") or is("{") or tokens[at].kind == "string" then
					error(("line %d: only plain calls can be translated"):format(line), 0)
				else
					return node
				end
			end
		end

		local function simple()
			local token = tokens[at]

			if token.kind == "number" or token.kind == "string" then
				at = at + 1
				return {op = "constant", line = token.line, value = token.value}
			end

			if accept("nil") then return {op = "constant", line = token.line} end

			if accept("true") then
				return {op = "constant", line = token.line, value = true}
			end

			if accept("false") then
				return {op = "constant", line = token.line, value = false}
			end

			if accept("function") then
				return {op = "function", line = token.line, body = body()}
			end

			if is("{") or is("...") then
				error(("line %d: tables and varargs can not be translated"):format(token.line), 0)
			end

			return suffixed()
		end

		function expression(limit)
			local left
			local line = tokens[at].line

			if is("not") or is("-") or is("#") then
				local op = tokens[at].value
				at = at + 1
				left = {op = op == "-" and "negate" or op, line = line, expression(UNARY)}
			else
				left = simple()
			end

			while tokens[at].kind == "symbol" do
				local op = tokens[at].value
				local priority = PRIORITY[op]

				if not priority or priority[1] <= limit then break end

				line = tokens[at].line
				at = at + 1
				left = {op = op, line = line, left, expression(priority[2])}
			end

			return left
		end

		local function statement()
			local line = tokens[at].line

			if accept("local") then
				if is("function") then
					error(("line %d: a function in a function can not be translated"):format(line), 0)
				end

				local names = {name()}

				while accept(",") do
					names[#names + 1] = name()
				end

				return {op = "local", line = line, names = names, values = accept("=") and list() or {}}
			end

			if accept("if") then
				local node = {op = "if", line = line}

				repeat
					local condition = expression(0)
					expect("then")
					node[#node + 1] = {condition = condition, block = block()}				
				until not accept("elseif")

				if accept("else") then node.otherwise = block() end

				expect("end")
				return node
			end

			if accept("for") then
				local variable = name()
				expect("=")
				local range = list()
				expect("do")
				local inner = block()
				expect("end")
				return {op = "for", line = line, name = variable, range = range, block = inner}
			end

			if accept("do") then
				local inner = block()
				expect("end")
				return {op = "do", line = line, block = inner}
			end

			if accept("return") then
				local ends = is("end") or is("else") or is("elseif") or is("until") or is(";")
				local node = {op = "return", line = line, values = ends and {} or list()}
				accept(";")
				return node
			end

			if tokens[at].kind == "symbol" and not is("(") then
				error(
					("line %d: %s can not be translated"):format(line, tostring(tokens[at].value)),
					0
				)
			end

			local first = suffixed()

			if first.op == "call" then
				return {op = "call_statement", line = line, call = first}
			end

			local targets = {first}

			while accept(",") do
				targets[#targets + 1] = suffixed()
			end

			expect("=")
			return {op = "assign", line = line, targets = targets, values = list()}
		end

		function block()
			local out = {}

			while not (is("end") or is("else") or is("elseif") or is("until") or is("<eof>")) do
				if not accept(";") then out[#out + 1] = statement() end
			end

			return out
		end

		function body()
			expect("(")
			local parameters = {}

			if not is(")") then
				repeat
					if is("...") then error("varargs can not be translated", 0) end

					parameters[#parameters + 1] = name()				
				until not accept(",")
			end

			expect(")")
			local inner = block()
			local last = tokens[at].line
			expect("end")
			return {parameters = parameters, block = inner, last = last}
		end

		expect("function")

		while tokens[at].kind == "name" or is(".") or is(":") do
			at = at + 1
		end

		return body()
	end
end

-- the names that a function sets after they were made, and how many values it returns
local function inspect(node, tree)
	if node.op == "assign" then
		for _, target in ipairs(node.targets) do
			if target.op == "name" then tree.assigned[target.name] = true end
		end
	elseif node.op == "local" and #node.values == 0 then
		for _, name in ipairs(node.names) do
			tree.assigned[name] = true
		end
	elseif node.op == "return" then
		tree.returns = math.max(tree.returns, #node.values)
	end

	for _, child in pairs(node) do
		if type(child) == "table" then inspect(child, tree) end
	end
end

local get_tree

do
	local lexed, trees, by_function = {}, {}, setmetatable({}, {__mode = "k"})

	local function get_tokens(source)
		if not lexed[source] then
			local code = source

			if source:sub(1, 1) == "@" then
				local file = assert(io.open(source:sub(2), "rb"))
				code = file:read("*a")
				file:close()
			end

			lexed[source] = lex(code)
		end

		return lexed[source]
	end

	function get_tree(f)
		if by_function[f] then return by_function[f] end

		local info = debug.getinfo(f, "Su")

		if info.what == "C" then error("a function of C can not be translated", 0) end

		local key = info.source .. "\0" .. info.linedefined .. "\0" .. info.lastlinedefined
		local found = trees[key]

		if not found then
			local tokens = get_tokens(info.source)

			for at, token in ipairs(tokens) do
				if token.line > info.linedefined then break end

				if
					token.line == info.linedefined and
					token.kind == "symbol" and
					token.value == "function"
				then
					local ok, tree = pcall(parse, tokens, at)

					if not ok then error(tree, 0) end

					if tree.last == info.lastlinedefined then
						if found then error("several functions on one line", 0) end

						found = tree
					end
				end
			end

			if not found then error("the source of the function is not there", 0) end

			found.assigned, found.returns = {}, 0
			inspect(found.block, found)
			found.where = info.short_src .. ":" .. info.linedefined
			trees[key] = found
		end

		by_function[f] = found
		return found
	end

	-- the files were changed
	function lua_program.Forget()
		lexed, trees, by_function = {}, {}, setmetatable({}, {__mode = "k"})
	end
end

-- what the program is made of: {name, how many operands it reads, Slang of its result with the operands as a to k}.
-- Those with a Lua function in natives are only there to have fewer steps, they do the same as the function
local OPERATIONS = {
	{"return", 1},
	{"jump", 0},
	{"jump_if_not", 1},
	{"jump_if", 1},
	{"move", 1, "a"},
	{"add", 2, "a + b"},
	{"subtract", 2, "a - b"},
	{"multiply", 2, "a * b"},
	{"divide", 2, "a / b"},
	{"modulo", 2, "a - floor(a / b) * b"},
	{"power", 2, "pow(max(a, 0.0), b)"},
	{"square", 1, "a * a"},
	{"negate", 1, "-a"},
	{"not", 1, "1.0 - a"},
	{"less", 2, "a < b ? 1.0 : 0.0"},
	{"less_equal", 2, "a <= b ? 1.0 : 0.0"},
	{"equal", 2, "a == b ? 1.0 : 0.0"},
	{"look_up", 2, "numbers[uint(a) + uint(b + 0.5)]"},
	{"min", 2, "min(a, b)"},
	{"max", 2, "max(a, b)"},
	{"abs", 1, "abs(a)"},
	{"sqrt", 1, "sqrt(a)"},
	{"exp", 1, "exp(a)"},
	{"floor", 1, "floor(a)"},
	{"ceil", 1, "ceil(a)"},
	{"sin", 1, "sin(a)"},
	{"cos", 1, "cos(a)"},
	{"atan2", 2, "atan2(a, b)"},
	{"smoothstep", 3, "smoothstep(a, b, c)"},
	{"noise", 3, "noise(float3(a, b, c))"},
	{"union", 3, "smooth_union(a, b, c)"},
	{"cut", 3, "-smooth_union(-a, b, c)"},
	{"ellipsoid", 6, "ellipsoid(float3(a, b, c), float3(d, e, f))"},
	{"cone", 11, "cone(float3(a, b, c), float3(d, e, f), float3(g, h, i), j, k)"},
	{"read_grid", 4, "read_grid(float3(a, b, c), uint(d + 0.5))"},
}
lua_program.Operations = OPERATIONS
-- an operand is a register, or with this a place in the numbers
local NUMBER = 0x8000
lua_program.REGISTERS = 128
local CODES = {}

for code, info in ipairs(OPERATIONS) do
	CODES[info[1]] = code - 1
end

local natives, ignored, sources = {}, {}, setmetatable({}, {__mode = "k"})

-- f is one of the operations
function lua_program.SetNative(f, operation)
	assert(CODES[operation], operation)
	natives[f] = operation
end

for _, name in ipairs{"min", "max", "abs", "sqrt", "exp", "floor", "ceil", "sin", "cos", "atan2"} do
	lua_program.SetNative(math[name], name)
end

ignored[coroutine.running] = true
ignored[import("goluwa/jit/tracebreak.lua")] = true

-- what read_grid reads, see render3d/model/distance_grid.lua: a list of {start, data, count} (floats), and how many
-- floats those are together
function lua_program.SetGrids(list, count)
	lua_program.Grids = {list = list, count = count}
end

-- a function that gives the same as another but can not be translated, as it remembers something
function lua_program.SetSource(f, source)
	sources[f] = source
	return f
end

local ARITHMETIC = {
	["+"] = "add",
	["-"] = "subtract",
	["*"] = "multiply",
	["/"] = "divide",
	["%"] = "modulo",
	["^"] = "power",
}
local COMPARE = {["<"] = "less", ["<="] = "less_equal", ["=="] = "equal"}
local NIL = {}

-- what an expression is while translating is {value = } if it is known (nil has none), or {type = "number"/"boolean",
-- register = } if it is worked out by the program
local function is_known(value)
	return not value.register
end

-- returns the words of the program, the numbers it uses, and whether it gives a "number" or a "boolean"
function lua_program.Translate(f)
	local words, numbers, places, arrays, known = {}, {}, {}, {}, {}
	local word_count = 0
	local top, highest, depth = 3, 3, 0
	local inline

	local function allocate()
		top = top + 1
		highest = math.max(highest, top)

		if top > lua_program.REGISTERS then error("needs too many registers", 0) end

		return top - 1
	end

	local function get_operand(value)
		if value.register then return value.register end

		local number = value.value

		if number == true then number = 1 elseif number == false then number = 0 end

		if type(number) ~= "number" then
			error("expected a number instead of " .. type(number), 0)
		end

		if not places[number] then
			if #numbers >= NUMBER then error("too many numbers", 0) end

			numbers[#numbers + 1] = number
			places[number] = #numbers - 1
		end

		return NUMBER + places[number]
	end

	local function write(word)
		word_count = word_count + 1
		words[word_count] = word
	end

	-- the first word has the operation, where the result goes and an operand, the next ones have two operands each
	local function emit(operation, register, values)
		local count = #values
		local first = count > 0 and get_operand(values[1]) or 0
		write(CODES[operation] + register * 0x100 + first * 0x10000)

		for i = 2, count, 2 do
			local low = get_operand(values[i])
			write(low + (i < count and get_operand(values[i + 1]) or 0) * 0x10000)
		end
	end

	-- a jump has where it goes in a word of its own, which is filled in later
	local function emit_jump(operation, value)
		emit(operation, 0, {value})
		write(0)
		return word_count
	end

	local function land(jump)
		-- the program starts at 1 in its buffer
		words[jump] = word_count + 1
	end

	local function compute(operation, type, values, want)
		local register = want or allocate()
		emit(operation, register, values)
		return {type = type, register = register}
	end

	local function move(value, register)
		if value.register ~= register then emit("move", register, {value}) end
	end

	local function get_type(value)
		return value.type or type(value.value)
	end

	local function look_up(list, key, want)
		if not arrays[list] then
			local from = list[0] ~= nil and 0 or 1
			local count = from

			while list[count] ~= nil do
				if type(list[count]) ~= "number" then
					error("only a list of numbers can be looked up in", 0)
				end

				count = count + 1
			end

			-- the lists come after the other numbers, so where they start is not known yet
			numbers[#numbers + 1] = 0
			arrays[list] = {from = from, last = count - 1, place = #numbers - 1}
			arrays[#arrays + 1] = list
		end

		local register = want or allocate()
		local place = NUMBER + arrays[list].place
		write(CODES.look_up + register * 0x100 + place * 0x10000)
		write(get_operand(key))
		return {type = "number", register = register}
	end

	-- writes a call of a function out in place, returns what it gives
	function inline(source, arguments, want)
		local tree = get_tree(source)
		local upvalues = known[source]
		depth = depth + 1

		if depth > 40 then error(tree.where .. ": calls itself", 0) end

		if not upvalues then
			upvalues = {}

			for i = 1, 255 do
				local name, value = debug.getupvalue(source, i)

				if not name then break end

				if upvalues[name] then
					error(tree.where .. ": two upvalues named " .. name, 0)
				end

				upvalues[name] = {value = value}
			end

			known[source] = upvalues
		end

		local results, returns = {}, {}
		local before = top

		for i = 1, tree.returns do
			results[i] = {register = tree.returns == 1 and want or allocate()}
		end

		local after = top
		local evaluate, run
		local parameters = {names = {}}

		local function fail(node, message)
			error(("%s, line %s: %s"):format(tree.where, tostring(node.line), message), 0)
		end

		local function find(node, scope)
			local name = node.name

			while scope do
				if scope.names[name] then return scope.names[name] end

				scope = scope.parent
			end

			if upvalues[name] then return upvalues[name] end

			local value = getfenv(source)[name]

			if value == nil then fail(node, "unknown global " .. name) end

			return {value = value}
		end

		local function number(node, value)
			if get_type(value) ~= "number" then
				fail(node, "expected a number instead of " .. get_type(value))
			end

			return value
		end

		-- true or false if it is known, or else nil and the value
		local function settle(value)
			if is_known(value) then return value.value and true or false end

			-- any number is true
			if value.type == "number" then return true end

			return nil, value
		end

		local function call(node, scope, want)
			local target = evaluate(node[1], scope)
			local callee = target.value

			if type(callee) ~= "function" then
				fail(node, "calls something that is not a known function")
			end

			callee = sources[callee] or callee

			if ignored[callee] then return {NIL} end

			local arguments, all_known = {}, true

			for i, argument in ipairs(node.arguments) do
				local value, several = evaluate(argument, scope)

				if several and i == #node.arguments and i > 1 then
					fail(node, "several values as the last argument")
				end

				arguments[i] = value
				all_known = all_known and is_known(value)
			end

			local native = natives[callee]

			if not native then return inline(callee, arguments, want) end

			for _, value in ipairs(arguments) do
				number(node, value)
			end

			if all_known then
				local values = {}

				for i, value in ipairs(arguments) do
					values[i] = value.value
				end

				return {{value = (callee(unpack(values)))}}
			end

			local count = OPERATIONS[CODES[native] + 1][2]

			if native ~= "min" and native ~= "max" then
				if #arguments ~= count then
					fail(node, native .. " needs " .. count .. " numbers")
				end

				return {compute(native, "number", arguments, want)}
			end

			local value = arguments[1]

			for i = 2, #arguments do
				value = compute(native, "number", {value, arguments[i]}, i == #arguments and want or nil)
			end

			return {value}
		end

		-- want is the register it should end up in, which is only written to once nothing else is read. Returns the
		-- value, and all of them for a call that gives several
		function evaluate(node, scope, want)
			local op = node.op

			if op == "constant" then return {value = node.value} end

			if op == "name" then return find(node, scope) end

			if op == "paren" then return (evaluate(node[1], scope, want)) end

			if op == "call" then
				local values = call(node, scope, want)
				return values[1], values[2] and values
			end

			if op == "index" then
				local list, key = evaluate(node[1], scope), evaluate(node[2], scope)

				if type(list.value) ~= "table" then
					fail(node, "looks up in something that is not a known table")
				end

				if is_known(key) then return {value = list.value[key.value]} end

				return look_up(list.value, number(node, key), want)
			end

			if op == "#" then
				local list = evaluate(node[1], scope)

				if type(list.value) ~= "table" then
					fail(node, "the length of something that is not a known table")
				end

				return {value = #list.value}
			end

			if op == "negate" then
				local value = number(node, evaluate(node[1], scope))

				if is_known(value) then return {value = -value.value} end

				return compute("negate", "number", {value}, want)
			end

			if op == "not" then
				local known, value = settle(evaluate(node[1], scope))

				if known ~= nil then return {value = not known} end

				return compute("not", "boolean", {value}, want)
			end

			if op == "or" and node[1].op == "and" then
				-- one of two numbers
				local choice = node[1]
				local known, condition = settle((evaluate(choice[1], scope)))

				if known == false then return (evaluate(node[2], scope, want)) end

				if known == nil then
					local register = want or allocate()
					local other = emit_jump("jump_if_not", condition)
					local value = evaluate(choice[2], scope, register)

					if get_type(value) == "number" then
						move(value, register)
						local done = emit_jump("jump")
						land(other)
						value = number(node, evaluate(node[2], scope, register))
						move(value, register)
						land(done)
						return {type = "number", register = register}
					end

					-- conditions: if the first two are not both true it is the last
					if get_type(value) ~= "boolean" then fail(node, "a choice that is neither") end

					local result = allocate()
					move(value, result)
					local done = emit_jump("jump_if", {register = result})
					land(other)
					value = evaluate(node[2], scope)

					if get_type(value) ~= "boolean" then fail(node, "a condition or a number") end

					move(value, result)
					land(done)
					return {type = "boolean", register = result}
				end
			end

			if op == "and" or op == "or" then
				local left = evaluate(node[1], scope)
				local known, condition = settle(left)

				if known ~= nil then
					if known == (op == "or") then return left end

					return (evaluate(node[2], scope, want))
				end

				local register = allocate()
				move(condition, register)
				local done = emit_jump(op == "and" and "jump_if_not" or "jump_if", {register = register})
				local right = evaluate(node[2], scope)

				if get_type(right) ~= "boolean" then fail(node, "a condition or a number") end

				move(right, register)
				land(done)
				return {type = "boolean", register = register}
			end

			local left, right = evaluate(node[1], scope), evaluate(node[2], scope)

			if op == "~=" or op == "==" then
				local same

				if is_known(left) and is_known(right) then
					same = {value = left.value == right.value}
				elseif get_type(left) ~= get_type(right) then
					same = {value = false}
				else
					same = compute("equal", "boolean", {left, right}, op == "==" and want or nil)
				end

				if op == "==" then return same end

				if is_known(same) then return {value = not same.value} end

				return compute("not", "boolean", {same}, want)
			end

			number(node, left)
			number(node, right)

			if op == ">" or op == ">=" then
				op = op == ">" and "<" or "<="
				left, right = right, left
			end

			if is_known(left) and is_known(right) then
				local a, b = left.value, right.value

				if op == "<" then return {value = a < b} end

				if op == "<=" then return {value = a <= b} end

				if op == "+" then return {value = a + b} end

				if op == "-" then return {value = a - b} end

				if op == "*" then return {value = a * b} end

				if op == "/" then return {value = a / b} end

				if op == "%" then return {value = a % b} end

				if op == "^" then return {value = a ^ b} end
			end

			if COMPARE[op] then
				return compute(COMPARE[op], "boolean", {left, right}, want)
			end

			if op == "^" and right.value == 2 then
				return compute("square", "number", {left}, want)
			end

			if op == "^" and is_known(right) and right.value % 1 == 0 then
				fail(node, "only squares can have a base below 0, write others out")
			end

			if not ARITHMETIC[op] then fail(node, op .. " can not be translated") end

			return compute(ARITHMETIC[op], "number", {left, right}, want)
		end

		local function evaluate_list(node, expressions, scope, registers)
			local values = {}

			for i, expression in ipairs(expressions) do
				local value, several = evaluate(expression, scope, registers and registers[i])
				values[i] = value

				if several and i == #expressions then
					for n = 2, #several do
						values[i + n - 1] = several[n]
					end
				end
			end

			return values
		end

		-- writes a block, returns true if it always returns
		function run(block, parent)
			local scope = {names = {}, parent = parent}
			local start = top

			for _, node in ipairs(block) do
				local op = node.op
				local kept = top

				if op == "local" then
					local registers = {}

					for i in ipairs(node.names) do
						registers[i] = allocate()
					end

					kept = top
					local values = evaluate_list(node, node.values, scope, registers)

					for i, name in ipairs(node.names) do
						local value = values[i] or NIL
						local assigned = tree.assigned[name]

						if #node.values == 0 then
							scope.names[name] = {type = "number", register = registers[i]}
						elseif is_known(value) and not assigned then
							scope.names[name] = value
						else
							move(value, registers[i])
							scope.names[name] = {type = get_type(value), register = registers[i]}
						end
					end
				elseif op == "assign" then
					local targets, registers, fresh = {}, {}, {}

					for i, target in ipairs(node.targets) do
						targets[i] = target.op == "name" and find(target, scope) or NIL

						-- an argument that was left out gets its default
						if
							targets[i] == NIL and
							scope.parent == parameters and
							parameters.names[target.name] == NIL
						then
							targets[i] = {type = "number", register = allocate()}
							fresh[target.name] = targets[i]
							kept = top
						end

						if is_known(targets[i]) then
							fail(node, "sets something that is not a number of its own")
						end

						registers[i] = targets[i].register
					end

					local values = evaluate_list(node, node.values, scope, #targets == 1 and registers or nil)

					-- only now, as what it is set to can ask whether it was left out
					for name, value in pairs(fresh) do
						parameters.names[name] = value
					end

					-- all are worked out before any is set
					if #targets > 1 then
						for i, value in ipairs(values) do
							if value.register then
								local register = allocate()
								move(value, register)
								values[i] = {type = value.type, register = register}
							end
						end
					end

					for i, target in ipairs(targets) do
						if get_type(values[i] or NIL) ~= target.type then
							fail(node, "changes the type of a local")
						end

						move(values[i], target.register)
					end
				elseif op == "if" then
					local ends, all, open = {}, true, true

					for i, branch in ipairs(node) do
						local known, condition = settle((evaluate(branch.condition, scope)))

						if known then
							all = run(branch.block, scope) and all
							open = false

							break
						elseif known == nil then
							local other = emit_jump("jump_if_not", condition)
							local returned = run(branch.block, scope)
							all = returned and all

							if not returned and (node[i + 1] or node.otherwise) then
								ends[#ends + 1] = emit_jump("jump")
							end

							land(other)
						end
					end

					if open then
						all = node.otherwise and run(node.otherwise, scope) and all or false
					end

					for _, jump in ipairs(ends) do
						land(jump)
					end

					if all then
						top = start
						return true
					end
				elseif op == "for" then
					local range = {}

					for i, expression in ipairs(node.range) do
						range[i] = evaluate(expression, scope).value

						if type(range[i]) ~= "number" then
							fail(node, "a loop needs a count that is known")
						end
					end

					if (range[2] - range[1]) / (range[3] or 1) > 64 then
						fail(node, "a loop that is too long to write out")
					end

					for i = range[1], range[2], range[3] or 1 do
						if run(node.block, {names = {[node.name] = {value = i}}, parent = scope}) then
							top = start
							return true
						end
					end
				elseif op == "do" then
					if run(node.block, scope) then
						top = start
						return true
					end
				elseif op == "call_statement" then
					if call(node.call, scope)[1] ~= NIL then
						fail(node, "a call that nothing is done with")
					end
				elseif op == "return" then
					local registers = {}

					for i, result in ipairs(results) do
						registers[i] = result.register
					end

					-- with several one could be written over before the next is read
					local values = evaluate_list(node, node.values, scope, #results == 1 and registers or nil)

					if #values ~= #results then fail(node, "returns another count of values") end

					for i, value in ipairs(values) do
						local type = get_type(value)

						if
							(
								type ~= "number" and
								type ~= "boolean"
							)
							or
							(
								results[i].type and
								results[i].type ~= type
							)
						then
							fail(node, "returns a " .. type)
						end

						results[i].type = type
						move(value, registers[i])
					end

					returns[#returns + 1] = emit_jump("jump")
					top = start
					return true
				end

				top = kept
			end

			top = start
			return false
		end

		for i, name in ipairs(tree.parameters) do
			local value = arguments[i] or NIL

			if
				tree.assigned[name] and
				(
					get_type(value) == "number" or
					get_type(value) == "boolean"
				)
			then
				local register = allocate()
				move(value, register)
				value = {type = get_type(value), register = register}
			end

			parameters.names[name] = value
		end

		if not run(tree.block, parameters) then
			error(tree.where .. ": does not always return something", 0)
		end

		-- the last return is already at the end
		if returns[#returns] == word_count then
			words[word_count], words[word_count - 1] = nil, nil
			word_count = word_count - 2
			returns[#returns] = nil
		end

		for _, jump in ipairs(returns) do
			land(jump)
		end

		top = math.max(after, before)
		depth = depth - 1
		return results
	end

	local arguments = {}

	for i = 1, 3 do
		arguments[i] = {type = "number", register = i - 1}
	end

	local results = inline(sources[f] or f, arguments)

	if #results ~= 1 then error("the function has to return one number", 0) end

	emit("return", 0, results)

	for _, list in ipairs(arrays) do
		local info = arrays[list]
		numbers[info.place + 1] = #numbers - info.from

		for i = info.from, info.last do
			numbers[#numbers + 1] = list[i]
		end
	end

	return words, numbers, results[1].type, highest
end

return lua_program
