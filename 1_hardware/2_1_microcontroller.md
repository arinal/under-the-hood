# Microcontrollers: Running Code Without an OS

What happens when you power on an Arduino? There's no Linux. No Windows. No bootloader menu. No "Loading..." screen.

**The LED just blinks.**

And here's the thing—Arduino isn't an operating system. It's just a bunch of C++ libraries sitting on top of a bare ATmega328P chip. The "magic" of `digitalWrite(13, HIGH)` is just a wrapper around direct register writes.

In this chapter, we'll skip Arduino entirely and program the ATmega328P directly. No libraries. No abstractions. Just you and the hardware.

## The Big Question: What IS a Microcontroller?

**Most people think**: "A microcontroller is a small computer."

**True, but misleading.**

A microcontroller isn't just a *small* computer—it's a *complete* computer on a single chip. Everything you need is inside:

```
┌──────────────────────────────────────┐
│        ATmega328P (Arduino's chip)   │
│                                      │
│   ┌─────────┐       ┌─────────┐      │
│   │   CPU   │       │  Flash  │      │
│   │  8-bit  │       │  32KB   │      │  ← Your program lives here
│   │  20MHz  │       │ (ROM)   │      │
│   └─────────┘       └─────────┘      │
│                                      │
│   ┌─────────┐       ┌─────────┐      │
│   │   RAM   │       │ EEPROM  │      │
│   │   2KB   │       │   1KB   │      │  ← Variables go here
│   └─────────┘       └─────────┘      │
│                                      │
│   ┌─────────────────────────────────┐│
│   │  GPIO, Timers, ADC, UART, SPI   ││  ← Built-in peripherals
│   └─────────────────────────────────┘│
└──────────────────────────────────────┘
```

**Compare that to a desktop CPU**:

```
┌─────────────────┐
│   Intel Core    │
│                 │
│  - CPU cores    │
│  - Cache        │
│  - NO RAM       │ ──┬──► External RAM (16GB DDR4)
│  - NO Storage   │   ├──► External SSD (1TB)
│  - NO GPIO      │   ├──► External GPU
│  - NO Timers    │   └──► External everything...
└─────────────────┘
      Needs OS
```

The desktop CPU is *just* a CPU. It needs external RAM, external storage, and an operating system to do anything useful.

The microcontroller? No external RAM. No external storage. Everything is inside the chip. **Plug in power. It runs.** That's it.

## What Happens at Power-On?

Remember from the first chapter: a CPU does one thing—**fetch an instruction from memory, then execute it**. Over and over. Forever.

Whether it's an Intel Core i9 or an ATmega328P, the fundamental operation is identical.

The difference? What's sitting in memory when the CPU starts.

**When you power on a PC:**
```
Power → BIOS → Bootloader → Kernel → Init → Systemd → Login → Shell → Your program
```

The CPU fetches instructions from BIOS first. BIOS loads a bootloader. Bootloader loads the kernel. Kernel loads init. And so on. 30 seconds and millions of lines of code later, your program runs.

**When you power on a microcontroller:**
```
Power → Your program
```

The CPU fetches your first instruction immediately. **Your code starts running in microseconds.**

### Why Does a PC Need an OS, But a Microcontroller Doesn't?

**A PC is a general-purpose machine.** Right now, your computer might be:
- Playing music in the background
- Downloading a file from the internet
- Running a browser with 50 tabs
- Checking for new emails
- Updating software

All at the same time. With a GPU, SSD, network card, USB devices, and a dozen other peripherals. Something needs to coordinate all of this—decide which program gets the CPU next, which data goes to which device, how memory is shared. That "something" is the operating system.

**A microcontroller is a single-purpose machine.** It does one thing:
- Blink an LED
- Read a temperature sensor every second
- Follow a line (line-follower robot)
- Control a motor speed
- Monitor a door sensor
- Run a washing machine cycle

No multitasking. No resource conflicts. No need for coordination. Your code runs, and nothing else exists.

**That's why an OS would be overkill.** The microcontroller has 2KB of RAM. The OS kernel alone would need more than that. And what would it even manage? There's only one program, and it owns everything.

## The Memory Map: Where Everything Lives

Here's what the CPU sees when it accesses memory:

```
Address         What's There
─────────────────────────────────────────────────────
0x0000-0x001F   32 CPU Registers (r0-r31)
                └─ Super fast, inside the CPU itself

0x0020-0x005F   64 I/O Registers
                └─ PORTB, DDRB, PINB live here!
                └─ Write here → control hardware

0x0060-0x00FF   160 Extended I/O Registers
                └─ More peripherals (timers, ADC, UART)

0x0100-0x08FF   2048 bytes of RAM
                └─ Your variables, stack
                └─ Stack grows DOWN from 0x08FF
```

**The key insight**: I/O registers are just memory addresses. Writing to address `0x25` doesn't store data—it controls physical pins!

```c
// This isn't storing a value. This is setting a voltage!
*(volatile uint8_t *)0x25 = 0b00100000;  // Pin PB5 goes to 5V
```

Same memory-mapped I/O concept from the previous chapter. The microcontroller just makes it more direct.

## GPIO: The Simplest Hardware Control

Every GPIO port has **three registers**:

```
DDRx  (Data Direction Register)
      └─ 0 = Input, 1 = Output

PORTx (Output Register)
      └─ Output mode: 0 = 0V, 1 = 5V
      └─ Input mode:  0 = floating, 1 = pull-up enabled

PINx  (Input Register)
      └─ Read current state of pins
```

**Example: PORTB controls pins PB0 through PB7**

```
DDRB  at address 0x24
PORTB at address 0x25
PINB  at address 0x23
```

### Making PB5 an Output and Setting it HIGH

```
Step 1: Configure as output
        DDRB = 0b00100000  (bit 5 = 1)

        What happens:
        └─ CPU writes to address 0x24
        └─ GPIO controller sees: "Pin 5 is now an output"
        └─ Internal transistor configured as output driver

Step 2: Set output HIGH
        PORTB = 0b00100000  (bit 5 = 1)

        What happens:
        └─ CPU writes to address 0x25
        └─ GPIO controller sees: "Pin 5 output = HIGH"
        └─ Output transistor connects pin to VCC
        └─ Physical pin goes to 5V
        └─ Current flows through LED
        └─ LIGHT!
```

**From register write to photons: about 2 clock cycles (125 nanoseconds at 16MHz).**

## Let's Blink an LED: Assembly

Here's the complete program. Every. Single. Instruction.

```asm
; LED blink on PB5 (Arduino pin 13)
; ATmega328P @ 16MHz

.include "m328Pdef.inc"    ; Register definitions

; === RESET VECTOR ===
.org 0x0000                ; Address 0x0000 = reset vector
    rjmp main              ; Jump to main (first thing CPU executes)

; === MAIN PROGRAM ===
.org 0x0034                ; After interrupt vectors
main:
    ; Initialize stack pointer (required for CALL/RET)
    ldi r16, HIGH(RAMEND)  ; r16 = 0x08
    out SPH, r16           ; Stack pointer high = 0x08
    ldi r16, LOW(RAMEND)   ; r16 = 0xFF
    out SPL, r16           ; Stack pointer low = 0xFF
                           ; Stack now at 0x08FF (top of RAM)

    ; Configure PB5 as output
    ldi r16, (1 << PB5)    ; r16 = 0b00100000
    out DDRB, r16          ; DDRB = 0b00100000
                           ; PB5 is now an output!

loop:
    ; === LED ON ===
    sbi PORTB, PB5         ; Set Bit in I/O register
                           ; PORTB bit 5 = 1
                           ; Pin goes to 5V
                           ; LED lights up!

    ; Delay ~500ms (nested loops)
    ldi r18, 41
delay_on_outer:
    ldi r19, 250
delay_on_middle:
    ldi r20, 250
delay_on_inner:
    dec r20                ; r20 = r20 - 1
    brne delay_on_inner    ; if r20 != 0, keep looping
    dec r19
    brne delay_on_middle
    dec r18
    brne delay_on_outer

    ; === LED OFF ===
    cbi PORTB, PB5         ; Clear Bit in I/O register
                           ; PORTB bit 5 = 0
                           ; Pin goes to 0V
                           ; LED turns off!

    ; Delay ~500ms
    ldi r18, 41
delay_off_outer:
    ldi r19, 250
delay_off_middle:
    ldi r20, 250
delay_off_inner:
    dec r20
    brne delay_off_inner
    dec r19
    brne delay_off_middle
    dec r18
    brne delay_off_outer

    rjmp loop              ; Jump back to loop (forever)
```

### How the Delay Works

**At 16MHz, each clock cycle is 62.5 nanoseconds.**

```
Inner loop:
    dec r20      ; 1 cycle
    brne inner   ; 2 cycles if branch taken, 1 if not

    250 iterations × 3 cycles ≈ 750 cycles

Middle loop:
    250 × 750 ≈ 187,500 cycles

Outer loop:
    41 × 187,500 ≈ 7,687,500 cycles

Time: 7,687,500 × 62.5ns ≈ 480ms ≈ 500ms
```

**You're counting CPU cycles to measure time.** No OS timer, no system call—just math and loops.

## Let's Blink an LED: C

**"Can a microcontroller run C?"**

Wrong question. The CPU doesn't know what C is. The CPU only understands machine code—binary instructions like `0b1110000000010000`.

The right framing: **the C compiler knows the CPU**. The compiler reads your C code and generates the exact machine instructions that this specific CPU understands. `avr-gcc` knows how to generate AVR instructions. `arm-gcc` knows ARM. `gcc` knows x86.

So when you write C for a microcontroller, you're not "running C"—you're using a compiler to translate C into the same machine code you'd write by hand in assembly. The CPU never sees C. It only sees the binary result.

The workflow: **Write C → Compile to AVR instructions → Embed into Flash memory → CPU executes.**

```c
#include <avr/io.h>        // Register definitions
#include <util/delay.h>    // Delay functions

int main(void) {
    // Configure PB5 as output
    DDRB |= (1 << PB5);    // Set bit 5 of DDRB

    // Infinite loop
    while (1) {
        PORTB |= (1 << PB5);   // LED ON
        _delay_ms(500);

        PORTB &= ~(1 << PB5);  // LED OFF
        _delay_ms(500);
    }

    return 0;  // Never reached
}
```

### What Does `DDRB` Actually Mean?

```c
// From <avr/io.h>:
#define DDRB  _SFR_IO8(0x04)

// _SFR_IO8 expands to:
#define _SFR_IO8(addr) (*((volatile uint8_t *)((addr) + 0x20)))

// So DDRB is actually:
*((volatile uint8_t *)(0x04 + 0x20))
= *((volatile uint8_t *)0x24)

// Which is: "the byte at memory address 0x24"
```

**When you write `DDRB |= (1 << PB5)`:**

```
The compiler generates:

    sbi 0x04, 5    ; Set Bit in I/O register 0x04, bit 5

Which:
1. Reads DDRB (address 0x24)
2. Sets bit 5
3. Writes back to DDRB

Total: 2 clock cycles = 125 nanoseconds
```

**C compiles to the exact same machine code as hand-written assembly.** The `DDRB` syntax is just a nicer way to write `*(volatile uint8_t *)0x24`.

## Programming the Chip: How Code Gets In

Your code needs to get from your computer into the chip's Flash memory. This happens via **ISP (In-System Programming)** over SPI.

### The Hardware Setup

```
Your Computer                    ATmega328P
    │                              │
    │ USB                          │
    ▼                              │
┌──────────────┐                   │
│   USBasp     │                   │
│  Programmer  │                   │
└──────┬───────┘                   │
       │                           │
       │ SPI (4 wires)             │
       │                           │
       ├─ MOSI ──────────────────► │ Pin 17 (data to chip)
       ├─ MISO ◄────────────────── │ Pin 18 (data from chip)
       ├─ SCK  ──────────────────► │ Pin 19 (clock)
       └─ RESET ─────────────────► │ Pin 1  (enter program mode)
```

### The Protocol

```
1. Pull RESET low
   └─ Chip enters programming mode (stops running your code)

2. Send magic bytes: 0xAC 0x53 0x00 0x00
   └─ "I want to program you"
   └─ Chip responds: 0x00 0x53 ...
   └─ "OK, ready"

3. For each byte of your program:
   └─ Send: 0x40 ADDR_HIGH ADDR_LOW DATA
   └─ Wait 4.5ms (Flash write time)

4. Release RESET
   └─ Chip runs your new code!
```

**The chip has a built-in SPI slave that writes to Flash.** No external programmer chip needed—just four wires and a protocol.

### Using avrdude

```bash
# Compile your code
avr-gcc -mmcu=atmega328p -DF_CPU=16000000UL -Os blink.c -o blink.elf

# Convert to Intel HEX format
avr-objcopy -O ihex -R .eeprom blink.elf blink.hex

# Program the chip
avrdude -c usbasp -p m328p -U flash:w:blink.hex:i
```

**That's it.** Your code is now burned into Flash and runs every time you power on.

## No OS: What Does This Mean?

### What You DON'T Have

```
❌ Memory protection     → You can write to ANY address
❌ Process scheduler     → Only YOUR code runs
❌ File system          → No fopen(), no files
❌ Standard I/O         → No printf() (unless you build it)
❌ Dynamic allocation   → malloc() is risky with 2KB RAM
❌ System calls         → No sleep(), no fork()
❌ Kernel               → YOU are the kernel
```

### What You DO Have

```
✓ Direct hardware control    → Write to register, hardware responds
✓ Predictable timing         → Know exactly when things happen
✓ Fast interrupt response    → < 1 microsecond
✓ All resources are yours    → 2KB RAM, 32KB Flash, all yours
✓ Deterministic execution    → No background processes stealing cycles
```

### The Mental Model

**On Linux:**
```
Your Program
     │
     ▼ system call
   Kernel
     │
     ▼ driver
  Hardware
```

You ask the kernel nicely. The kernel talks to hardware. You never touch hardware directly.

**On a Microcontroller:**
```
Your Program
     │
     ▼ direct write
  Hardware
```

You ARE the system. You talk to hardware directly. There's no one else.

## "Multitasking" Without an OS

**Problem**: You want to blink two LEDs at different rates. But there's no scheduler!

**Wrong approach** (blocks everything):
```c
while (1) {
    LED1_ON();
    delay_ms(500);   // Nothing else can happen!
    LED1_OFF();
    delay_ms(500);
}
```

**Right approach** (cooperative multitasking):
```c
uint32_t last_blink1 = 0;
uint32_t last_blink2 = 0;

while (1) {
    uint32_t now = millis();  // Read hardware timer

    // "Task 1": Blink LED1 every 500ms
    if (now - last_blink1 >= 500) {
        PORTB ^= (1 << PB5);
        last_blink1 = now;
    }

    // "Task 2": Blink LED2 every 200ms
    if (now - last_blink2 >= 200) {
        PORTB ^= (1 << PB4);
        last_blink2 = now;
    }

    // Loop runs thousands of times per second
    // Both LEDs blink at their own rates
}
```

**You're the scheduler now.** Check each task, do what's needed, move on.

## The Hardware: What You Need

### Minimal Circuit

```
                         ATmega328P
                     ┌────────────────┐
                     │                │
+5V ─────────────────┤ VCC            │
                     │                │
GND ─────────────────┤ GND            │
                     │                │
    ┌─[16MHz]─┐      │                │
    │         │      │                │
    ├─[22pF]──┼──────┤ XTAL1          │
    │         │      │                │
    └─[22pF]──┼──────┤ XTAL2          │
    │         │      │                │
   GND       GND     │                │
                     │                │
+5V ─[10kΩ]──┬───────┤ RESET          │
             │       │                │
         [Button]    │                │
             │       │                │
            GND      │                │
                     │           PB5  ├───[330Ω]───LED───GND
                     │                │
                     └────────────────┘
```

**Why the crystal?** Internal oscillator is ±10% accurate. Crystal is ±0.01%. You need precision for UART, SPI timing.

**Why the 10kΩ on RESET?** RESET is active-low. Pull-up keeps it HIGH (running). Button pulls it LOW (resets).

**Why 330Ω for LED?** LED forward voltage ≈ 2V. Supply = 5V. Current = (5-2)/330 ≈ 9mA. Safe for LED and MCU pin.

## From Microcontroller to Full Computer

```
Complexity Scale:

AVR (ATmega328P)
├── 8-bit CPU
├── 2KB RAM, 32KB Flash
├── No OS, ever
└── Your code IS the system

ARM Cortex-M (STM32, etc.)
├── 32-bit CPU
├── 64KB-512KB RAM
├── Usually no OS, sometimes FreeRTOS
└── More peripherals, same concept

ARM Cortex-A (Raspberry Pi)
├── 32/64-bit CPU
├── 1GB+ RAM
├── Usually runs Linux
└── OS handles hardware (mostly)

x86 (Desktop/Laptop)
├── 64-bit CPU
├── 8GB+ RAM
├── Always runs an OS
└── You never touch hardware directly
```

**The concepts are the same at every level:**
- Memory-mapped I/O
- Registers control hardware
- Interrupts signal events
- Timers count cycles

The microcontroller just strips away all the abstraction layers so you can see what's really happening.

---

**There's no magic in microcontrollers. Just:**
- A CPU that executes instructions from Flash
- RAM for variables and stack
- Memory-mapped registers that control hardware
- Your code running in an infinite loop

**Power on → Your code runs → Forever.**

Pure logic. No magic.
