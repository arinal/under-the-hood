# Low-Level Mindset: Demystifying the "Magic"

A technical documentation project that transforms seemingly magical computer behaviors into understandable logic.

**The goal is to build intuition, not expertise.** You won't become an assembly programmer or kernel developer by reading this. But you'll reach that "aha!" moment—when something that seemed like magic suddenly makes sense. Once you think "oh, that's how it works," the goal is achieved.

## Philosophy

> "What seems like magic is only logic we haven't understood yet."

This project takes complex, low-level computing concepts and breaks them down systematically. By reading Linux kernel source code, examining real implementations, and building concrete examples, we transform mysterious system behaviors into comprehensible mechanisms.

## What You'll Find Here

This is a **work in progress** - a living document that grows as I learn. Each section builds from first principles to demonstrate that nothing is truly magical - it's all deterministic logic:

### 1. Hardware (`1_hardware/`)
Understanding the physical layer:
- CPU architecture and instruction execution (fetch-decode-execute, registers, stack)
- CPU-hardware interface (GPIO, I2C/SPI, memory-mapped I/O, DMA, interrupts)
- Microcontrollers: bare-metal programming without an OS
- Memory protection: privilege levels, MMU, page tables, syscalls, exceptions

### 2. Operating Systems (`2_os/`)
How the OS manages and orchestrates resources:
- Process management and scheduling
- Memory management and virtual address spaces
- System calls and kernel interfaces
- Device drivers and I/O subsystems

### 3. User Space (`3_user/`)
User-level applications that still require low-level understanding:
- Language runtimes (JVM, Python interpreter, V8)
- Async patterns and event loops
- Video players and media pipelines
- Terminal emulators and PTY handling
- Database internals (query execution, storage engines)
- Memory allocators and garbage collectors
- Debuggers and profilers

### 4. Example Code (`src/`)
Working implementations that demonstrate concepts in practice.

## Approach

Each document follows a pattern:
1. **Start with the question**: What seems magical or confusing?
2. **Show the data structures**: What does the kernel/system actually track?
3. **Trace the execution**: Walk through the actual code paths
4. **Build intuition**: Connect the pieces to show it's just logic

All explanations reference:
- Real Linux kernel source code
- Actual data structures and function calls
- Concrete examples with line numbers

## Contributing

When adding documentation:
- Always reference actual source code (file paths and line numbers)
- Include ASCII diagrams for complex flows
- Start with high-level intuition before diving into details
- Avoid hand-waving - show the actual mechanisms
- Remember: if it seems like magic, we just need to read more code

## Tools

All examples can be compiled and run on Linux. Some utilities used:
- GCC/Clang for compilation
- GDB for debugging and inspection
- Linux kernel source for reference
- `strace`, `ltrace`, `perf` for runtime analysis
- `radare2` for binary analysis and reverse engineering

---

**Remember**: There's no magic in computers. Only logic, state machines, and data structures. This project is about understanding the logic.
