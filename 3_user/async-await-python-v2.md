# Async/Await Essentials: How It Actually Works

## The Question

```python
import asyncio

async def fetch():
    await asyncio.sleep(1)     # Wait 1 second
    data = await read_socket()  # Wait for network
    return data

asyncio.run(fetch())
```

**How does one thread wait for multiple things without blocking?**

## The Answer

The thread **does block**, but only in ONE place: `epoll_wait()`.

All the waiting happens there:
- Timers (sleep)
- Network I/O
- File I/O
- Everything

The trick is **three mechanisms working together:**

1. **State Machines** - Functions that can pause and resume
2. **epoll** - Kernel watches many I/O operations at once
3. **Event Loop** - Coordinates everything

Let's understand each piece.

---

## 1. State Machines: Pausable Functions

### The Problem

Normal functions can't pause:

```python
def fetch(user_id):
    print(f"Fetching {user_id}")
    time.sleep(1)              # Blocks thread
    print("Done")
    return f"User {user_id}"

fetch(42)  # Runs start to finish, no way to pause
```

**Issue:** The thread is stuck during `sleep()`. Can't do anything else.

### The Solution

`async` functions compile to **state machines**:

```python
async def fetch(user_id):
    print(f"Fetching {user_id}")
    await asyncio.sleep(1)      # ← Checkpoint
    print("Done")
    return f"User {user_id}"
```

**Becomes (conceptually):**

```python
class FetchStateMachine:
    def __init__(self, user_id):
        self.state = 0
        self.user_id = user_id  # Parameters saved

    def send(self, value):
        if self.state == 0:
            print(f"Fetching {self.user_id}")
            self.state = 1               # Move to next state
            return asyncio.sleep(1)      # Return control to event loop
                                         # The function doesn't "suspend" or "pause"
                                         # It simply RETURNS, giving control back

        elif self.state == 1:
            # Next time send() is called, we resume from here
            print("Done")
            raise StopIteration(f"User {self.user_id}")  # Done
```

**Key points:**
- Each `await` is a **checkpoint** where the function returns control
- State machine saves all variables (parameters, locals)
- `send()` is called to advance to the next checkpoint
- **await = change state + return**. Next time `send()` is called, execution resumes from the new state
- `StopIteration` exception = function returned

**Note:** This state machine object is what's called a **coroutine**. When you call `fetch(42)` without `await`, you get back this coroutine object - the state machine itself. Nothing has executed yet! You need to call `send()` on it to actually run the code.

---

## 2. epoll: Efficient I/O Watching

### The Problem

How to wait for multiple sockets without checking each one repeatedly?

**Blocking is bad:**

```python
while True:
    data1 = socket1.recv()  # I/O is blocking
    process(data1)
    data2 = socket2.recv()  # Never reached if socket1 waiting
    process(data2)
```

**Problem:** Stuck on socket1 even if socket2 has data. Can't handle multiple connections efficiently. The problem is we're always blocking.

**Non-blocking is also bad:**

```python
# Make sockets non-blocking
socket1.setblocking(False)
socket2.setblocking(False)

while True:
    for sock in [socket1, socket2]:
        try:
            data = sock.recv(1024)  # I/O no longer blocks, but...
            if data: process(data)  # but most of the time, no data
        except BlockingIOError:
            pass  # No data yet, immediately try next socket
```

**Problem:** Loop runs millions of times per second burning CPU at 100% checking for data that isn't there. Your laptop fans agree this is a bad idea.

The problem is we never block. Imagine a solution where we block when nothing is ready, but instantly wake up when something is ready.

Enter: `epoll`.

### The Solution

**Best of both worlds: Blocking and Non-blocking at the right time**

```python
epoll = select.epoll()
epoll.register(socket1.fileno(), select.EPOLLIN)
epoll.register(socket2.fileno(), select.EPOLLIN)

while True:
    events = epoll.poll()  # Blocks, since nothing ready yet
    for fd, event in events:
        data = sockets[fd].recv(1024) # Non blocking I/O, since data is ready
        process(data)
```

**Key insight:** `epoll.poll()` only returns ready file descriptors. When **any** of the registered file descriptors becomes ready, the blocking thread is immediately resumed. Efficient O(1) operation.

**How it works:**

```
User space:              Kernel:
epoll.register(fd=3)     Interest list: [fd=3, fd=5]
epoll.register(fd=5)     Ready list: []
epoll.poll() ───────────▶ Block thread, watch FDs
                         │
                         │ [Network packet arrives for fd=3]
                         │
                         ├─▶ Move fd=3 to ready list
                         └─▶ Wake thread immediately

◀──── Returns: [(3, READ)]
```

**Note:** Python uses different mechanisms per OS:
- Linux: `epoll`
- macOS: `kqueue`
- Windows: IOCP

But the concept is the same: efficient I/O multiplexing.

---

## 3. Event Loop: The Coordinator

The event loop is the runtime that ties everything together.

### Overview: What the Event Loop Contains

1. **Ready queue** (`ready`) - Callbacks ready to run right now
2. **Scheduled queue** (`scheduled`) - Callbacks scheduled for the future (timers)
3. **epoll** (`selector`) - Watches file descriptors for I/O readiness
4. **A loop** - Runs continuously, coordinating all the above

**Obviously, this is why it's called "event loop"!** It loops, handling events (I/O ready, timers expired, callbacks ready).

Let's see how it works by following the execution flow.

---

### Step 1: Bootstrap with asyncio.run()

```python
# Note, main is an async function.
# Calling it without `await` returns a coroutine object
asyncio.run(main())

async def main():
    ...
```

**What happens:**

```python
def run(coro):  # ← coro(utine) is the main() return value from above!
    # 1. Create event loop
    loop = EventLoop()

    # 2. Wrap coroutine in Task
    task = Task(coro, loop) 

    # 3. Bootstrap: Add first callback
    loop.ready.append(task.step)  # ← ready queue is [task.step]

    # 4. Run the loop
    loop.run_forever()

    # 5. Return result
    return task.result()
```

**Important distinction: Task vs Coroutine**

- **Coroutine** = The state machine object with a `.send()` method
  - Created by calling an `async def` function: `coro = fetch()`
  - Has states (0, 1, 2...) and local variables
  - Advances via `coro.send(value)` which returns the next awaitable (a Future or another coroutine) or raises `StopIteration`

- **Task** = A wrapper around a coroutine that integrates with the event loop
  - Created by `Task(coro, loop)`
  - Has a `step()` method that calls `coro.send()` and handles the result
  - Registers callbacks on Futures to reschedule itself when I/O completes
  - Stores the final result when the coroutine completes

**Why both?** The coroutine doesn't know about the event loop. The Task bridges the gap - it advances the coroutine and coordinates with the event loop's ready queue and Future callbacks.

---

### Step 2: The Main Loop

```python
class EventLoop:
    def __init__(self):
        self.ready = deque()      # Callbacks ready to run
        self.scheduled = []       # Timers (min-heap)
        self.selector = epoll()   # I/O watcher
        self.fd_callbacks = {}    # fd -> callback mapping

    def add_reader(self, fd, callback):
        """Register callback for when fd is readable"""
        self.selector.register(fd, READ)
        self.fd_callbacks[fd] = callback

    def run_forever(self):
        while not self.stopping:
            # 1. Run all ready callbacks
            while self.ready:  # While queue is NOT empty
                               # Why while? Callbacks might add more callbacks!
                               # We keep processing until truly empty
                callback = self.ready.popleft()  # Get and remove from queue
                callback()  # Call it! (e.g., task.step())
                            # This advances the state machine

            # 2. Move expired timers to ready queue
            due_tasks = self.get_due_timers()
            for callback in due_tasks:
                self.ready.append(callback)

            # 3. Calculate timeout (time between now and next sleeper awake)
            if self.scheduled:
                timeout = self.scheduled[0].when - now
            else:
                timeout = None

            # 4. BLOCK on epoll
            events = self.selector.poll(timeout)

            # 5. Process I/O events
            for fd, event in events:
                callback = self.fd_callbacks[fd]
                self.ready.append(callback)

            # Loop back...
```

**Key insight:** The loop alternates between:
1. Running ready callbacks (advancing state machines)
2. Blocking in `epoll_wait()` until something is ready

---

### Step 3: Connecting I/O to the Event Loop

When you do I/O operations like `await reader.read()`, the following happens:

**1. Register with epoll + Create a Future**

```python
def read(self):
    # Create a Future (placeholder for result)
    # When `future.set_result(5)` is called, its callback is also called
    # Now, the callback is None result is also None
    future = Future()

    # Register fd with epoll + register callback
    # Use lambda to capture the future
    loop.add_reader(
        self.sock.fileno(),                    # Watch this fd
        lambda: self.on_readable(future)       # When ready, call this callback
    )
    # NO I/O YET! Just told epoll to watch this fd

    # Return the Future (caller will await it)
    return future
```

**2. When I/O is ready**

```python
def on_readable(self, future):
    # THIS callback fires when epoll detects fd is readable
    data = self.sock.recv(1024) # I/O HAPPENS HERE!
                                # Non-blocking because data is ready
    future.set_result(data)     # Mark Future as complete
```

**3. Future completion triggers task resumption**

When `future.set_result(data)` is called, it needs to resume the coroutine. But how?

When the Task first encountered the Future, it registered a callback:

```python
class Task:
    def step(self):
        try:
            # Advance coroutine
            future = self.coro.send(None)

            # Did we get a Future back?
            if isinstance(future, Future):
                # Register callback: when Future completes, put task.step back on ready queue
                future.add_done_callback(
                    lambda: loop.call_soon(self.step)
                )

        except StopIteration as e:
            # Coroutine finished!
            self.result = e.value
            self.done = True
```

### Step 4: How Timers Work (asyncio.sleep)

Timers work differently - they don't use epoll's file descriptor watching, but they use epoll's **timeout parameter**:

```python
def sleep(delay):
    # 1. Create Future
    future = Future()

    # 2. Schedule timer (add to scheduled heap, NOT epoll!)
    loop = asyncio.get_event_loop()
    loop.call_later(
        delay,                      # 1 second from now
        lambda: future.set_result(None)  # Complete Future with None
    )

    # 3. Return Future (caller will await it)
    return future

# Inside call_later():
def call_later(self, delay, callback):
    when = time() + delay
    timer = Timer(when, callback)
    heappush(self.scheduled, timer)  # Add to min-heap, sorted by time
```

**The event loop handles timers:**

```python
def run_forever(self):
    while not self.stopping:
        # 1. Run ready callbacks...

        # 2. Check for expired timers
        now = time()
        while self.scheduled and self.scheduled[0].when <= now:
            timer = heappop(self.scheduled)
            self.ready.append(timer.callback)  # Move to ready queue

        # 3. Calculate timeout for epoll
        if self.scheduled:
            timeout = self.scheduled[0].when - now  # Time until next timer
        else:
            timeout = None  # No timers, block indefinitely

        # 4. epoll_wait() with timeout
        events = self.selector.poll(timeout)  # ← Wakes on I/O OR timeout!

        # 5. Process I/O events...
```

**Key difference:**

```
I/O (await read()):
  - Creates Future
  - Registers fd with epoll
  - epoll_wait() wakes when fd ready
  - Uses epoll's file descriptor watching

Timer (await sleep()):
  - Creates Future
  - Adds timer to scheduled heap
  - epoll_wait() wakes when timeout expires
  - Uses epoll's timeout parameter (no fd registration!)
```

---

## Complete Example Trace

Now that you understand how all the pieces work together, let's trace through a complete example.

### The Code

```python
async def fetch():
    print("Start")
    await asyncio.sleep(1)
    print("After sleep")
    data = await reader.read(1024)
    print(f"Got {len(data)} bytes")
    return data

asyncio.run(fetch())
```

### Detailed Trace with State Diagram

```mermaid
sequenceDiagram
    participant User
    participant EventLoop as Event Loop
    participant Task
    participant Coro as State Machine
    participant Epoll
    participant Timer as Scheduled Queue
    participant Ready as Ready Queue

    Note over User,Ready: Phase 1 Bootstrap
    User->>EventLoop: run fetch
    EventLoop->>Task: Create Task
    EventLoop->>Ready: append method
    Ready-->>Ready: task step ready

    Note over User,Ready: Phase 2 - First Execution
    EventLoop->>Ready: popleft method
    Ready-->>Ready: empty
    EventLoop->>Task: call step
    Task->>Coro: call send
    Note over Coro: state 0 print Start
    Note over Coro: await sleep
    Note over Coro: change to state 1
    Coro-->>Task: return Future
    Task->>Task: register callback
    Note over Timer: Timer scheduled for 1s
    Timer-->>Timer: timer added to heap

    Note over EventLoop: Ready queue empty
    EventLoop->>Timer: Check next timer

    Note over User,Ready: Phase 3 - Timer Expires
    Note over Epoll: Timer expired
    Epoll-->>EventLoop: empty list
    EventLoop->>Timer: Check timers EXPIRED
    Timer->>Timer: complete future
    Note over Task: Callback triggered
    Task->>Ready: schedule step
    Ready-->>Ready: task step ready

    Note over User,Ready: Phase 4 - Resume and Start I/O
    EventLoop->>Ready: popleft method
    Ready-->>Ready: empty
    EventLoop->>Task: call step
    Task->>Coro: call send
    Note over Coro: state 1 print After sleep
    Note over Coro: await read
    Note over Coro: change to state 2
    Coro-->>Task: return Future
    Task->>Task: register callback
    Task->>Epoll: register fd 3
    Note over Epoll: Watching fd 3

    Note over EventLoop: Ready queue empty
    EventLoop->>Epoll: poll with no timeout
    Note over Epoll: Thread BLOCKS

    Note over User,Ready: Phase 5 - I/O Ready
    Note over Epoll: Packet arrives on fd 3
    Note over Epoll: fd 3 is ready
    Epoll-->>EventLoop: fd 3 READ event
    EventLoop->>EventLoop: call callback
    Note over EventLoop: recv data
    EventLoop->>EventLoop: complete future
    Note over Task: Callback triggered
    Task->>Ready: schedule step
    Ready-->>Ready: task step ready

    Note over User,Ready: Phase 6 - Resume and Complete
    EventLoop->>Ready: popleft method
    Ready-->>Ready: empty
    EventLoop->>Task: call step
    Task->>Coro: send data
    Note over Coro: state 2 save data
    Note over Coro: print result
    Note over Coro: raise StopIteration
    Coro-->>Task: return data
    Task->>Task: mark complete
    Task-->>EventLoop: done
    EventLoop-->>User: return data
```

### Key State Transitions

**State Machine States:**
- State 0: Before first await (sleep)
- State 1: After sleep, before second await (read)
- State 2: After read, function complete

**Ready Queue States:**
```
Initial:    [task.step]
After run:  []          ← Empty, blocks on epoll
Timer:      [task.step] ← Callback added when timer expires
After run:  []          ← Empty again, blocks on epoll
I/O ready:  [task.step] ← Callback added when I/O ready
After run:  []          ← Task complete
```

**Epoll Registration:**
```
Initial:    {}
After sleep: {}          ← Sleep doesn't register fd
After I/O:   {fd=3: on_readable} ← Read registers fd
```

**Scheduled Queue:**
```
Initial:    []
After sleep: [(T+1.0, callback)] ← Timer added
After timer: []                  ← Timer removed (expired)
```

---

## Deep Dive: Coroutines vs Futures

Now that you understand how all the pieces work together, let's demystify `async` and `await` by showing what they really are: syntactic sugar for state machines and Futures.

**Q: Does an `async` function return a Future?**

**A: No!** An `async` function returns a **coroutine object** (the state machine).

```python
async def fetch(user_id):
    await asyncio.sleep(1)
    return f"User {user_id}"

# When you CALL it:
coro = fetch(42)  # ← This is a COROUTINE, not a Future!
                  # It's the state machine object
                  # Nothing has executed yet!

print(type(coro))  # <class 'coroutine'>
```

**Q: Then where do Futures come from?**

**A: Futures are returned BY the `.send()` method when the coroutine hits a checkpoint:**

```python
async def fetch(user_id):
    # When state machine executes...
    result = await asyncio.sleep(1)  # ← asyncio.sleep(1) returns a Future!
    return f"User {user_id}"

# What actually happens:
coro = fetch(42)            # Get coroutine (state machine)
future = coro.send(None)    # ← Advance coroutine until first checkpoint
                            # Inside: asyncio.sleep(1) creates a Future
                            # The await expression causes .send() to RETURN that Future
print(type(future))         # <class 'Future'>
```

**Key insight:** When a coroutine hits `await`, the `.send()` method returns whatever is being awaited (a Future in this case).

**Q: What does `await` do?**

**A: `await` is syntactic sugar for "change state, return this awaitable":**

There are two cases:

**Case 1: Awaiting asyncio.sleep()**

First, let's see what `asyncio.sleep()` actually is:

```python
# asyncio.sleep() source (simplified):
async def sleep(delay):
    future = Future()
    loop.call_later(delay, future.set_result, None)  # Add to scheduled queue!
    return await future

# Generated state machine for sleep():
class SleepStateMachine:
    def send(self, value):
        if self.state == 0:
            future = Future()              # Create Future
            loop.call_later(1, future.set_result, None)  # Add to scheduled queue!
            self.state = 1
            return future                  # Return Future!

        elif self.state == 1:
            # When timer expires, future completes, resumes here
            result = value  # value = None (from future.set_result(None))
            raise StopIteration(result)
```

So `asyncio.sleep(1)` is an async function. When you call it, you get a coroutine (SleepStateMachine instance). When you advance that coroutine with `.send(None)`, it creates a Future and returns it in state 0.

Now let's see how it's used:

```python
# This code:
async def fetch():
    result = await asyncio.sleep(1)
    return result

# Generated state machine for fetch():
class FetchStateMachine:
    def send(self, value):
        if self.state == 0:
            # await asyncio.sleep(1) does two things:
            # 1. Call asyncio.sleep(1) → creates coroutine
            sleep_coro = asyncio.sleep(1)
            # 2. Advance it once to get the Future
            future = sleep_coro.send(None)  # Returns Future from sleep's state 0
            self.state = 1
            return future  # ← Return Future! Give control back to event loop

        elif self.state == 1:
            # value contains the result from the Future
            result = value  # This is what await gives you
            raise StopIteration(result)
```

**Key insight:** When you `await asyncio.sleep(1)`:
1. Python calls `asyncio.sleep(1)` → creates SleepStateMachine instance (coroutine)
2. Python immediately advances that coroutine with `.send(None)` → returns Future
3. Your state machine returns that Future to the event loop
4. The sleep coroutine is done (it only has one checkpoint), so it's not tracked further

**Case 2: Awaiting another async function (returns coroutine, not Future)**

```python
# This code:
async def other_operation():
    await asyncio.sleep(1)
    return 42

async def fetch():
    result = await other_operation()  # This returns a COROUTINE!
    return result

# Python compiles this into TWO state machines:

# State machine for other_operation()
class OtherOperationStateMachine:
    def __init__(self):
        self.state = 0

    def send(self, value):
        if self.state == 0:
            # First call: hit the await asyncio.sleep(1)
            future = asyncio.sleep(1)  # Get the Future
            self.state = 1             # Save position
            return future              # Return Future, give control back

        elif self.state == 1:
            # Second call: resume after sleep completes
            # value = None (sleep doesn't return anything meaningful)
            result = 42
            raise StopIteration(result)  # Signal completion with return value

# State machine for fetch()
class FetchStateMachine:
    def __init__(self):
        self.state = 0
        self.nested_coro = None  # Track the nested coroutine

    def send(self, value):
        if self.state == 0:
            # First call: hit the await other_operation()
            self.nested_coro = other_operation()  # ← JUST CREATES the state machine!
                                                  # Calling async function creates coroutine
                                                  # NOTHING has executed yet!
                                                  # No send() called yet!
            self.state = 1                        # Save position
            return self.nested_coro               # Return coroutine, give control to event loop

        elif self.state == 1:
            # Second call: resume after nested coroutine completes
            result = value  # value = 42 (from nested coroutine's StopIteration)
            raise StopIteration(result)  # Signal completion

# How the event loop executes this:

# 1. Start fetch()
coro_fetch = fetch()  # ← JUST creates FetchStateMachine instance
                      # Nothing has executed yet!

# 2. Advance fetch() until it hits a checkpoint
awaitable = coro_fetch.send(None)  # ← THIS calls FetchStateMachine.send(None)
                                    # Which executes state 0:
                                    #   - Calls other_operation() (creates coroutine)
                                    #   - Returns that coroutine
print(type(awaitable))  # <class 'coroutine'>
                        # It's the OtherOperationStateMachine instance!

# 3. Event loop sees it's a coroutine, so advance it too
future = awaitable.send(None)  # ← NOW we get Future (from sleep inside)
print(type(future))  # <class 'Future'>

# 4. Event loop registers callback on Future
# (When I/O completes, wake up the coroutine)

# 5. When Future completes (1 second later):
try:
    awaitable.send(None)  # ← Resume nested coroutine
except StopIteration as e:
    nested_result = e.value  # nested_result = 42

# 6. Now resume the outer coroutine with the result
try:
    coro_fetch.send(nested_result)  # ← Resume fetch() with 42
except StopIteration as e:
    final_result = e.value  # final_result = 42
```

**Key insight:** When you `await` another async function:
1. The outer state machine **changes state** and returns the **nested coroutine**
2. The event loop **advances the nested coroutine** until it yields a Future
3. When the Future completes, the event loop **resumes the nested coroutine**
4. When the nested coroutine finishes (raises StopIteration), the event loop **resumes the outer coroutine** with the result

This is how async functions can call other async functions - it's state machines all the way down, until you hit something that returns an actual Future (like `asyncio.sleep()` or I/O operations).

**Important:** `await` can work with:
- **Futures** (returned by functions like `asyncio.sleep()`)
- **Coroutines** (returned by `async def` functions)
- Both are "awaitable" objects

**Visual: The complete chain**

```
Your code:
    coro = fetch(42)
    ↓
    Returns: Coroutine object (state machine)

Event loop:
    future = coro.send(None)
    ↓
    State machine executes until `await`
    ↓
    Hits: await asyncio.sleep(1)
    ↓
    asyncio.sleep(1) creates and returns a Future
    ↓
    State machine returns that Future
    ↓
    Returns: Future object

Event loop:
    Registers callback on Future
    When Future completes:
    ↓
    result = coro.send(data)
    ↓
    State machine resumes with data
    ↓
    Continues execution...
```

**Key takeaway:**
- **Calling `async def foo()`** → Returns a **coroutine** (state machine)
- **Advancing the coroutine** → May return a **Future** (at `await` points)
- **`await x`** → Changes state, returns x; next call to `send()` resumes from the new state

---

## Common Misconceptions

### Misconception 1: "await means spawn a thread"

**Wrong.**

```python
await asyncio.sleep(1)  # Does NOT create a thread
```

It creates a state machine checkpoint. Everything runs on one thread.

### Misconception 2: "async makes code parallel"

**Wrong.**

```python
# These run SEQUENTIALLY (one after another)
await task1()  # Finishes completely
await task2()  # Then starts

# To run concurrently, use gather:
await asyncio.gather(task1(), task2())
# But still on ONE thread!
```

Async is **concurrency** (many tasks progressing), not **parallelism** (many tasks running simultaneously).

### Misconception 3: "await sleeps the thread"

**Wrong.**

```python
await asyncio.sleep(1)
```

- The **state machine** pauses (checkpoint reached, returns control)
- The **thread** continues running other tasks
- When timer expires, the state machine resumes

### Misconception 4: "epoll is used for timers"

**Half wrong.**

- `asyncio.sleep()` does NOT register an fd with epoll
- It adds a timer to a min-heap
- The event loop calculates: "next timer expires in 0.5 seconds"
- Calls `epoll_wait(timeout=0.5)` ← epoll timeout used for timer!
- epoll wakes up for EITHER I/O ready OR timeout

### Misconception 5: "Just using async/await makes my I/O non-blocking"

**Wrong. This is a critical mistake!**

```python
# You write a custom I/O library:
class MySocket:
    def read(self):
        return self.sock.recv(1024)  # Blocking call!

# Then use it with async:
async def fetch():
    sock = MySocket()
    data = sock.read()  # ← BLOCKS THE ENTIRE THREAD!
    return data
```

**Problem:** Just putting blocking I/O inside an `async` function doesn't make it non-blocking. The thread still blocks on `recv()`.

**Why it doesn't work:**

```
Your code:
    async def fetch():
        data = sock.read()  # ← Blocking recv()
              ↓
    Thread BLOCKS here!
    - No epoll registration
    - No Future created
    - No checkpoint
    - Event loop CAN'T run other tasks
```

**To make it work with asyncio, you MUST:**

**Option 1: Integrate with the event loop**

```python
class AsyncSocket:
    async def read(self):
        loop = asyncio.get_event_loop()
        future = loop.create_future()

        # Register with epoll!
        loop.add_reader(
            self.sock.fileno(),
            self.on_readable, future
        )

        # Return control (checkpoint)
        return await future

    def on_readable(self, future):
        data = self.sock.recv(1024)  # Now non-blocking
        future.set_result(data)
```

**Option 2: Use thread pool for blocking I/O**

```python
async def fetch():
    loop = asyncio.get_event_loop()

    # Run blocking I/O in thread pool
    data = await loop.run_in_executor(
        None,  # Use default ThreadPoolExecutor
        blocking_socket.read  # This blocks, but in another thread
    )
    return data
```

**The key insight:**

```
Just using async/await:
┌─────────────────────────────┐
│ async def fetch():          │
│   data = blocking_read()    │ ← Still blocks!
└─────────────────────────────┘

Properly integrated:
┌─────────────────────────────┐
│ async def fetch():          │
│   future = create_future()  │
│   register_with_epoll()     │ ← Non-blocking!
│   return await future       │
└─────────────────────────────┘
```

**Bottom line:** If you create your own I/O library without registering with epoll (or using thread pools), it **will not work properly** with asyncio. Your I/O operations will block the entire event loop, defeating the purpose of async.

You need to either:
1. **Integrate with asyncio's event loop** - Register file descriptors, create Futures, use callbacks
2. **Use thread/process pools** - Run blocking operations in separate threads
3. **Use existing async libraries** - Like `aiohttp`, `aiofiles`, which already integrate properly

---

## Appendix: Alternative I/O Mechanisms

### What We've Covered: epoll/kqueue/IOCP

This document focuses on `epoll` (Linux), but Python automatically uses the best mechanism for your OS:

```python
# Python's selectors module picks the best one:
import selectors
selector = selectors.DefaultSelector()

# On Linux → EpollSelector
# On macOS → KqueueSelector
# On Windows → SelectSelector (wraps IOCP via proactor)
```

All three (`epoll`, `kqueue`, `IOCP`) solve the same problem: **efficiently watch many file descriptors** with O(1) performance.

### What About io_uring?

**io_uring** is a modern Linux I/O interface (kernel 5.1+) that's **much faster than epoll**:

```
Feature comparison:

epoll:
✓ Watches sockets/files for readiness
✓ O(1) performance
✗ Still requires separate read/write syscalls
✗ Can't truly do async file I/O

io_uring:
✓ Watches sockets/files for readiness
✓ O(1) performance
✓ Can batch multiple operations
✓ Zero-copy I/O
✓ True async file I/O (not just sockets!)
✓ 2-10x faster than epoll in benchmarks
```

**Why doesn't Python use it?**

1. **Too new** - Requires kernel 5.1+ (2019), not available on older systems
2. **API still evolving** - Kernel interface changes between versions
3. **Complex integration** - Would require rewriting asyncio's internals
4. **Good enough** - epoll is fast enough for 99% of Python applications

**Can you use it?**

Yes, via third-party libraries:
- `uvloop` - Fast alternative event loop (uses `libuv`, which can use io_uring)
- `liburing-python` - Direct io_uring bindings
- `trio` - Async framework with experimental io_uring support

Example:
```python
import asyncio
import uvloop

# Use uvloop instead of default asyncio
asyncio.set_event_loop_policy(uvloop.EventLoopPolicy())

# Your async code runs faster now
await your_async_function()
```

### Other Mechanisms

**AIO (POSIX Asynchronous I/O):**
- Limited to file operations
- Not used by Python's asyncio
- Poor cross-platform support

**libuv:**
- Cross-platform async I/O library (used by Node.js)
- Abstracts over epoll/kqueue/IOCP
- Available in Python via `uvloop`

### Performance Comparison

Handling 10,000 concurrent connections:

```
select():    ~10ms per poll    O(n) - checks every socket
poll():      ~8ms per poll     O(n) - checks every socket
epoll:       ~0.1ms per poll   O(1) - kernel tracks ready sockets
io_uring:    ~0.05ms per poll  O(1) - + zero-copy + batching
```

For most Python applications, **epoll/kqueue is plenty fast**. Only consider alternatives if you're building high-performance servers handling 100k+ connections.

---

## Summary

**Three pieces:**

1. **State Machines (Compiler)**
   - `async def` → pausable function
   - `await` → checkpoint (change state + return control)
   - Variables saved across checkpoints

2. **epoll (Kernel)**
   - Efficiently watches many file descriptors
   - O(1) performance
   - Thread sleeps until something ready

3. **Event Loop (Runtime)**
   - Coordinates state machines
   - Collects Futures from awaits
   - Registers with epoll
   - Advances state machines when ready

**One thread, thousands of concurrent operations, minimal CPU usage.**

**Only logic. No magic.**
