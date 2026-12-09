local ffi = require("ffi")
local Assembler = import("goluwa/moondust/assembler.lua")
local callbacks = {}
local install_handler

if ffi.os == "Linux" and ffi.arch == "x64" then
	ffi.cdef[[
		int sigaction(int signum, const void *act, void *oldact);
	]]
	local SIGTRAP = 5
	local SA_SIGINFO = 4
	local sigaction_type = ffi.typeof([[struct {
		void (*sa_sigaction)(int, void *, void *);
		uint64_t sa_mask[16];
		int sa_flags;
		void (*sa_restorer)(void);
	}]])
	local ucontext_type = ffi.typeof([[struct {
		uint64_t uc_flags;
		void *uc_link;
		void *ss_sp;
		int ss_flags;
		size_t ss_size;
		uint64_t gregs[23];
	}*]])
	local register_indices = {
		r8 = 0,
		r9 = 1,
		r10 = 2,
		r11 = 3,
		r12 = 4,
		r13 = 5,
		r14 = 6,
		r15 = 7,
		rdi = 8,
		rsi = 9,
		rbp = 10,
		rbx = 11,
		rdx = 12,
		rax = 13,
		rcx = 14,
		rsp = 15,
		rip = 16,
		eflags = 17,
	}
	local handler

	function install_handler()
		if handler then return end

		handler = ffi.cast("void (*)(int, void *, void *)", function(_, _, context)
			local gregs = ffi.cast(ucontext_type, context).gregs
			local state = {}

			for name, i in pairs(register_indices) do
				state[name] = gregs[i]
			end

			-- rip is past the int3
			callbacks[tonumber(state.rip) - 1](state)
		end)
		local action = sigaction_type()
		action.sa_sigaction = handler
		action.sa_flags = SA_SIGINFO

		if ffi.C.sigaction(SIGTRAP, action, nil) ~= 0 then
			error("failed to install the SIGTRAP handler", 3)
		end
	end
end

function Assembler:Debug(cb)
	if not install_handler then
		error("breakpoints are only supported on x64 linux", 2)
	end

	install_handler()
	self.breakpoints[self.pos] = cb
	self:int3()
end

function Assembler:RegisterBreakpoints(pointer)
	if not next(self.breakpoints) then return end

	local base = tonumber(ffi.cast("uintptr_t", pointer)) - 1
	local registered = {}

	for pos, cb in pairs(self.breakpoints) do
		callbacks[base + pos] = cb
		registered[base + pos] = cb
	end

	return ffi.gc(ffi.new("uint8_t[1]"), function()
		for address, cb in pairs(registered) do
			if callbacks[address] == cb then callbacks[address] = nil end
		end
	end)
end

return Assembler
