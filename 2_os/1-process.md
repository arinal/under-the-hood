# Process

Program is a binary file stored on disk.
Process is a program that is loaded into memory and being executed.

**Common misconception**: Process is executed by OS.

No. Process is executed by **CPU itself**. The OS just sets things up and gets out of the way.

## How Memory Layout Works with Multiple Applications

Let's use our intuition. If you have 2 applications running, the memory layout should be like this:

```
Physical RAM:
┌─────────────────┐
│ Kernel segments │
│ .text, .data    │
├─────────────────┤
│ Process 1       │
│ .text           │
│ .data           │
│ .stack          │
│ .heap           │
├─────────────────┤
│ Process 2       │
│ .text           │
│ .data           │
│ .stack          │
│ .heap           │
└─────────────────┘
```

Right? Both processes sitting in physical RAM side by side.

**Well, not really.**

If the current active process is Process 1, then what the **CPU sees** in 32-bit looks like this:

```
What CPU sees when Process 1 is active:
┌─────────────────┐ 0xFFFFFFFF
│ Kernel segments │
├─────────────────┤ 0xC0000000
│                 │
│ Stack           │
│      ↓          │
│                 │
│   (empty gap)   │
│                 │
│      ↑          │
│ Heap            │
│                 │
├─────────────────┤
│ .data           │
├─────────────────┤
│ .text           │
└─────────────────┘ 0x00000000
```

**What? Where is Process 2?**

It's not there. The CPU, using Process 1's page table, only translates addresses for Process 1.

Let me introduce you to the MMU (Memory Management Unit).

Actually, scratch that. Let me introduce you to what people **think** MMU stands for:

**MMU = Memory Magic Unit**

Because from the outside, it looks like magic. Processes appear and disappear. Memory that shouldn't be there, is there. Memory that should be there, isn't.

But there's no magic. Let's demystify it.

## Virtual Memory: The Real Story

Each process has its own **virtual address space**. It's like each process lives in its own universe.

```
Process 1 sees:              Process 2 sees:
┌──────────────┐             ┌──────────────┐
│ 0xFFFFFFFF   │             │ 0xFFFFFFFF   │
│   Kernel     │             │   Kernel     │
├──────────────┤ 0xC0000000  ├──────────────┤ 0xC0000000
│              │             │              │
│   Process 1  │             │   Process 2  │
│   memory     │             │   memory     │
│              │             │              │
│ 0x00000000   │             │ 0x00000000   │
└──────────────┘             └──────────────┘
```

Both processes can have data at `0x08048000`. Both can have a stack at `0xBFFFFFFF`. **Same addresses, different actual memory.**

How?

## Wait, Does the OS Swap Processes to Disk?

**Another common misconception**: When switching from Process 1 to Process 2, the OS:
1. Saves Process 1's memory to disk (swap it out)
2. Loads Process 2's memory from disk into RAM
3. Resumes Process 2

Right? That's how they have their own memory spaces?

**Wrong.**

That would be incredibly slow. Hard drives are ~1000x slower than RAM. If every context switch required disk I/O, your computer would be unusable.

**What actually happens**: Both processes stay in physical RAM at the same time. They're just mapped differently.

```
Physical RAM (both processes loaded):
┌─────────────────────────┐
│ Kernel                  │
│ Process 1 memory        │ ← Still here!
│ Process 2 memory        │ ← Also here!
│ Free space              │
└─────────────────────────┘
```

When the CPU switches from Process 1 to Process 2, **it doesn't touch RAM at all**. It just changes how it interprets virtual addresses.

Enter: **MMU**.

## The MMU: Just a Translator

The MMU's job is simple: **translate virtual addresses to physical addresses**.

That's it. No magic. Just a lookup table.

**Important**: The MMU is **hardware**. It's a physical component inside the CPU. The OS can't do virtual memory by itself—it needs hardware support.

Here's what actually happens:
1. **OS creates the page table** - A data structure in RAM with mappings
2. **OS sets the page table register** - Points the CPU to that page table's physical address
   - On x86: CR3 register
   - On ARM: TTBR0/TTBR1 registers (Translation Table Base Registers)
   - Different architectures, same concept
3. **CPU's MMU does the translation** - Hardware walks the page table on every memory access

The page table format is **defined by the CPU architecture** (x86-64, ARM, etc.). The OS must build tables in exactly the format the CPU expects. Without this hardware support, virtual memory is impossible.

**This is why**: You can't just "write software" to do virtual memory. The CPU must support it. Every memory access goes through the MMU hardware—software would be too slow.

### Concrete Example: Two Processes Sharing RAM

Let's say Process A needs 8 pages, Process B needs 9 pages. A page is 4 KB.

**Physical RAM** (actual hardware, just numbered slots):
```
Physical Pages (4 KB each):
┌─────┬─────────────┐
│ 0   │ Kernel      │
│ 1   │ Free        │
│ 2   │ A code      │
│ 3   │ A code      │
│ 4   │ Kernel      │
│ 5   │ B code      │
│ 6   │ B code      │
│ 7   │ A stack     │
│ 8   │ Free        │
│ 9   │ B data      │
│ 10  │ A heap      │
│ 11  │ B stack     │
│ 12  │ A data      │
│ 13  │ Free        │
│ 14  │ A heap      │
│ 15  │ B heap      │
│ 16  │ A data      │
│ 17  │ Kernel      │
│ 18  │ B code      │
│ 19  │ A data      │
│ 20  │ B data      │
│ 21  │ B heap      │
│ 22  │ B stack     │
│ 23  │ Free        │
└─────┴─────────────┘
```

Notice: Process A, Process B, kernel pages, and free pages are all **jumbled together**. No organization. No contiguity. That's the reality—physical RAM is just a pile of pages. The page tables create the illusion of order.

**When Process A is active**, the MMU uses Process A's page table:
```
Process A Virtual Pages:        Process A Page Table:
┌──────┬──────────────┐         Virtual Page → Physical Page
│  0   │ A code       │ ───────→    0 → 2
│  1   │ A code       │ ───────→    1 → 3
│  2   │ A data       │ ───────→    2 → 12
│  3   │ A data       │ ───────→    3 → 16
│  4   │ A data       │ ───────→    4 → 19
│  5   │ (unmapped)   │             5 → NOT PRESENT
│ ...  │ (huge gap)   │             ...
│  64  │ A heap       │ ───────→   64 → 10
│  65  │ A heap       │ ───────→   65 → 14
│ ...  │ (huge gap)   │             ...
│ 255  │ A stack      │ ───────→  255 → 7
└──────┴──────────────┘

Total: 8 pages mapped, rest are unmapped
```

**When Process B is active**, the MMU uses Process B's page table:
```
Process B Virtual Pages:        Process B Page Table:
┌──────┬──────────────┐         Virtual Page → Physical Page
│  0   │ B code       │ ───────→    0 → 5
│  1   │ B code       │ ───────→    1 → 6
│  2   │ B code       │ ───────→    2 → 18
│  3   │ B data       │ ───────→    3 → 9
│  4   │ B data       │ ───────→    4 → 20
│  5   │ (unmapped)   │             5 → NOT PRESENT
│ ...  │ (huge gap)   │             ...
│  64  │ B heap       │ ───────→   64 → 15
│  65  │ B heap       │ ───────→   65 → 21
│ ...  │ (huge gap)   │             ...
│ 254  │ B stack      │ ───────→  254 → 11
│ 255  │ B stack      │ ───────→  255 → 22
└──────┴──────────────┘

Total: 9 pages mapped, rest are unmapped
```

**Key observations**:

1. **Virtual space is sparse**: Huge gaps between code, data, heap, stack. That's fine—virtual addresses are free!

2. **Physical RAM is fragmented**: Process pages scattered everywhere, mixed with kernel pages and free pages. No organization at physical level.

3. **Same virtual page, different physical page**:
   - Process A virtual page 0 → Physical page 2
   - Process B virtual page 0 → Physical page 5

4. **Context switch = change page table**:
   - CPU just updates CR3 register to point to a different table
   - Same virtual address 0x00000000 now means different physical memory

**That's the entire mechanism.** No copying memory. No swapping to disk. Just update one register (CR3), and suddenly all addresses mean something different.

```
Process 1 accesses 0x08048000:
    ↓
MMU: "Let me check my table...
      0x08048000 for Process 1 → Physical address 0x00100000"
    ↓
CPU reads from physical 0x00100000


Process 2 accesses 0x08048000:
    ↓
MMU: "Let me check my table...
      0x08048000 for Process 2 → Physical address 0x00500000"
    ↓
CPU reads from physical 0x00500000
```

**Same virtual address, different physical address.** That's the entire mechanism.

## Where's the Lookup Table?

In something called **page tables**. They're just data structures stored in RAM.

**Important**: The page table format is **defined by the CPU hardware**, not the OS. Linux can't choose its own format—it must follow what x86 (or ARM, or RISC-V) hardware expects.

Here's the actual x86-64 page table entry format from `arch/x86/include/asm/pgtable_types.h`:

```
x86-64 Page Table Entry (64 bits):

Bit  Field                      Set by    Description
───────────────────────────────────────────────────────────────
 0   Present (_PAGE_PRESENT)    OS        Page is in RAM
 1   R/W (_PAGE_RW)             OS        Writable (1) or read-only (0)
 2   U/S (_PAGE_USER)           OS        User accessible (1) or kernel only (0)
 3   PWT                        OS        Page write-through
 4   PCD                        OS        Page cache disable
 5   Accessed (_PAGE_ACCESSED)  CPU       CPU sets this when page is read
 6   Dirty (_PAGE_DIRTY)        CPU       CPU sets this when page is written
 7   PSE/PAT                    OS        Page size (2MB page) or PAT
 8   Global (_PAGE_GLOBAL)      OS        Don't flush from TLB on CR3 reload
 9-11 Available                 OS        Software can use these
12-51 Physical Page Number      OS        Points to physical page (40 bits)
52-58 Available                 OS        Software can use these
59-62 Protection Keys           OS        Memory protection keys (optional)
 63  NX (_PAGE_NX)              OS        No Execute - page is not executable
```

Linux uses this exact format because **the CPU hardware expects it**. When the MMU walks the page table, it reads these bits in this exact layout.

In Linux, this is represented as:

```c
// From arch/x86/include/asm/pgtable_64_types.h
typedef unsigned long pteval_t;   // Page Table Entry VALUE (64-bit)
typedef struct { pteval_t pte; } pte_t;  // Wrapper: Page Table Entry
```

**That's it.** Just a 64-bit integer (`pteval_t` = **p**age **t**able **e**ntry **val**ue) with specific bit meanings defined by the x86 CPU architecture.

Linux wraps it in a struct (`pte_t`) for type safety, but underneath it's still just an unsigned long with the x86 hardware's expected bit layout.

### Reading and Modifying Page Table Entries

How does Linux actually read and modify these bits? Through helper functions that do bitwise operations.

**Example: Reading fields from a PTE**

```c
// From arch/x86/include/asm/pgtable.h

pte_t pte;  // A page table entry

// Check if page is present in RAM
if (pte_present(pte)) {
    // Expands to: (pte.pte & _PAGE_PRESENT) != 0
    // Just checking if bit 0 is set!
}

// Check if page is writable
if (pte_write(pte)) {
    // Expands to: (pte.pte & _PAGE_RW) != 0
    // Just checking if bit 1 is set!
}

// Get the physical page number (bits 12-51)
unsigned long pfn = pte_pfn(pte);
// Expands to: (pte.pte >> 12) & 0xFFFFFFFFF
// Shifts right by 12 bits (page offset) and masks to get 40-bit PFN
```

**Example: Creating/Modifying a PTE**

```c
// Create a new PTE pointing to physical page 0x1234
unsigned long physical_page = 0x1234;

pte_t new_pte = pfn_pte(physical_page, PAGE_KERNEL);
// This sets:
// - Physical page number to 0x1234 (bits 12-51)
// - Present bit (bit 0)
// - Writable bit (bit 1)
// - NX bit cleared (bit 63) - kernel code is executable

// Make a page read-only (clear bit 1)
pte_t readonly_pte = pte_wrprotect(new_pte);
// Expands to: pte.pte &= ~_PAGE_RW
// Just clears the R/W bit!

// Make a page writable (set bit 1)
pte_t writable_pte = pte_mkwrite(readonly_pte, vma);
// Expands to: pte.pte |= _PAGE_RW
// Just sets the R/W bit!

// Mark page as "not present" (clear bit 0)
pte_t invalid_pte = pte_clear_flags(new_pte, _PAGE_PRESENT);
// Expands to: pte.pte &= ~_PAGE_PRESENT
// Clear the present bit - CPU will page fault on access
```

**The key insight**: All these fancy function names (`pte_present`, `pte_write`, etc.) are just **bitwise operations on a 64-bit integer**. The kernel defines helper functions for readability, but underneath it's just:
- Reading bits: `value & mask`
- Setting bits: `value |= mask`
- Clearing bits: `value &= ~mask`

No magic. Just bit manipulation on hardware-defined fields.

Each process has its own page table. The CPU's CR3 register points to the current process's page table root.

From `arch/x86/include/asm/processor.h`:
```c
// CR3 register holds the physical address of the page table
static inline void load_cr3(pgd_t *pgdir) {
    write_cr3(__pa(pgdir));  // Load physical address into CR3
}
```

## How the CPU Uses Page Table Bits: Memory Protection

When the CPU accesses memory, it doesn't just translate the address. It also **checks the permission bits** in the page table entry. This is how memory protection actually works.

### The Read/Write Bit (Bit 1: _PAGE_RW)

**What it controls**: Whether the page can be written to.

```
Bit 1 = 0: Read-only
Bit 1 = 1: Read/write
```

**What the CPU does**:

```c
// User code tries to write to memory
int *ptr = (int *)0x400000;
*ptr = 42;  // Write operation

// CPU checks the PTE for virtual address 0x400000
// If (_PAGE_RW bit is 0):
//     → CPU raises Page Fault exception (#PF)
//     → Kernel's page fault handler runs
//     → Sends SIGSEGV to the process (segmentation fault)
// If (_PAGE_RW bit is 1):
//     → Write succeeds
```

**Real-world example**: Code segment (.text)

```c
// Code is mapped as read-only (bit 1 = 0)
void my_function() {
    // This function's code is at address 0x400000
}

// Try to modify the code
char *code = (char *)&my_function;
*code = 0x90;  // Try to write a NOP instruction

// Result: SIGSEGV!
// The PTE for 0x400000 has _PAGE_RW = 0
```

**Why is code read-only?**
1. **Security**: Prevents code injection attacks
2. **Sharing**: Multiple processes can share the same physical pages for read-only code
3. **Debugging**: Catch bugs where code accidentally writes to itself

### The No Execute Bit (Bit 63: _PAGE_NX)

**What it controls**: Whether the CPU can execute code from this page.

```
Bit 63 = 0: Executable
Bit 63 = 1: No Execute (NX)
```

**What the CPU does**:

```c
// CPU tries to fetch an instruction from memory
// For example, jumping to address on the stack
void (*func_ptr)() = (void (*)())0x7FFFFFFFE000;  // Stack address
func_ptr();  // Try to execute code on the stack

// CPU checks the PTE for 0x7FFFFFFFE000
// If (_PAGE_NX bit is 1):
//     → CPU raises Page Fault exception (#PF)
//     → Kernel's page fault handler runs
//     → Sends SIGSEGV to the process
// If (_PAGE_NX bit is 0):
//     → Execution proceeds
```

**Real-world example**: Stack is non-executable

```
Modern Linux maps the stack with NX bit set:

Stack PTE bits:
 Bit 0 (Present) = 1    ✓ Page is in RAM
 Bit 1 (R/W)     = 1    ✓ Page is writable (for local variables)
 Bit 2 (User)    = 1    ✓ User mode can access
 Bit 63 (NX)     = 1    ✓ NOT executable

Result: You can read/write the stack, but can't execute code from it.
```

**Why is this important?** It stops a classic attack:

```c
// Classic stack buffer overflow attack (doesn't work with NX!)
void vulnerable_function(char *input) {
    char buffer[64];
    strcpy(buffer, input);  // Overflow! Can overwrite return address
}

// Attacker tries to:
// 1. Overflow buffer to overwrite return address
// 2. Point return address to shellcode on the stack
// 3. When function returns, jump to stack and execute shellcode

// With NX bit set on stack:
// Step 3 fails! CPU refuses to execute from stack → SIGSEGV
```

This is why modern systems have "non-executable stack" protection. It's not software magic—it's **just a bit in the page table entry** that the CPU hardware checks.

### The User/Supervisor Bit (Bit 2: _PAGE_USER)

**What it controls**: Whether user mode can access this page.

```
Bit 2 = 0: Kernel only (supervisor)
Bit 2 = 1: User accessible
```

**What the CPU does**:

```c
// User mode code tries to access kernel memory
int *kernel_ptr = (int *)0xFFFF888000000000;  // Kernel address
int value = *kernel_ptr;  // Try to read

// CPU checks:
// 1. Current privilege level (CPL in CS register)
// 2. PTE's _PAGE_USER bit
// If (CPL == 3 && _PAGE_USER == 0):  // User mode, kernel page
//     → CPU raises Page Fault exception (#PF)
//     → Sends SIGSEGV
```

**This is how kernel memory is protected**: Kernel pages have `_PAGE_USER = 0`, so user mode can't access them even though they're in the same address space.

### Putting It Together: How Memory Access Actually Works

When the CPU accesses memory, here's the full sequence:

```
1. CPU has virtual address (e.g., 0x7FFFFFFFE000)
2. CPU mode check:
   - If in user mode (CPL=3), can only access pages with _PAGE_USER=1
   - If in kernel mode (CPL=0), can access any page

3. MMU walks page table:
   - Extract page number: 0x7FFFFFFFE000 >> 12 = 0x7FFFFFFFF
   - Look up PTE in current page table (pointed to by CR3)

4. CPU checks PTE bits:
   - Bit 0 (Present): Is page in RAM?
     If 0 → Page Fault (page not loaded)

   - Bit 1 (R/W): For write operations, is page writable?
     If 0 and trying to write → Page Fault (permission denied)

   - Bit 2 (User): In user mode, is page user-accessible?
     If 0 and in user mode → Page Fault (permission denied)

   - Bit 63 (NX): For instruction fetch, is page executable?
     If 1 and trying to execute → Page Fault (permission denied)

5. If all checks pass:
   - Extract physical page number from PTE (bits 12-51)
   - Add page offset: physical_addr = (PTE_pfn << 12) | (virt_addr & 0xFFF)
   - Access physical memory

6. If any check fails:
   - CPU raises #PF exception
   - Kernel page fault handler examines the fault
   - Either fixes it (e.g., loads page from disk) or kills process (SIGSEGV)
```

**The key insight**: Features like "memory protection," "non-executable stack," and "kernel isolation" aren't software abstractions. They're **hardware checks** that the CPU performs on every memory access using bits in the page table.

The OS just sets the right bits. The CPU enforces them.

### Example: Why You Can't Execute From the Heap

```c
// Allocate memory on the heap
char *buffer = malloc(1024);

// Write some shellcode
buffer[0] = 0x90;  // NOP instruction
// ... more code ...

// Try to execute it
void (*func)() = (void (*)())buffer;
func();  // SIGSEGV!

// Why? The heap PTE has:
// Bit 1 (R/W) = 1      ✓ Writable (can store data)
// Bit 63 (NX) = 1      ✗ NOT executable

// The CPU refuses to fetch instructions from a page with NX=1
```

**But wait**, some programs need executable memory (JIT compilers, etc.). How do they do it?

```c
#include <sys/mman.h>

// Allocate memory with execute permission
void *buffer = mmap(NULL, 1024,
                    PROT_READ | PROT_WRITE | PROT_EXEC,  // Request executable!
                    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

// Kernel creates PTE with:
// Bit 1 (R/W) = 1      ✓ Writable
// Bit 63 (NX) = 0      ✓ Executable

// Now this works:
void (*func)() = (void (*)())buffer;
func();  // Executes successfully
```

**This is exactly how the JVM does JIT compilation**. When the Java Virtual Machine compiles bytecode to native machine code at runtime, it:
1. Calls `mmap()` with `PROT_WRITE` to allocate writable memory
2. Writes the compiled machine code to that memory
3. Calls `mprotect()` to change permissions to `PROT_EXEC` (and remove write)
4. Executes the generated code

The kernel just sets the appropriate bits in the page table entry.

The OS gives you control, but you have to explicitly request it. By default, modern systems follow **W^X (Write XOR Execute)**: Memory is either writable OR executable, never both (unless you specifically ask for it).

**No magic. Just bits.** The "magic" of memory protection is just the CPU checking bits in a 64-bit integer on every memory access. Pure logic.

### Quiz: What Happens Here?

Now that you understand page table entries and memory protection, let's test your intuition:

```c
int* ptr = NULL;
*ptr = 42;  // What happens here?

char* name1 = "Hello";
name1[0] = 'A';  // What happens here?

char name2[] = "Hello";
name2[0] = 'B';  // What happens here?
```

**Answer 1: NULL pointer dereference - crashes**
```c
int* ptr = NULL;       // ptr = 0x00000000
*ptr = 42;             // Try to write to address 0

// What the CPU does:
// 1. Look up PTE for virtual address 0x00000000
// 2. Check bit 0 (Present)
//    → Bit 0 = 0 (NOT PRESENT - this is the NULL guard page)
// 3. CPU raises Page Fault exception (#PF)
// 4. Kernel sees: address 0, user mode, write attempt
// 5. Kernel sends SIGSEGV to process
//
// Result: Segmentation fault (core dumped)
```

The NULL page (first page at address 0) is deliberately left unmapped. Any access to it triggers a page fault. This is why dereferencing NULL pointers crashes your program.

**Answer 2: String literal in .rodata - crashes**
```c
char* name1 = "Hello";  // name1 points to string literal in .rodata
name1[0] = 'A';         // Try to write to .rodata

// What the CPU does:
// 1. "Hello" is stored in .rodata (read-only data section)
// 2. Look up PTE for .rodata address (e.g., 0x00400500)
// 3. Check PTE bits:
//    Bit 0 (Present) = 1    ✓ Page is in RAM
//    Bit 1 (R/W)     = 0    ✗ Page is READ-ONLY
//    Bit 2 (User)    = 1    ✓ User accessible
//    Bit 63 (NX)     = 1    ✓ Not executable
// 4. Trying to write when R/W = 0
// 5. CPU raises Page Fault exception (#PF)
// 6. Kernel sends SIGSEGV to process
//
// Result: Segmentation fault (core dumped)
```

String literals like `"Hello"` are stored in the `.rodata` section, which is mapped read-only. The ELF loader sets bit 1 (R/W) to 0 for this section. Trying to modify read-only memory crashes.

**Answer 3: Array on stack - succeeds**
```c
char name2[] = "Hello";  // Array on stack, initialized with "Hello"
name2[0] = 'B';          // Write to stack

// What the CPU does:
// 1. name2 is a local array on the stack
// 2. The string "Hello" is COPIED from .rodata to the stack
// 3. Look up PTE for stack address (e.g., 0x7FFFFFFFE000)
// 4. Check PTE bits:
//    Bit 0 (Present) = 1    ✓ Page is in RAM
//    Bit 1 (R/W)     = 1    ✓ Page is writable
//    Bit 2 (User)    = 1    ✓ User accessible
//    Bit 63 (NX)     = 1    ✓ Not executable (doesn't matter for write)
// 5. All checks pass
// 6. CPU translates virtual → physical address
// 7. Write succeeds
//
// Result: Works fine
```

**The difference**:
- `char* name1 = "Hello";` - Pointer to read-only `.rodata` → crash on write
- `char name2[] = "Hello";` - Array on writable stack → write succeeds

**Key insight**: The CPU doesn't care about C syntax or "string literals" vs "arrays". It just checks bit 1 (R/W) in the page table entry. If R/W=0 and you try to write, page fault. If R/W=1, write succeeds. Pure logic.

## Context Switch: The "Magic" Revealed

When the OS switches from Process 1 to Process 2:

```c
// From kernel/sched/core.c (simplified)
static void context_switch(struct task_struct *prev,
                          struct task_struct *next) {
    // 1. Switch page tables
    if (prev->mm != next->mm) {  // mm = Memory Manager (pointer to mm_struct)
        switch_mm(prev->mm, next->mm, next);  // Updates CR3 register
    }

    // 2. Switch to next process's stack
    switch_to(prev, next, prev);  // Assembly magic for stack/registers
}
```

**Step 1: Update CR3**

```c
// From arch/x86/mm/tlb.c
void switch_mm(struct mm_struct *prev, struct mm_struct *next,
               struct task_struct *tsk) {
    // Load the new page table into CR3
    load_cr3(next->pgd);

    // Now the MMU translates using Process 2's page tables!
}
```

That's it. The CPU now translates virtual addresses using Process 2's page table instead of Process 1's.

**Result**: Same virtual address `0x08048000` now maps to Process 2's physical memory.

## What Actually Happens in Physical RAM

Physical RAM doesn't care about processes. It's just bytes at physical addresses.

```
Physical RAM (actual hardware):
┌─────────────────────────┐
│ 0x00000000: Kernel      │
│ 0x00100000: Process 1   │ ← Virtual 0x08048000 (when Process 1 is active)
│ 0x00500000: Process 2   │ ← Virtual 0x08048000 (when Process 2 is active)
│ 0x00900000: Free        │
│ 0x10000000: Process 1   │ ← Virtual 0xBFFFE000 (Process 1's stack)
│ ...                     │
└─────────────────────────┘
```

Process 1's memory might be scattered all over physical RAM. Process 2's memory might be scattered differently. **The page tables track where each virtual page actually lives in physical RAM.**

## The task_struct: The Process Descriptor

How does the kernel keep track of all this? A data structure called `task_struct`.

From `include/linux/sched.h`:
```c
struct task_struct {
    volatile long state;           // Process state: running, sleeping, etc.
    void *stack;                   // Kernel stack pointer
    int pid;                       // Process ID

    struct mm_struct *mm;          // Memory descriptor (page tables!)
    struct files_struct *files;    // Open files

    // ... hundreds of other fields
};
```

The `mm_struct` contains the page table pointer:

From `include/linux/mm_types.h:805`:
```c
struct mm_struct {
    pgd_t *pgd;                    // Page Global Directory (CR3 points here!)

    unsigned long start_code;      // .text segment start
    unsigned long end_code;        // .text segment end
    unsigned long start_data;      // .data segment start
    unsigned long start_brk;       // Heap start
    unsigned long brk;             // Current heap end
    unsigned long start_stack;     // Stack start

    // ... more fields
};
```

**That's all a process is**: A `task_struct` with pointers to memory, files, and other resources.

## Process Creation: fork()

What happens when you call `fork()`?

```c
pid_t pid = fork();
```

**Common misconception**: The OS copies the entire process memory.

**Reality**: The OS uses copy-on-write.

From `kernel/fork.c`:
```c
// Simplified
long do_fork(unsigned long clone_flags, /* ... */) {
    struct task_struct *p;

    // 1. Allocate new task_struct
    p = copy_process(clone_flags, /* ... */);

    // 2. Copy mm_struct (but not the actual memory!)
    if (clone_flags & CLONE_VM) {
        // Thread: Share the same mm_struct
        p->mm = current->mm;
    } else {
        // Fork: Copy mm_struct, but mark pages as copy-on-write
        p->mm = dup_mm(current->mm);
    }

    // 3. Child gets its own PID
    p->pid = alloc_pid();

    // 4. Add to run queue
    wake_up_new_task(p);

    return p->pid;
}
```

**Copy-on-write mechanism**:
1. Child process gets its own page table
2. Child's page table points to the **same physical pages** as parent
3. All pages marked **read-only** in both parent and child
4. When either tries to write → page fault
5. Kernel copies that one page, updates page table
6. Now parent and child have separate copies of that page

**Result**: Fork is fast. Memory is only copied when actually modified.

## Process vs Thread: The Linux Truth

**Common misconception**: A process is a container that holds multiple threads, like this:

```c
// What people THINK Linux does:
struct process {
    struct mm_struct *mm;
    struct thread threads[];  // Array of threads
    // ...
};

struct thread {
    void *stack;
    registers regs;
    // ...
};
```

**Wrong.**

### In Linux, There's No Separate "Process" and "Thread" Structure

Linux has only one structure: `task_struct`. **Everything is a task.**

What we call a "process" is just a task with its own `mm_struct`.
What we call a "thread" is just a task that **shares** `mm_struct` with another task.

```c
// From include/linux/sched.h
struct task_struct {
    volatile long state;
    void *stack;                   // Each task has its own kernel stack
    int pid;                       // Each task has its own PID (thread ID)
    int tgid;                      // Thread Group ID (what we call "PID" in userspace)

    struct mm_struct *mm;          // SHARED by threads, unique for processes
    struct files_struct *files;    // Can be shared or separate
    struct fs_struct *fs;          // Can be shared or separate
    struct signal_struct *signal;  // Shared by threads in same group

    // ... hundreds of other fields
};
```

**Key insight**: Both "processes" and "threads" are represented by `task_struct`. The only difference is **which resources they share**.

### The clone() System Call: One Function, Many Behaviors

When you spawn a new process using `fork()`, or spawn a new thread using `pthread_create()`, both ultimately call the same system call: `clone()`. The only difference is the flags passed to it.

```c
// From kernel/fork.c
long do_fork(unsigned long clone_flags, /* ... */) {
    struct task_struct *p;

    // Always creates a new task_struct
    p = copy_process(clone_flags, /* ... */);

    // The flags determine what's shared
    if (clone_flags & CLONE_VM) {
        p->mm = current->mm;        // Share address space (THREAD)
    } else {
        p->mm = dup_mm(current->mm); // Copy address space (PROCESS)
    }

    if (clone_flags & CLONE_FILES) {
        p->files = current->files;   // Share file descriptors
    } else {
        p->files = dup_files(current->files); // Copy file descriptors
    }

    if (clone_flags & CLONE_FS) {
        p->fs = current->fs;         // Share filesystem info (cwd, root, umask)
    } else {
        p->fs = copy_fs_struct(current->fs);
    }

    // ... same pattern for other resources

    return p->pid;
}
```

**Creating a process** (fork):
```c
// fork() calls clone with minimal flags
clone(SIGCHLD, NULL);
// Result: New task_struct with ALL resources duplicated
```

**Creating a thread** (pthread_create):
```c
// pthread_create() calls clone with sharing flags
clone(CLONE_VM | CLONE_FS | CLONE_FILES | CLONE_SIGHAND |
      CLONE_THREAD | CLONE_SYSVSEM, stack);
// Result: New task_struct with MOST resources shared
```

### What "Same Process" Actually Means

When we say "threads in the same process," we mean tasks that have:

1. **`CLONE_THREAD` flag set**: Makes them part of the same thread group
2. **Same `tgid` (Thread Group ID)**: This is what `getpid()` returns
3. **Shared `mm_struct`**: Same virtual address space
4. **Shared signal handlers**: Signals delivered to the group

```c
// Task 1 (main thread):
task_struct {
    pid:   1234,      // Kernel's task ID
    tgid:  1234,      // Thread group ID (shown as PID to user)
    mm:    0xABCD,    // Pointer to mm_struct
    files: 0x1234,    // Pointer to files_struct
}

// Task 2 (created thread):
task_struct {
    pid:   1235,      // Different task ID (shown as TID to user)
    tgid:  1234,      // SAME thread group ID ← "same process"
    mm:    0xABCD,    // SAME mm_struct pointer ← shared address space
    files: 0x1234,    // SAME files_struct pointer ← shared file descriptors
}

// Task 3 (forked process):
task_struct {
    pid:   1236,
    tgid:  1236,      // Different TGID ← "different process"
    mm:    0xBEEF,    // Different mm_struct ← separate address space
    files: 0x5678,    // Different files_struct ← separate file descriptors
}
```

### How the Kernel Sees It

To the kernel scheduler, there's no difference between a "process" and a "thread." They're all just tasks to schedule.

```c
// From kernel/sched/core.c
void schedule(void) {
    struct task_struct *prev, *next;

    prev = current;  // Could be a "process" or a "thread" - doesn't matter
    next = pick_next_task();  // Could be a "process" or a "thread" - doesn't matter

    context_switch(prev, next);  // Just switch tasks
}
```

The scheduler doesn't care if two tasks share `mm` or not. It just:
1. Saves `prev`'s registers
2. Loads `next`'s registers
3. Switches page tables (if `prev->mm != next->mm`)
4. Jumps to next task

### Visualizing the Truth

Here's what a "multi-threaded process" actually looks like in the kernel:

```
Userspace view: "Process 1234 with 3 threads"

Kernel reality: 3 separate task_struct's that share resources

task_struct (PID=1234, TGID=1234)
├─ stack: 0x7FFFFFFFE000  ← Thread 1's stack
├─ mm:    0xABCD           ─┐
├─ files: 0x1234           ─┤
└─ ...                      │
                            │ Shared!
task_struct (PID=1235, TGID=1234)  │
├─ stack: 0x7FFFFFE000  ← Thread 2's stack  │
├─ mm:    0xABCD           ─┤
├─ files: 0x1234           ─┤
└─ ...                      │
                            │
task_struct (PID=1236, TGID=1234)  │
├─ stack: 0x7FFFFFD000  ← Thread 3's stack  │
├─ mm:    0xABCD           ─┘
├─ files: 0x1234           ─┘
└─ ...

mm_struct (0xABCD) ← ONE instance, shared by all 3 tasks
├─ pgd: (page table root)
├─ start_code, end_code
├─ start_brk, brk
└─ ...

files_struct (0x1234) ← ONE instance, shared by all 3 tasks
├─ fd[0]: stdin
├─ fd[1]: stdout
└─ ...
```

**Key observations**:

1. **No "process contains threads" hierarchy**: All three are independent `task_struct`s at the same level
2. **Same mm pointer**: All three point to the same `mm_struct` instance
3. **Different stacks**: Each task has its own stack (different addresses)
4. **Kernel schedules all 3**: They compete for CPU time like any other tasks

### Memory Layout with Threads

When multiple threads exist, they all see the **same virtual address space** (because they share `mm`):

```
Thread 1 view:              Thread 2 view:              Thread 3 view:
┌──────────────┐            ┌──────────────┐            ┌──────────────┐
│ Thread 1     │            │ Thread 1     │            │ Thread 1     │
│ stack        │            │ stack        │            │ stack        │
├──────────────┤            ├──────────────┤            ├──────────────┤
│ Thread 2     │            │ Thread 2     │            │ Thread 2     │
│ stack        │            │ stack        │            │ stack        │
├──────────────┤            ├──────────────┤            ├──────────────┤
│ Thread 3     │            │ Thread 3     │            │ Thread 3     │
│ stack        │            │ stack        │            │ stack        │
├──────────────┤            ├──────────────┤            ├──────────────┤
│              │            │              │            │              │
│ Shared heap  │            │ Shared heap  │            │ Shared heap  │
│              │            │              │            │              │
├──────────────┤            ├──────────────┤            ├──────────────┤
│ .data        │            │ .data        │            │ .data        │
├──────────────┤            ├──────────────┤            ├──────────────┤
│ .text        │            │ .text        │            │ .text        │
└──────────────┘            └──────────────┘            └──────────────┘
      ↑                           ↑                           ↑
      └───────────────────────────┴───────────────────────────┘
                    Same mm->pgd (same page table!)
```

All three threads use the **same page table** (pointed to by `mm->pgd`), so they see identical virtual memory.

### Why This Design?

**Simplicity**: One structure (`task_struct`) represents all execution contexts. The scheduler doesn't need special cases for "processes" vs "threads."

**Flexibility**: You can choose exactly which resources to share:
- Share memory but not file descriptors: `clone(CLONE_VM)`
- Share file descriptors but not memory: `clone(CLONE_FILES)`
- Share both: `clone(CLONE_VM | CLONE_FILES)` (typical thread)
- Share nothing: `clone(0)` (typical process)

**Performance**: Creating a thread is cheap - just allocate a new `task_struct` and stack, point to existing `mm_struct`. No copying memory or page tables.

### The Takeaway

In Linux, there's no "process contains threads" structure. **Everything is a task_struct.**

What we call a "process" or "thread" is just a userspace concept. To the kernel:
- "Process" = task with unique `mm` and `tgid`
- "Thread" = task with shared `mm` and parent's `tgid`

Both are scheduled the same way. Both have their own `task_struct`. Both are just **tasks** that happen to share (or not share) resources.

**No magic. Just pointers and flags.**

## The "OS Executes Process" Myth

Let's go back to the original misconception: "The OS executes the process."

**What actually happens**:

1. **Process runs in user mode**: CPU directly executes process code
2. **Process makes a system call**: CPU switches to kernel mode
3. **Kernel handles the request**: Kernel code executes
4. **Kernel returns**: CPU switches back to user mode, process continues

The CPU does the execution. The OS just switches between user mode (process code) and kernel mode (OS code).

From `arch/x86/entry/entry_64.S`:
```asm
; System call entry point
ENTRY(entry_SYSCALL_64)
    ; Save user stack pointer
    swapgs
    movq %rsp, PER_CPU_VAR(cpu_tss_rw + TSS_sp2)

    ; Switch to kernel stack
    movq PER_CPU_VAR(cpu_current_top_of_stack), %rsp

    ; Now in kernel mode, call the system call handler
    call do_syscall_64

    ; Return to user mode
    swapgs
    sysretq
END(entry_SYSCALL_64)
```

**User mode**: CPU uses process page tables, restricted instructions
**Kernel mode**: CPU can access everything, privileged instructions allowed

The CPU switches modes. The OS doesn't "run" the process—it configures the CPU, then the CPU runs the process.

## Putting It All Together

**What we learned**:

1. **Virtual memory** = Each process has its own address space
2. **MMU** = Hardware that translates virtual → physical addresses
3. **Page tables** = Lookup tables stored in RAM (one per process)
4. **CR3 register** = Points to current process's page table root
5. **Context switch** = Update CR3, switch stacks, done
6. **fork()** = Copy task_struct and page tables, use copy-on-write for memory
7. **Thread** = Shares page tables with parent process
8. **CPU executes processes** = OS just sets up page tables and switches modes

## The Takeaway

There's no magic. It's all just:
- Data structures (task_struct, mm_struct, page tables)
- Hardware registers (CR3, instruction pointer, stack pointer)
- CPU modes (user vs kernel)
- Simple mechanisms (table lookups, register updates)

When Process 1 is running:
- CR3 points to Process 1's page table
- Virtual address 0x08048000 → Physical address X

When Process 2 is running:
- CR3 points to Process 2's page table
- Virtual address 0x08048000 → Physical address Y

**Same address, different translation.** That's the "magic" of the MMU.

Actually, scratch that. There's no magic. It's just a lookup table and a register. **Pure logic.**
