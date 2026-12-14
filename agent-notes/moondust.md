# moondust

An x86-64 assembler that builds callable functions at runtime (`goluwa/moondust.lua`). It covers 8, 32 and 64-bit general purpose registers, base/index/scale/displacement and rip relative addressing, labels and jumps, calls, setcc/cmovcc, movzx/movsx and SSE/SSE2 scalar and packed floating point. 16-bit registers and ah/bh/ch/dh are not supported.

```lua
local Assembler = import("goluwa/moondust.lua")
local R = Assembler.Registers
local asm = Assembler()
asm:mov(R.rax, R.rbx + R.rcx * 4 - 0x20)
asm:add(R.rdi:Dword(), 1)
asm:ret()
local func = asm:Build("int64_t (*)(int32_t *)")
```

`Assembler.Assemble(func, cdef)` runs `func` with registers and instructions as globals (`mov(rax, 1)`, `Label("loop")`, `byte(rdi + 8)`) and returns the built function.

## Rules

- Instruction mnemonics are lowercase methods; `and_`, `or_` and `not_` avoid Lua keywords. Everything else (`Build`, `Label`, `Jump`, `Address`, `Debug`, `MemoryAddress`, `Byte`, ...) is PascalCase.
- Memory operands are 64-bit unless a register operand gives the size or they are sized with `Byte()`, `Word()`, `Dword()` or `Qword()`. `Word()` is only for movzx/movsx sources.
- `R(address)` with a cdata address is a 64-bit absolute memory operand. Only rax can load or store one directly; other registers go through the destination or r11, so r11 cannot be an operand of such an instruction.
- Pass Lua strings and cdata whose address the code uses through `asm:Address(obj)`: it returns the address as `uintptr_t` and keeps the object alive as long as the built function. Pointers from `memory.GetSymbolAddress` must go through it too, immediates are integers, not pointers.
- `Debug(cb)` emits an int3 and calls `cb(registers)` from a SIGTRAP handler each time it runs (x64 linux only). Do not assert inside `cb`: a Lua error cannot unwind through the generated code. Record values and check them after the call.
- The built function calls into C with the System V ABI: keep rsp 16-byte aligned at a `call` (`sub rsp, 8` on entry), and save rbx, rbp, r12-r15 before using them.

## Checking encodings

`asm:Disassemble()` decodes the machine code with LuaJIT's disassembler (`goluwa/jit/dis_x86.lua`), `asm:GetHex()` shows the bytes. The text does not tell every encoding apart: `[rbx*1+0x0]` and `[rbx+0x0]`, the short accumulator forms (`add rax, imm32` as 05 or 81) and redundant prefixes print the same. Check those by their bytes.

`test/tests/moondust/encoding.lua` disassembles thousands of operand combinations and compares the text, plus exact bytes for the forms the text cannot distinguish. Add a case there for every new instruction form. The disassembler's text is not always the mnemonic used to emit it: `sete` prints as `setz`, `movabs` as `mov`, sign extended imm8 as `+0x0a`, and rbp/r13 bases always carry a displacement (`[rbp+0x0]`).
