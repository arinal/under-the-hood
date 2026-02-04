# CPU-Hardware Interface: How Software Controls the Physical World

How does code make an LED blink? How does your browser download a file? How does a game draw pixels on screen?

**Most people think**: "Software sends commands to hardware somehow."

**But what does that actually mean?**

Let me show you exactly how a CPU talks to the physical world. Spoiler: it's simpler than you think.

## The Big Question: How Does a CPU Control Anything?

Think about it. A CPU can only do two things with memory:
1. **Read** from an address
2. **Write** to an address

That's it. `MOV RAX, [address]` and `MOV [address], RAX`.

**So how does writing to a memory address turn on an LED? Or send a network packet? Or draw a pixel?**

Here's the key insight:

**Not all memory addresses point to RAM.**

Some addresses point to **hardware registers**. When you write to these addresses, you're not storing data—you're **controlling physical hardware**.

```
Address 0x00001000 → RAM                   (stores your data)
Address 0xFE200000 → GPIO controller       (controls physical pins!)
Address 0xFC000000 → GPU registers         (controls graphics card!)
Address 0xFE100000 → Network card          (sends packets!)
```

**The CPU doesn't know the difference.** It just writes to an address. The memory controller routes the write to the right place—RAM or hardware.

That's the entire secret. **Memory-mapped I/O**.

## Level 1: Direct Voltage Control (GPIO)

Let's start with the most direct form of hardware control: **GPIO (General Purpose Input/Output)**.

### What is GPIO, Really?

A GPIO pin is literally an electrical connection that you can:
- **Set HIGH** (3.3V or 5V)
- **Set LOW** (0V)
- **Read** (is it HIGH or LOW?)

```
CPU writes to GPIO register
           │
           ▼
    ┌──────────────┐
    │ GPIO         │
    │ Controller   │─────► Physical Pin ─────► LED ─────► Ground
    │              │       (3.3V or 0V)         │
    └──────────────┘                            ▼
                                              Light!
```

**When you set GPIO pin 12 HIGH**:
- Voltage on the physical pin goes to 3.3V
- Current flows through the LED
- Photons emit
- You see light

**When you set it LOW**:
- Voltage drops to 0V
- No current flows
- LED is dark

No magic. Just voltage.

### The GPIO Controller: Memory-Mapped Registers

The GPIO controller is just a piece of hardware that maps memory addresses to physical actions:

```
Memory Address     │ What Happens When You Write
───────────────────┼─────────────────────────────────────────
0xFE200000         │ Configure pin function (input/output)
0xFE20001C         │ Set pins HIGH (turns ON)
0xFE200028         │ Set pins LOW (turns OFF)
0xFE200034         │ Read pin levels
```

*(These are real addresses for Raspberry Pi 4. Other models use different base addresses: Pi 3 uses `0x3F200000`, Pi 1/Zero uses `0x20200000`.)*

**Look at that.** Four memory addresses. That's all you need to control 50+ GPIO pins.

### Let's Blink an LED

Here's what blinking an LED actually looks like:

**Step 1: Configure pin 12 as output**
```c
// This memory address controls pin function
volatile uint32_t *GPFSEL1 = (uint32_t *)0xFE200004;

// Each pin uses 3 bits. Pin 12 uses bits 6-8.
// Set bits 6-8 to 001 = Output mode
*GPFSEL1 &= ~(7 << 6);   // Clear bits
*GPFSEL1 |= (1 << 6);    // Set to output
```

**What just happened?**
- You wrote to memory address `0xFE200004`
- That address is mapped to GPIO controller hardware
- Hardware configured pin 12's transistor as an output driver

**Step 2: Turn LED ON**
```c
volatile uint32_t *GPSET0 = (uint32_t *)0xFE20001C;

*GPSET0 = (1 << 12);  // Set bit 12 = Set GPIO 12 HIGH
```

**Physical result:**
1. Hardware sets pin 12 to 3.3V
2. Current flows: Pin → LED → Resistor → Ground
3. LED illuminates

**Step 3: Turn LED OFF**
```c
volatile uint32_t *GPCLR0 = (uint32_t *)0xFE200028;

*GPCLR0 = (1 << 12);  // Set bit 12 = Clear GPIO 12 to LOW
```

**Physical result:**
1. Hardware sets pin 12 to 0V
2. No voltage difference, no current
3. LED turns off

### The Full Picture

When you write `*GPSET0 = (1 << 12)`:

```
Your Code                    Hardware
─────────                    ────────

*GPSET0 = (1 << 12)
        │
        ▼
CPU executes: MOV [0xFE20001C], 0x1000
        │
        ▼
Memory controller: "This address isn't RAM, it's I/O space"
        │
        ▼
Bus routes write to GPIO controller
        │
        ▼
GPIO controller decodes: "Set pin 12 HIGH"
        │
        ▼
Output transistor switches ON
        │
        ▼
Physical pin goes to 3.3V
        │
        ▼
Electrons flow through LED
        │
        ▼
LIGHT!
```

**From software instruction to photons: microseconds.**

No magic. Just electrons following the path your code defined.

## Level 2: Timed Protocols (I2C, SPI)

GPIO is great for simple on/off control. But what if you need to talk to a **smart device**—like a temperature sensor or an SD card?

You need to send **data**, not just voltage levels.

### The Problem

Your temperature sensor doesn't have 8 separate pins for 8 bits of data. It has **two wires**. How do you send a byte over two wires?

**Timing.**

```
Sending the byte 0b10110001 over one wire:

Voltage: ┌──┐  ┌──┐┌──┐  ┌──┐     ┌──┐
         │  │  │  ││  │  │  │     │  │
     ────┘  └──┘  └┘  └──┘  └─────┘  └────

         1  0  1  1  0  0  0  1

Each pulse represents one bit. Timing tells you when to read.
```

The receiver knows: "Every 10 microseconds, check the voltage. That's the next bit."

**That's serial communication.** Send bits one at a time, timed precisely.

### I2C: Two Wires, Many Devices

**I2C (Inter-Integrated Circuit)** uses just two wires:
- **SDA**: Data
- **SCL**: Clock (tells when to read data)

```
CPU ─────┬─── SDA ───┬─── Temperature Sensor (address 0x48)
         │           │
         └─── SCL ───┼─── EEPROM (address 0x50)
                     │
                     └─── Real-Time Clock (address 0x68)
```

**Multiple devices on the same two wires!** Each has an address, like houses on a street.

### How I2C Actually Works

**Reading temperature from sensor at address 0x48**:

```
1. START: Pull SDA low while SCL is high
   "Hey everyone, communication starting!"

2. Send address 0x48 + "write" bit:
   SCL: ─┐ ┌┐ ┌┐ ┌┐ ┌┐ ┌┐ ┌┐ ┌┐ ┌┐
        └─┘└─┘└─┘└─┘└─┘└─┘└─┘└─┘└─┘
   SDA:  1  0  0  1  0  0  0  0
         └───────────┘        └─ Write=0
              0x48

   "I want to talk to device 0x48, I'm going to write"

3. Device 0x48 responds: Pulls SDA low
   "I hear you!"

4. Send register address 0x00:
   "Read from your temperature register"

5. REPEATED START + address 0x48 + "read" bit
   "Now I want to read"

6. Sensor sends temperature data
   Sensor controls SDA, sends temperature byte

7. STOP: Release SDA while SCL is high
   "Communication complete"
```

**Every step is just carefully timed voltage changes.**

### Bit-Banging: The Hard Way

You can do I2C timing manually with GPIO:

```c
void i2c_write_bit(int bit) {
    // Set data line
    if (bit)
        gpio_set_high(SDA_PIN);
    else
        gpio_set_low(SDA_PIN);

    usleep(5);                    // Wait for data to settle
    gpio_set_high(SCL_PIN);       // Clock HIGH - slave reads now!
    usleep(5);                    // Hold clock high
    gpio_set_low(SCL_PIN);        // Clock LOW - prepare next bit
}

void i2c_write_byte(uint8_t byte) {
    for (int i = 7; i >= 0; i--) {
        i2c_write_bit((byte >> i) & 1);
    }
}
```

**This is called "bit-banging"**—manually controlling timing in software.

**Problem**: Linux isn't a real-time OS. If an interrupt fires during your `usleep(5)`, your timing is ruined. The sensor gets confused.

### Hardware I2C Controller: The Smart Way

Modern chips have dedicated **I2C controller hardware**:

```c
// I2C controller registers (memory-mapped, of course!)
volatile uint32_t *I2C_ADDR = (uint32_t *)0xFE804000;  // Slave address
volatile uint32_t *I2C_CTRL = (uint32_t *)0xFE804004;  // Control
volatile uint32_t *I2C_DATA = (uint32_t *)0xFE804008;  // Data FIFO

// Reading temperature - the easy way
*I2C_ADDR = 0x48;                // Set slave address
*I2C_CTRL = I2C_START | I2C_READ | 1;  // Start read, 1 byte

// Hardware handles ALL the timing automatically!

while (!(*I2C_CTRL & I2C_DONE)); // Wait for completion
uint8_t temp = *I2C_DATA;        // Read the result
```

**You just wrote to three memory addresses.** The hardware did all the microsecond-precise timing for you.

Same pattern as GPIO: **write to memory address → hardware does physical thing.**

## Level 3: Memory-Mapped Registers (PCI Devices)

Now let's talk about the big devices: **GPUs, network cards, NVMe SSDs**.

These are connected via **PCIe (PCI Express)** and expose large chunks of memory-mapped registers.

### Where Are My Devices?

```bash
$ sudo lspci -v
00:02.0 VGA compatible controller: Intel UHD Graphics
    Memory at fc000000 (64-bit) [size=16M]   ← GPU registers
    Memory at e0000000 (64-bit) [size=256M]  ← Framebuffer

02:00.0 Ethernet controller: Intel I211 Gigabit
    Memory at fe600000 (32-bit) [size=128K]  ← Network card registers
```

**See those memory addresses?** They're not RAM. When the CPU writes to these addresses, the memory controller routes the write through the **PCIe bus** to the actual hardware device.

- Write to `0xFC000000`? Goes through PCIe → GPU registers.
- Write to `0xFE600000`? Goes through PCIe → Network card.
- Write to `0xE0000000`? Goes through PCIe → GPU's VRAM (framebuffer).

### Drawing a Pixel: The Real Way

**Common belief**: "Drawing on screen is complicated, you need a graphics API."

**Reality**: At the lowest level, you just write to memory.

```c
// Map the GPU's framebuffer into our address space
int fd = open("/dev/mem", O_RDWR);
uint32_t *pixels = mmap(NULL, 1920 * 1080 * 4,
                         PROT_READ | PROT_WRITE, MAP_SHARED,
                         fd, 0xE0000000);  // Framebuffer address

// Draw a red pixel at (100, 100)
pixels[100 * 1920 + 100] = 0xFFFF0000;  // ARGB: fully opaque red

// That's it. The pixel is now on screen.
```

**What happened?**
1. You wrote `0xFFFF0000` to memory address `0xE0000000 + offset`
2. That address is the GPU's framebuffer
3. GPU's display controller scans the framebuffer 60 times per second
4. Monitor receives the signal
5. Red pixel glows

**You wrote to memory. A pixel appeared.** No magic, just memory-mapped hardware.

**Wait—is this GPU programming without Vulkan or OpenGL?**

Not quite. What we did is write directly to the **framebuffer**—the GPU's display controller just reads this memory and sends it to the monitor. The GPU itself didn't compute anything.

**Real GPU programming** is different. The GPU is itself a processor with thousands of cores. To actually use its compute power:

1. You upload **shader programs** (GPU instructions) to VRAM
2. You upload **vertex/texture data** to VRAM
3. You tell the GPU: "Execute this shader on this data"
4. GPU runs the shader across thousands of cores in parallel
5. Results end up in the framebuffer

That's what Vulkan and OpenGL do—they're APIs for uploading code and data to the GPU, then triggering execution. We'll explore this in a future chapter.

### Sending a Network Packet

Let's trace how a network packet actually gets sent. First, the driver sets up some data structures during initialization:

```c
// === SETUP (done once when driver loads) ===

// Memory-map the NIC's registers (from lspci: "Memory at fe600000")
volatile uint32_t *network_regs = mmap(..., 0xFE600000, ...);

// Register offsets (from Intel E1000 datasheet)
#define E1000_TDT    0x3818  // Transmit Descriptor Tail
#define RING_SIZE    256     // Number of descriptors

// Descriptor: tells NIC where to find packet data
struct tx_desc {
    uint64_t buffer_addr;  // Physical address of packet buffer
    uint16_t length;       // Packet length
    uint8_t  cmd;          // Commands (end-of-packet, etc.)
    uint8_t  status;       // Status (done, error, etc.)
    // ...
};

// Allocate descriptor ring in DMA-able memory
struct tx_desc *tx_ring = dma_alloc(...);      // Array of 256 descriptors
dma_addr_t tx_ring_phys = ...;                 // Physical address of ring

// Allocate packet buffers (where actual packet data goes)
void *tx_buffer[RING_SIZE];                    // Virtual addresses (what CPU uses)
dma_addr_t tx_buffer_phys[RING_SIZE];          // Physical addresses (what NIC uses)
for (int i = 0; i < RING_SIZE; i++) {
    tx_buffer[i] = dma_alloc(..., &tx_buffer_phys[i], ...);
}

// Tell NIC where the descriptor ring is
writel(tx_ring_phys, network_regs + E1000_TDBAL);  // Ring base address

int tail = 0;  // Next slot to use
```

Now sending a packet is simple:

```c
// === SENDING A PACKET ===

void send_packet(void *data, size_t len) {
    // 1. Copy packet to DMA buffer
    memcpy(tx_buffer[tail], data, len);

    // 2. Fill in descriptor
    tx_ring[tail].buffer_addr = tx_buffer_phys[tail];
    tx_ring[tail].length = len;
    tx_ring[tail].cmd = TX_CMD_END_OF_PACKET;

    // 3. Update tail pointer - THIS TRIGGERS THE SEND!
    tail = (tail + 1) % RING_SIZE;
    *(network_regs + E1000_TDT) = tail;

    // Hardware takes over from here
}
```

**When you write to `E1000_TDT`:**

```
Your write: *(network_regs + E1000_TDT) = tail
                │
                ▼
        PCIe bus routes write to network card
                │
                ▼
        Network card sees: "New packet to send!"
                │
                ▼
        DMA engine reads packet from RAM (without CPU!)
                │
                ▼
        PHY transmits on Ethernet wire
                │
                ▼
        Electrons travel through cable
                │
                ▼
        Router receives packet
```

**You wrote to a memory address. Electrons traveled through a cable.**

## Level 4: DMA - Letting Hardware Access RAM Directly

Notice something in the network card example? The network card **reads packet data directly from RAM**.

The CPU doesn't copy the data. The hardware does.

**This is DMA (Direct Memory Access).**

### The Problem DMA Solves

**Without DMA:**
```
CPU reads byte from RAM
CPU writes byte to network card
CPU reads next byte from RAM
CPU writes to network card
... repeat 1500 times for one packet
```

**The CPU is busy doing nothing but copying!**

**With DMA:**
```
CPU tells network card: "Read 1500 bytes from address 0x12345000"
CPU goes and does other work
... meanwhile ...
Network card reads directly from RAM
Network card sends packet
Network card interrupts CPU: "Done!"
```

**The CPU sets up the transfer, then walks away.**

### How DMA Works

```
┌────────────────────────────────────────────────────────────────────┐
│                           SYSTEM RAM                               │
│                                                                    │
│    ┌─────────────────────────────────┐                             │
│    │  DMA Buffer @ 0x12345000        │                             │
│    │  [packet data: 1500 bytes]      │                             │
│    └───────────────┬─────────────────┘                             │
│                    │                                               │
└────────────────────│───────────────────────────────────────────────┘
                     │
                     │  Memory Bus (DMA transfer - CPU not involved!)
                     │
                     ▼
┌────────────────────────────────────────────────────────────────────┐
│                         NETWORK CARD                               │
│                                                                    │
│    ┌─────────────────────────────────┐                             │
│    │  DMA Engine                     │                             │
│    │  "Read 1500 bytes from          │                             │
│    │   address 0x12345000"           │                             │
│    └───────────────┬─────────────────┘                             │
│                    │                                               │
│                    ▼                                               │
│    ┌─────────────────────────────────┐                             │
│    │  PHY (Physical Layer)           │────────► Ethernet Cable     │
│    └─────────────────────────────────┘                             │
│                                                                    │
└────────────────────────────────────────────────────────────────────┘
```

**The key**: The NIC's DMA engine directly reads from RAM. The CPU did the setup, but the actual data transfer happens on the memory bus without CPU involvement.

### Setting Up DMA

```c
// Allocate a buffer that hardware can access
dma_addr_t phys_addr;
void *buffer = dma_alloc_coherent(dev, 4096, &phys_addr, GFP_KERNEL);

// buffer = address CPU uses (virtual, like 0xFFFF8000DEADBEEF)
// phys_addr = address hardware uses (physical, like 0x12345000)

// Tell hardware where to DMA from
writel(phys_addr & 0xFFFFFFFF, regs + DMA_ADDR_LOW);
writel(phys_addr >> 32, regs + DMA_ADDR_HIGH);
writel(4096, regs + DMA_LENGTH);

// GO!
writel(DMA_START, regs + DMA_CTRL);

// CPU is now free. Hardware is doing the transfer.

// Later, hardware interrupts: "I'm done!"
```

**You wrote to four memory addresses.** Hardware moved 4096 bytes without CPU involvement.

## Level 5: Interrupts - Hardware Talks Back

So far, communication has been one-way: CPU tells hardware what to do. But how does hardware tell the CPU something?

**The problem:**

```c
// DMA transfer started...
writel(DMA_START, regs + DMA_CTRL);

// How do we know when it's done?

// Option 1: Polling (wasteful)
while (!(readl(regs + DMA_STATUS) & DMA_DONE)) {
    // CPU spins, doing nothing useful
    // Wasting millions of cycles
}

// Option 2: Interrupts (efficient)
// CPU does other work...
// Hardware signals when done!
```

### What is an Interrupt?

An interrupt is a **hardware signal** that makes the CPU stop what it's doing and handle something urgent.

```
CPU executing your code
       │
       │  ←─────────────── Hardware raises interrupt line
       │
       ▼
CPU hardware:
  1. Finish current instruction
  2. Save current state (registers, flags, PC)
  3. Look up handler in Interrupt Descriptor Table (IDT)
  4. Jump to interrupt handler (kernel code)
       │
       ▼
Interrupt handler runs:
  - Figure out which device interrupted
  - Handle the event (e.g., process received packet)
  - Acknowledge interrupt
       │
       ▼
Return from interrupt:
  - Restore saved state
  - Continue executing your code
```

**Your code doesn't even know it was interrupted.** The CPU saves everything, handles the interrupt, and resumes exactly where it left off.

### Interrupt Flow: Network Packet Arrives

```
1. Packet arrives at network card

2. NIC's DMA engine writes packet to RAM
   (CPU not involved)

3. NIC raises interrupt:
   ┌──────────────┐             ┌─────┐
   │ Network Card │───IRQ──────►│ CPU │
   └──────────────┘             └─────┘
                                   
                                   
4. CPU stops current task:      
   - Save registers to stack
   - Look up IRQ number in IDT
   - Jump to network driver's handler

5. Interrupt handler:
   - Read packet from DMA buffer
   - Pass to network stack
   - Acknowledge interrupt to NIC

6. CPU resumes previous task
```

### Hardware: Interrupt Controller

Multiple devices can interrupt the CPU. The **interrupt controller** manages them:

```
┌─────────────────┐
│   Network Card  │──IRQ 11──┐
└─────────────────┘          │
                             │    ┌─────────────────────┐
┌─────────────────┐          ├───►│ Interrupt           │     ┌─────┐
│   USB Controller│──IRQ 15──┤    │ Controller          │────►│ CPU │
└─────────────────┘          │    │ (APIC on modern x86)│     └─────┘
                             │    └─────────────────────┘
┌─────────────────┐          │
│   Timer         │──IRQ 0───┘
└─────────────────┘

The interrupt controller:
- Receives interrupt signals from devices
- Prioritizes if multiple arrive simultaneously
- Sends single interrupt signal to CPU
- Tells CPU which device needs attention
```

### Example: Keyboard Interrupt

```c
// You press a key...

1. Keyboard controller detects key press

2. Keyboard raises IRQ 1

3. CPU stops, jumps to keyboard handler

4. Handler reads scancode from keyboard port:
   unsigned char scancode = inb(0x60);  // Read from I/O port

5. Convert scancode to character, add to input buffer

6. Wake up any process waiting for keyboard input

7. Return from interrupt, resume previous code
```

**Every keystroke triggers an interrupt.** You don't notice because it takes microseconds.

### Interrupts + DMA: The Complete Picture

Now the DMA example makes sense:

```c
// 1. Set up DMA transfer
writel(phys_addr, regs + DMA_ADDR);
writel(4096, regs + DMA_LENGTH);
writel(DMA_START | DMA_INTERRUPT_ON_COMPLETE, regs + DMA_CTRL);

// 2. CPU is free! Do other work...
do_other_stuff();

// 3. Meanwhile, hardware does the transfer...

// 4. Transfer completes → Hardware raises interrupt

// 5. Interrupt handler runs:
void dma_interrupt_handler(int irq) {
    // Check status
    status = readl(regs + DMA_STATUS);
    if (status & DMA_DONE) {
        // Transfer complete!
        wake_up(&dma_wait_queue);  // Wake up waiting process
    }
    // Acknowledge interrupt
    writel(DMA_ACK, regs + DMA_STATUS);
}

// 6. Process wakes up, continues with transferred data
```

**The CPU only gets involved when there's actual work to do.** No polling. No wasted cycles.

### Why Interrupts Matter

Without interrupts:
```
CPU: "Is there data?" → NIC: "No"
CPU: "Is there data?" → NIC: "No"
CPU: "Is there data?" → NIC: "No"
... millions of times ...
CPU: "Is there data?" → NIC: "Yes!"
```

With interrupts:
```
CPU: *doing useful work*
NIC: *receives packet* "Hey CPU!"
CPU: *handles packet* *resumes work*
```

**Interrupts are how hardware initiates communication with the CPU.**

## The Progression: Simple to Complex

```
Level 1: GPIO
├── You control: Individual voltage levels
├── CPU does: Everything
├── Speed: Microseconds per operation
└── Example: Blinking an LED

Level 2: Serial Protocols (I2C, SPI)
├── You control: Bytes via timing
├── CPU does: Timing (or hardware controller)
├── Speed: kHz to MHz
└── Example: Reading temperature sensor

Level 3: Memory-Mapped Registers
├── You control: Complex hardware via registers
├── CPU does: Register writes, hardware does the work
├── Speed: PCIe is fast (GB/s)
└── Example: Sending network packets, drawing graphics

Level 4: DMA
├── You control: Setup, then nothing
├── CPU does: Initial setup only
├── Speed: Limited only by RAM bandwidth
└── Example: High-throughput data transfers
```

**As we go up, we trade direct control for efficiency.**

GPIO: Total control, CPU does everything.
DMA: Minimal control, hardware does everything.

## The Unifying Truth

Whether you're:
- Blinking an LED
- Reading a temperature sensor
- Drawing pixels on screen
- Sending network packets
- Transferring gigabytes of data

**You're always writing to memory addresses.**

```c
// All of these are the same CPU operation:
*ram_address = 0x42;           // Regular memory
*gpio_register = 0x42;         // GPIO pin
*i2c_register = 0x42;          // I2C controller
*gpu_framebuffer = 0x42;       // Pixel on screen
*network_register = 0x42;      // Network card
*dma_register = 0x42;          // DMA controller
```

The CPU doesn't know where the address points. The memory system routes it.

**Write to RAM?** Data gets stored.
**Write to GPIO?** Voltage changes.
**Write to network card?** Packet gets sent.

Same instruction. Different destination. Different physical effect.

---

**There's no magic in hardware control. Just:**
- Memory addresses that map to hardware registers
- Hardware that responds to reads and writes
- Precise timing (handled by hardware controllers)
- DMA for bulk transfers

**Your code writes to addresses. The physical world responds.**

Pure logic. No magic.
