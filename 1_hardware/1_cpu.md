# CPU: Where are the 0s and 1s?

Have you ever heard that computers are just 0s and 1s, but all we see are very rich graphics and sounds? Where are the 0s and 1s that people are talking about?

Let me show you exactly where they are.

## The "Binary" Mystery

**Everyone says**: "Computers work in binary! Everything is 0s and 1s!"

**You look at your screen**: Beautiful images, smooth videos, crystal clear text.

**Where's the binary?**

Well, let me introduce you to what **actually** sits inside your computer's memory right now:

```
Address | Binary Data   | Hex | What you THINK it is
──────────────────────────────────────────────────────
0       | 1001 0101     | 95  | "The number 149?"
1       | 0011 0110     | 36  | "The number 54?"
2       | 1100 0111     | c7  | "The number 199?"
```

**Wrong.**

Those bits could be:
- An instruction (like "add two numbers")
- Part of the letter 'A'
- Part of a pixel color
- Part of a sound wave
- Part of your password
- Complete garbage

**There's no label**. The bits don't know what they represent. **Your CPU just reads bytes and does what it's told.**

Let me show you how this actually works.

## Von Neumann Architecture: The Real Story

**Can a CPU exist without memory?**

**Hell no.**

Why? Because what a CPU does is fundamentally this:
1. Take an instruction from memory
2. Execute it
3. Repeat

Without memory, the CPU has nothing to fetch, nothing to execute. It's useless.

### What is Memory?

Before we go further, let's understand what memory actually is.

**Memory consists of many bits (binary digits).** Each bit can only hold one value: **1 or 0**.

That's it. A bit is just a tiny piece of storage that's either ON (1) or OFF (0).

But a single bit can't hold much. The number 5 in binary is `101` — that's 3 bits. So we group bits together.

**Every 8 bits = 1 byte.** And every byte has a **label** called an **address**.

**An address is just a sequence number.** Like house numbers on a street: House 0, House 1, House 2, etc.

Here's what memory looks like:

```
Memory (each row is 1 byte = 8 bits):

Address | Bit 7 | Bit 6 | Bit 5 | Bit 4 | Bit 3 | Bit 2 | Bit 1 | Bit 0 | Value
──────────────────────────────────────────────────────────────────────────────
   0    |   1   |   0   |   0   |   1   |   0   |   1   |   0   |   1   |  149
   1    |   0   |   0   |   1   |   1   |   0   |   1   |   1   |   0   |   54
   2    |   1   |   1   |   0   |   0   |   0   |   1   |   1   |   1   |  199
   3    |   0   |   0   |   0   |   0   |   0   |   0   |   0   |   0   |    0
   4    |   0   |   0   |   0   |   0   |   0   |   0   |   0   |   0   |    0
   5    |   1   |   1   |   0   |   0   |   1   |   0   |   0   |   0   |  200
   6    |   0   |   1   |   1   |   0   |   0   |   0   |   1   |   1   |   99
   7    |   0   |   0   |   0   |   0   |   0   |   0   |   1   |   0   |    2
```

**Key points**:
- **Address**: Just a number (0, 1, 2, 3...) identifying each byte
- **8 bits per byte**: Each byte contains 8 individual 1s or 0s
- **The value**: The decimal interpretation of those 8 bits

**When the CPU says "read address 5"**, it means:
1. Go to the byte labeled "5"
2. Read those 8 bits: `11001000`
3. Interpret as a number: 200

**That's all memory is**: A huge array of bytes, each with an address (sequence number).

### What a Hexdump Looks Like

When you dump memory to see its contents (using tools like `hexdump` or `xxd`), it looks like this:

```
Address   | Hex bytes                         | ASCII
──────────────────────────────────────────────────────────
0x000000  | 95 36 c7 00 00 c8 63 02          | .6....c.
0x000008  | 48 65 6c 6c 6f 20 57 6f          | Hello Wo
0x000010  | 72 6c 64 21 0a 00 00 00          | rld!....
```

**Breaking this down**:

```
0x000000  | 95 36 c7 00 00 c8 63 02 | .6....c.
    ↑         ↑                         ↑
  Address    Each byte in hex        ASCII representation
  (in hex)   (8 bytes per line)      (. means non-printable)
```

**Each line shows**:
- **Address** (leftmost): `0x000000` = byte 0, `0x000008` = byte 8, `0x000010` = byte 16 (in hexadecimal)
- **Hex bytes** (middle): The actual byte values in hexadecimal (95, 36, c7...)
- **ASCII** (rightmost): What those bytes look like as text (if printable)

**Why hexadecimal addresses?** Because showing them in binary would be too long!

Look at the difference:
```
Binary:     00000000 00000000 00000000 (24 digits!)
Hexadecimal: 0x000000                  (6 digits)
Both represent: 0

Binary:     00000001 00000000 00000000 (24 digits!)
Hexadecimal: 0x010000                  (6 digits)
Both represent: 65536

Binary:     10100011 00001100 00000010 (24 digits!)
Hexadecimal: 0x0A30C2                  (6 digits)
Both represent: 668866
```

**Hexadecimal perfectly groups 4 bits into one digit:**
```
Binary:     0000  0000  0000  0000  0000  0000
            ↓     ↓     ↓     ↓     ↓     ↓
Hex:        0     0     0     0     0     0
```

**Each hex digit represents exactly 4 bits:**
- `0x0` = `0000` (binary)
- `0x1` = `0001` (binary)
- `0x8` = `1000` (binary)
- `0xF` = `1111` (binary)

**Common address examples:**
- `0x000000` = 0 (decimal) = `000000000000000000000000` (binary - way too long!)
- `0x000008` = 8 (decimal) = `000000000000000000001000` (binary)
- `0x000010` = 16 (decimal) - not 10!

**That's why everyone uses hexadecimal for memory addresses.** It's compact and maps cleanly to binary (4 bits per digit).

**Example breakdown**:
```
Address 0: 95 (decimal 149) → not printable → shows as "."
Address 1: 36 (decimal 54)  → not printable → shows as "."
Address 8: 48 (decimal 72)  → printable → shows as "H"
Address 9: 65 (decimal 101) → printable → shows as "e"
```

**This is why you see gibberish when you open a binary file in a text editor!** The editor tries to interpret bytes as ASCII characters, but most bytes in a binary file are instructions or data, not text.

No magic. Just numbered storage slots, each holding 8 bits.

### The Three Essential Components

Every computer needs at least these three things:

```
┌──────────────────────────────────┐
│         CPU                      │
│  ┌────────────┐  ┌────────────┐  │
│  │  Registers │  │   ALU      │  │
│  │  (IP, R1)  │  │ (Add/Sub)  │  │
│  └────────────┘  └────────────┘  │
└────────┬┬┬────────────┬┬┬┬┬┬┬┬───┘
         |||            ||||||||
     Address Bus        Data Bus
      (3-bit)           (8-bit)
         |||            ||||||||
┌────────┴┴┴────────────┴┴┴┴┴┴┴┴───┐
│          Memory (RAM)            │
│  ┌────────────────────────────┐  │
│  │ 0 | 1001 0101 (binary)     │  │
│  │ 1 | 0011 0110              │  │
│  │ 2 | 1100 0111              │  │
│  │ 3 | 0000 0000              │  │
│  │ 4 | 0000 0000              │  │
│  │ 5 | 1100 1000              │  │
│  │ 6 | 0110 0011              │  │
│  │ 7 | 0000 0010              │  │
│  └────────────────────────────┘  │
└──────────────────────────────────┘
```

**The address bus** (3-bit) tells memory which address to read from or write to. Since we have 8 addresses (0-7), we need 3 bits (2³ = 8).

**The data bus** (8-bit) carries the actual data between CPU and memory. It carries one byte (8 bits) at a time.

**The CPU** has:
- **Instruction Pointer (IP)**: Points to the next instruction to fetch
- **Registers**: Small storage inside the CPU (super fast)
- **ALU (Arithmetic Logic Unit)**: Does calculations (add, subtract, etc.)

**Memory** stores everything: instructions AND data.

### The Key Insight

Here's the fundamental insight that makes computers work:

**Instructions and data are stored in the same memory.**

Look at this memory:

```
Memory (just bytes at addresses):
┌────────────────────────────────┐
│ 0 | 1001 0101  (binary)        │ ← Could this be code or data?
│ 1 | 0011 0110                  │ ← How does the CPU know?
│ 2 | 1100 0111                  │
│ 3 | 0000 0000                  │
│ 4 | 0000 0000                  │
│ 5 | 1100 1000                  │
│ 6 | 0110 0011                  │
│ 7 | 0000 0010                  │
└────────────────────────────────┘
```

**How does the CPU know what's code and what's data?**

**The Instruction Pointer (IP)** decides. Whatever address IP points to, the CPU treats as an instruction. Everything else is data.

That's it. No magic. Just **one pointer** deciding what's code and what's data.

### How the CPU Actually Works

Here's what the CPU does, over and over:

1. **Fetch**: Read the byte at the address pointed to by IP
2. **Execute**: Do whatever that byte says to do
3. **Increment IP**: Move IP to the next address
4. **Repeat forever**

That's the entire CPU execution cycle. Nothing more.

**The CPU doesn't "know" if a byte is code or data.** It just reads whatever IP points to and tries to execute it as an instruction.

**Example**:
- If IP = 0, CPU fetches byte at address 0 → interprets as instruction → executes it
- If IP = 5, CPU fetches byte at address 5 → interprets as instruction → probably crashes (that byte was meant to be data, not code!)

The CPU doesn't care. It blindly follows IP and executes whatever it finds there.

## What's an Instruction?

So the CPU "executes instructions." But what exactly is an instruction?

**An instruction is just a number that tells the CPU what to do.**

That's it. When the CPU fetches a byte from memory, it looks at the bits and says:
- "These bits mean ADD"
- "These bits mean SUBTRACT"
- "These bits mean MOVE data from one place to another"

**But who decides what bits mean what?**

**The CPU designer does.** When Intel or AMD designs a CPU, they decide:
- "If we see `10010101`, that means MOV (move data)"
- "If we see `00110110`, that means ADD"
- "If we see `11000111`, that means SUB"

These mappings are **arbitrary**. There's no universal law that says `10010101` means MOV. Intel just decided it does for x86 CPUs.

**Different CPUs have different instruction sets:**
- Intel x86: One set of bit patterns
- ARM: Completely different bit patterns
- RISC-V: Yet another set of bit patterns

**That's why you can't run an ARM program on an x86 CPU.** The bit patterns mean different things!

## Let's Create Our Own Instructions!

Now that we know instructions are just arbitrary bit patterns, let's design our own CPU with our own instruction set.

**We'll make it super simple**: Our CPU will only understand 4 instructions.

**Our toy CPU has**:
- **8 bytes of memory** (addresses 0x0 to 0x7)
- **One register R1** (holds one number)
- **Instruction Pointer (IP)** (points to next instruction)

**Our instruction set** (4 instructions we just made up):

```
Instruction | Binary     | Hex  | What it does
──────────────────────────────────────────────────────
mov [addr]  | 1001 aaaa  | 9a   | R1 = memory[address]
add [addr]  | 0011 aaaa  | 3a   | R1 = R1 + memory[address]
sub [addr]  | 1100 aaaa  | ca   | R1 = R1 - memory[address]
nop         | 0000 xxxx  | 0x   | Do nothing
```

**Let's write a program**: Calculate 200 + 99 - 2

```
Assembly (human readable):
0x0 | mov 5    ; R1 = memory[5] = 200
0x1 | add 6    ; R1 = R1 + memory[6] = 200 + 99
0x2 | sub 7    ; R1 = R1 - memory[7] = 299 - 2
0x3 | nop
0x4 | nop
0x5 | 200      (data)
0x6 | 99       (data)
0x7 | 2        (data)
```

**What's actually in memory** (binary):

```
Address | Binary      | Hex  | Meaning
─────────────────────────────────────────────
0x0     | 1001 0101   | 0x95 | mov 5 (instruction)
0x1     | 0011 0110   | 0x36 | add 6 (instruction)
0x2     | 1100 0111   | 0xc7 | sub 7 (instruction)
0x3     | 0000 0000   | 0x00 | nop (instruction)
0x4     | 0000 0000   | 0x00 | nop (instruction)
0x5     | 1100 1000   | 0xc8 | 200 (data!)
0x6     | 0110 0011   | 0x63 | 99 (data!)
0x7     | 0000 0010   | 0x02 | 2 (data!)
```

**Notice**: Addresses 0x0-0x4 are instructions. Addresses 0x5-0x7 are data. **But they're all just bytes!**

The CPU doesn't "know" which is which. It just looks at where IP points:
- IP points to 0x0 → Interpret byte as instruction
- IP points to 0x5 → If you jump there, CPU will try to execute "200" as an instruction (probably crashes!)

### Execution Step-by-Step

**Initial state**:
```
IP = 0x0
R1 = 0
```

**Step 1**: IP = 0x0
```
Fetch: Read memory[0x0] = 0x95 (binary: 1001 0101)
Decode: First 4 bits = 1001 = mov instruction
        Last 4 bits = 0101 = address 5
Execute: R1 = memory[5] = 200
Update: IP = IP + 1 = 0x1
```

**Step 2**: IP = 0x1
```
Fetch: Read memory[0x1] = 0x36 (binary: 0011 0110)
Decode: First 4 bits = 0011 = add instruction
        Last 4 bits = 0110 = address 6
Execute: R1 = R1 + memory[6] = 200 + 99 = 299
Update: IP = IP + 1 = 0x2
```

**Step 3**: IP = 0x2
```
Fetch: Read memory[0x2] = 0xc7 (binary: 1100 0111)
Decode: First 4 bits = 1100 = sub instruction
        Last 4 bits = 0111 = address 7
Execute: R1 = R1 - memory[7] = 299 - 2 = 297
Update: IP = IP + 1 = 0x3
```

**Result**: R1 = 297

**The key insight**: The CPU just:
1. Reads byte at IP
2. Decodes it based on the first few bits
3. Executes the operation
4. Increments IP
5. Repeats forever

**That's a CPU.** No magic. Just fetch-decode-execute-repeat.

## The "32-bit vs 64-bit" Confusion

**Common belief**: "64-bit computers are twice as fast as 32-bit computers!"

**Wrong.**

Let me show you what CPU bitness *actually* means.

### What Determines CPU Bitness?

**CPU bitness = Size of General Purpose Registers**

That's it.

**8-bit CPU**: Registers hold 8 bits (Intel 8080, MOS 6502)
- Max value in one register: 255
- Common in 1970s-1980s computers (Commodore 64, Atari, NES)

**16-bit CPU**: Registers hold 16 bits (Intel 8086, Motorola 68000)
- Max value in one register: 65,535
- Common in 1980s-1990s (IBM PC, Sega Genesis)

**32-bit CPU**: Registers hold 32 bits (Intel 80386, ARM Cortex-A7)
- Max value in one register: 4,294,967,295
- Common in 1990s-2010s

**64-bit CPU**: Registers hold 64 bits (Intel x86-64, ARM Cortex-A53)
- Max value in one register: 18,446,744,073,709,551,615
- Common from 2000s onward

### Why Does Bit Width Matter?

**Example: Adding two large numbers**

**C code**:
```c
long long a = 10,000,000,000;
long long b = 20,000,000,000;
long long c = a + b;
```

**On a 64-bit CPU (x86-64)**:
```asm
mov rax, qword [a]    ; rax = 10,000,000,000 (fits in one register!)
mov rdx, qword [b]    ; rdx = 20,000,000,000 (fits in one register!)
add rax, rdx          ; rax = 30,000,000,000 (ONE instruction!)
mov qword [c], rax    ; Store result
```

**Total: 4 instructions**

**On a 32-bit CPU (x86)**:
```asm
; 10,000,000,000 doesn't fit in 32 bits!
; Must split into TWO registers: (high 32 bits, low 32 bits)

mov esi, dword [a]        ; esi = low 32 bits of a
mov edi, dword [a + 4]    ; edi = high 32 bits of a

mov ecx, dword [b]        ; ecx = low 32 bits of b
mov ebx, dword [b + 4]    ; ebx = high 32 bits of b

add ecx, esi              ; Add low halves
adc ebx, edi              ; Add high halves + carry

mov dword [c], ecx        ; Store low 32 bits
mov dword [c + 4], ebx    ; Store high 32 bits
```

**Total: 8 instructions + carry flag complexity**

**That's why 64-bit is faster** for large numbers: fewer instructions needed.

### The "128-bit Console" Myth

**PlayStation 2 marketing**: "128-bit Emotion Engine!"

Let's check the actual CPU:

**Sony PlayStation 2 CPU (R5900 "Emotion Engine")**:
- General Purpose Registers: **64-bit** (can hold values up to 2^64-1)
- SIMD Registers (for vector math): **128-bit** (for graphics calculations)

**Is it a 128-bit CPU?**

No. SIMD registers don't count toward CPU bitness. Only general-purpose registers do.

**By this marketing logic**:
- Intel Core i9 = "512-bit CPU" (has AVX-512 with 512-bit SIMD registers)
- Intel Pentium III = "128-bit CPU" (has SSE with 128-bit SIMD registers)

But we correctly call these:
- Core i9: **64-bit CPU**
- Pentium III: **32-bit CPU**

**PlayStation 2**: **64-bit CPU** with 128-bit SIMD extensions.

Marketing lied. The CPU architecture didn't.

## Control Flow: If Statements Don't Exist

**Common belief**: CPUs have if-else, while loops, for loops built-in.

**Wrong.**

Let me show you what CPUs *actually* have:

**Two primitives**:
1. **Compare** values (sets flags)
2. **Jump** to different addresses (conditionally or unconditionally)

That's it. Everything else is an illusion created by compilers.

### If-Else: The Reality

**C code**:
```c
int x = 10;
int result;

if (x > 5) {
    result = 1;
} else {
    result = 0;
}
```

**What you THINK happens**:
```
CPU somehow "knows" to execute one branch or the other
```

**What ACTUALLY happens** (x86-64 assembly):
```asm
    mov eax, 10              ; eax = x = 10
    cmp eax, 5               ; Compare eax with 5 (subtract but don't store)
    jle else_branch          ; Jump to else_branch if eax <= 5

; If branch (executes if x > 5)
if_branch:
    mov ebx, 1               ; result = 1
    jmp end_if               ; Jump past else

; Else branch (executes if x <= 5)
else_branch:
    mov ebx, 0               ; result = 0

end_if:
    ; Continue...
```

**What's really happening**:

1. `cmp eax, 5` does `eax - 5` and sets flags based on result
   ```
   10 - 5 = 5 (positive, non-zero)

   Flags set:
   ZF (Zero Flag) = 0        (result is NOT zero)
   SF (Sign Flag) = 0        (result is positive)
   CF (Carry Flag) = 0       (no borrow needed)
   ```

2. `jle else_branch` checks flags: "Is result <= 0?"
   ```
   ZF = 1 OR SF ≠ OF?  (is result zero OR negative?)
   No → Don't jump, continue to next instruction
   ```

3. **Execution continues to if_branch** (because we didn't jump)

4. `jmp end_if` unconditionally jumps past else_branch

**The "if statement" is just two jumps.** No special CPU feature. Just compare and jump.

### While Loops: Just Backward Jumps

**C code**:
```c
int i = 0;
int sum = 0;

while (i < 10) {
    sum = sum + i;
    i = i + 1;
}
```

**Assembly**:
```asm
    mov eax, 0               ; eax = i = 0
    mov ebx, 0               ; ebx = sum = 0

loop_start:
    cmp eax, 10              ; Compare i with 10
    jge loop_end             ; Jump if i >= 10 (exit loop)

    add ebx, eax             ; sum = sum + i
    add eax, 1               ; i = i + 1
    jmp loop_start           ; Jump BACKWARD to loop_start

loop_end:
    ; Continue...
```

**What's a loop?** Just a backward jump!

```
Instruction addresses:
0x00401000: loop_start
0x00401004: cmp
0x00401007: jge
0x0040100A: add
0x0040100D: add
0x00401010: jmp loop_start  ← Jumps to 0x00401000 (earlier address)
0x00401013: loop_end
```

**`jmp loop_start` sets IP = 0x00401000**, going back to the start. The CPU doesn't know it's a "loop"—it's just executing instructions sequentially and occasionally jumping.

### The FLAGS Register: How Comparisons Work

When you do `cmp eax, 5`, the CPU subtracts 5 from eax and sets bits in the FLAGS register:

```
FLAGS Register (x86-64):
┌────┬────┬────┬────┬────┬────┬────┬────┐
│ CF │ PF │ AF │ ZF │ SF │ TF │ IF │ DF │...
└────┴────┴────┴────┴────┴────┴────┴────┘
  │    │    │    │    │    │    │    │
  │    │    │    │    │    │    │    └─ Direction Flag
  │    │    │    │    │    │    └────── Interrupt Flag
  │    │    │    │    │    └─────────── Trap Flag
  │    │    │    │    └──────────────── Sign Flag (result is negative)
  │    │    │    └───────────────────── Zero Flag (result is zero)
  │    │    └────────────────────────── Auxiliary Carry Flag
  │    └─────────────────────────────── Parity Flag
  └──────────────────────────────────── Carry Flag (unsigned overflow)
```

**Example: `cmp eax, 5` where eax = 10**
```
Operation: 10 - 5 = 5 (result NOT stored, only flags updated)

ZF = 0  (result is not zero)
SF = 0  (result is positive, not negative)
CF = 0  (no borrow needed, 10 >= 5)
```

**Conditional jumps check these flags**:
- `je` (jump if equal) → checks `ZF = 1` (subtraction gave zero)
- `jl` (jump if less) → checks `SF ≠ OF` (signed comparison result is negative)
- `jg` (jump if greater) → checks `ZF = 0 AND SF = OF` (not equal, and positive)

**Key insight**: The CPU doesn't understand "greater than" or "less than". It just subtracts numbers and checks if the result is zero, negative, or caused a carry. **The conditional jump instructions interpret those flags.**

## The Stack: Facilitating Local Variables

**Everyone learns**: "The stack is where local variables go."

**True, but incomplete.**

Let me show you what people always get wrong about the stack.

### The Crucial Misconception

**When you write this**:
```c
int foo(int x) {
    int local = 10;
    return local + x;
}
```

**Where are these things in memory?**

**Most people think**:
```
┌──────────────────┐
│  foo function    │
│  - code          │
│  - local var     │
│  - param x       │
└──────────────────┘
```

**Wrong.**

**Reality**:
```
Process Memory Layout:

High Addresses (0x7FFFFFFFE000)
┌────────────────────────────┐
│         Stack              │
│  ┌──────────────────────┐  │
│  │  x = 5               │  │
│  │  local = 10  ◄───────│──│─────────┐  the "10" lands HERE
│  └──────────────────────┘  │         │
│                            │         │
├────────────────────────────┤         │
│            .               │         │
│  (many megabytes away...)  │         │
│            .               │         │
├────────────────────────────┤         │
│         .text              │         │
│ foo:                       │         │
│   push rbp                 │         │
│   mov rbp, rsp             │         │
│   mov DWORD PTR [rbp-4],10 ├─────────┘  int local = 10; instruction HERE
└────────────────────────────┘
Low Addresses (0x00400000)
```

**The crucial insight**:
- The **instructions** that manipulate `local` and `x` are in `.text` at LOW addresses (like 0x00400500)
- The **actual data** for `local` and `x` is on the stack at HIGH addresses (like 0x7FFFFFFFE000)
- **They could be gigabytes apart!**

When CPU executes `mov DWORD PTR [rbp-4], 10` at address 0x00400507:
- The **instruction bytes** are at 0x00400507 (in .text)
- The **data** being written (value 10) goes to 0x7FFFFFFFE000 (on stack)

**They're completely separate regions of memory.**

### How Stack Allocation Works

**Common belief**: "Allocating a local variable means allocating memory."

**Reality**: It's just subtracting from a pointer.

**C code**:
```c
void foo() {
    int a;        // "Allocate" 4 bytes
    int b;        // "Allocate" 4 more bytes
    int arr[10];  // "Allocate" 40 bytes
}
```

**Assembly**:
```asm
foo:
    push rbp                    ; Save old frame
    mov rbp, rsp                ; Set up new frame
    sub rsp, 48                 ; "Allocate" all locals at once
                                ; (4 + 4 + 40 = 48 bytes)

    ; Now we can use them:
    mov DWORD PTR [rbp-4], 10   ; a = 10
    mov DWORD PTR [rbp-8], 20   ; b = 20
    ; arr is at [rbp-48] to [rbp-12]

    mov rsp, rbp                ; "Deallocate" (just restore pointer!)
    pop rbp
    ret
```

**"Allocation" is literally `sub rsp, 48`**:
```
         BEFORE                           AFTER sub rsp, 48
         ──────                           ─────────────────

    0x7FFFFFFFE000                   0x7FFFFFFFE000
         │                                │
RSP ───► ├─────────────────┐              ├─────────────────┐
         │   (unused)      │              │ a    (4 bytes)  │
         │                 │              ├─────────────────┤
         │                 │              │ b    (4 bytes)  │
         │                 │              ├─────────────────┤
         │                 │              │ arr  (40 bytes) │
         │                 │              │                 │
         │                 │       RSP ──►├─────────────────┤
         ▼                 │              │   (unused)      │
    (lower addresses)      │              ▼                 │
                                     0x7FFFFFFFDFD0

    RSP just moved down 48 bytes. That's it. That's "allocation".
```

**"Deallocation" is literally `mov rsp, rbp`**:
```
         BEFORE                           AFTER mov rsp, rbp
         ──────                           ──────────────────

    0x7FFFFFFFE000                   0x7FFFFFFFE000
         │                                │
         ├─────────────────┐       RSP ──►├─────────────────┐
         │ a = 10          │              │ a = 10          │ ← DATA STILL HERE!
         ├─────────────────┤              ├─────────────────┤
         │ b = 20          │              │ b = 20          │ ← NOT ERASED!
         ├─────────────────┤              ├─────────────────┤
         │ arr[0..9]       │              │ arr[0..9]       │ ← JUST ABANDONED!
         │                 │              │                 │
RSP ───► ├─────────────────┤              ├─────────────────┤
         │   (unused)      │              │   (unused)      │
         │                 │              │                 │
    0x7FFFFFFFDFD0

    RSP just moved back up. The data is STILL THERE, now treated as garbage.
```

**The data isn't erased during deallocation!** The CPU just moves the stack pointer. The old data is still sitting in memory, now considered "garbage".

This is why:
- Uninitialized variables have random values
- Use-after-free bugs expose old data
- Stack buffer overflows can leak secrets

## Where's the Code Execution?

**Final mystery**: When I run a program, who executes it?

**Common belief**: "The OS runs my program."

**Wrong.**

**Reality**: The **CPU** runs your program. The OS just loads it and gets out of the way.

### What Actually Happens

**When you run ./myprogram**:

1. **OS loads the ELF file**:
   ```
   ELF file on disk → Read into RAM

   .text section → Mapped to address 0x00400000
   .data section → Mapped to address 0x00600000
   Stack created → Mapped to address 0x7FFFFFFFE000
   ```

2. **OS sets up page tables** (tells MMU how to translate addresses)

3. **OS sets CPU registers**:
   ```
   RIP (instruction pointer) = 0x00400000 (start of .text)
   RSP (stack pointer) = 0x7FFFFFFFE000
   ```

4. **OS switches CPU to user mode** (Ring 3, restricted privileges)

5. **CPU starts executing**:
   ```
   Fetch instruction at RIP (0x00400000)
   Decode it
   Execute it
   RIP++
   Repeat forever
   ```

**The OS is not involved anymore.** The CPU is directly executing your code.

## The Takeaway

**So where are the 0s and 1s?**

1. **In RAM chips**: As electrical voltages (5V = 1, 0V = 0)
2. **In CPU registers**: As charged transistors
3. **On disk**: As magnetic polarities (hard drive) or trapped electrons (SSD)

**What you see** (graphics, sound, text) is the **interpretation** of those bits by:
- Graphics card → interprets as RGB pixel values → sends to monitor
- Sound card → interprets as audio waveforms → sends to speakers
- CPU → interprets as instructions or data → executes or processes

(We'll explore how these devices communicate with the CPU in future chapters.)

**The bits never change.** The interpretation changes depending on **what hardware reads them** and **what context they're in**.

When you see a red pixel:
1. Memory holds: `0xFF 0x00 0x00`
2. Graphics card reads it as RGB(255, 0, 0)
3. Monitor receives signal: Red=max, Green=0, Blue=0
4. Red subpixel emits light photons
5. Your eye detects photons

**The 0xFF in memory is still there.** You're just seeing its final form as light.

---

**There's no magic. Just**:
- Bytes in memory
- A CPU that fetches and executes instructions
- Hardware that interprets bytes differently (graphics card, sound card, network card)
- Your senses perceiving the output

**Computers are 0s and 1s.** But by the time you see them, they've been transformed through layers of hardware interpretation into something your brain recognizes as "a cat video" or "a text message."

**Pure logic. No magic.**
