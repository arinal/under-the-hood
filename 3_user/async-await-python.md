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
    await asyncio.sleep(1)      # ← Suspension point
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
            self.state = 1
            return asyncio.sleep(1)  # Doesn't block, just return
                                     # Return where? Since it's called by event loop
                                     # It returns to the event loop

        elif self.state == 1:
            print("Done")
            raise StopIteration(f"User {self.user_id}")  # Done
```

**Key points:**
- Each `await` is a suspension point
- State machine saves all variables (parameters, locals)
- `send()` advances to next suspension point
- `StopIteration` exception = function returned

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

**Key insight:** `epoll.poll()` only returns ready file descriptors. Efficient O(1) operation.

**How it works:**

```
User space:              Kernel:
epoll.register(fd=3) ──▶ Interest list: [fd=3, fd=5]
epoll.register(fd=5)     Ready list: []
epoll.poll() ───────────▶ Block thread, watch FDs
                         │
                         │ [Network packet arrives for fd=3]
                         │
                         ├─▶ Move fd=3 to ready list
                         └─▶ Wake thread

◀──── Returns: [(3, READ)]
```

**Note:** Python uses different mechanisms per OS:
- Linux: `epoll`
- macOS: `kqueue`
- Windows: IOCP

But the concept is the same: efficient I/O multiplexing.

---

## 3. Event Loop: The Coordinator

The event loop is the runtime that ties everything together. It contains:

1. **Ready queue** (`ready`) - Callbacks ready to run right now
2. **Scheduled queue** (`scheduled`, sometimes called "sleepers queue") - Callbacks scheduled for the future (timers)
3. **epoll** (`selector`) - Watches file descriptors for I/O readiness
4. **A loop** - Runs continuously, coordinating all the above

**Obviously, this is why it's called "event loop"!** It loops, handling events (I/O ready, timers expired, callbacks ready).

Let's see how it works.

### The Bootstrap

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
    loop = EventLoop()  # Creates empty ready queue

    # 2. Wrap coroutine in Task
    task = Task(coro, loop)  # ← Wrapping main()

    # 3. Bootstrap: Add first callback
    loop.ready.append(task.step)  # ← Stores the METHOD, not the Task!
                                    # ready holds callbacks (functions to call)
                                    # task.step is a bound method (bounded with the task instance)

    # 4. Run the loop
    loop.run_forever()

    # 5. Return result
    return task.result()
```

### The Task

A Task wraps a coroutine and manages its execution:

```python
class Task:
    def step(self):
        try:
            # Advance coroutine
            result = self.coro.send(None)

            # Coroutine suspended? (returned a Future)
            if isinstance(result, Future):
                # When Future completes, run step again
                result.add_done_callback(self.step)

        except StopIteration as e:
            # Coroutine finished!
            self.result = e.value
            self.done = True
```

**Key point:** The ready queue stores **bound methods**, not Task objects:

```python
# Example to understand bound methods:
task = Task(main(), loop)

# task.step is a BOUND METHOD - it already knows its task instance
callback = task.step
# callback is now: step method with self=task already attached

# When you call it:
callback()  # ← No need to pass self! It's already bound to task
# This is equivalent to: task.step()
```

**Visual representation:**

```
Task objects (hold state):          Ready queue (stores bound methods):
┌─────────────────────┐
│ Task for main()     │             ┌──────────────────────────┐
│  - coro: main()     │────────────▶│ <bound method>           │
│  - result: None     │             │   step of Task@0x1234    │
│  - done: False      │             │   (self already attached)│
└─────────────────────┘             └──────────────────────────┘

When event loop runs:
  callback = ready.popleft()  →  Gets bound method step
  callback()                   →  Calls step(self=task automatically)
                                   which advances main()
```

### The Main Loop

```python
class EventLoop:
    def __init__(self):
        self.ready = deque()    # Callbacks ready to run
        self.scheduled = []     # Timers (min-heap)
        self.selector = epoll() # I/O watcher

    def run_forever(self):
        while not self.stopping:
            # 1. Run all ready callbacks
            while self.ready:  # ← While queue is NOT empty
                               # Why while? Callbacks might add more callbacks!
                               # We keep processing until truly empty
                callback = self.ready.popleft()  # Get and remove from queue
                try:
                    callback() # Call it! (e.g., task.step())
                               # This advances the state machine
                except StopIteration as e:
                    # Coroutine finished
                    result = e.value

            # 2. Move expired timers to ready queue
            now = time()
            while self.scheduled and self.scheduled[0].when <= now:
                timer = heappop(self.scheduled)
                self.ready.append(timer.callback)

            # 3. Calculate timeout
            if self.scheduled:
                timeout = self.scheduled[0].when - now
            else:
                timeout = None

            # 4. BLOCK on epoll
            events = self.selector.poll(timeout)

            # 5. Process I/O events
            for fd, event in events:
                self.ready.append(callbacks[fd])

            # Loop back...
```

**Key insight:** The loop alternates between:
1. Running ready callbacks (advancing state machines)
2. Blocking in `epoll_wait()` until something is ready

---

## 4. The Future: Connecting epoll to Coroutines

A **Future** is a placeholder for a result that will arrive later.

**When you do `await reader.read()`:**

```python
# Inside reader.read():
async def read(self):
    # 1. Create Future
    future = Future()

    # 2. Register with epoll + link to Future
    loop.add_reader(
        self.sock.fileno(),        # Watch this fd
        self.on_readable, future   # When ready, call this callback
    )
    # NO I/O YET! Just told epoll to watch this fd

    # 3. Suspend, waiting for Future
    return await future  # Coroutine suspends here

def on_readable(self, future):
    # THIS callback fires when epoll detects fd is readable
    data = self.sock.recv(1024)  # ← I/O HAPPENS HERE!
                                 # Non-blocking because data is ready
    future.set_result(data)  # ← Completes Future, triggers callbacks
                             # What callback? task.step!
```

**How the callback got registered:**

When the coroutine did `await read()`, the Future was returned to Task:

```python
# In Task.step():
result = self.coro.send(None)  # Coroutine returns Future

if isinstance(result, Future):
    result.add_done_callback(self.step)  # ← Register task.step!
```

So when `future.set_result(data)` is called:

```python
# Inside Future.set_result():
def set_result(self, result):
    self.result = result
    for callback in self.callbacks:
        callback()  # ← Just call it! Future doesn't know about queues
```

**Wait, but we don't want to call directly! We want to queue it.**

The trick: The callback registered is **not** `task.step` directly, but a **wrapper**:

```python
# In Task.step():
result = self.coro.send(None)  # Coroutine returns Future

if isinstance(result, Future):
    # Don't register task.step directly!
    # Register a wrapper that adds to queue:
    def wrapper():
        loop.ready.append(lambda: self.step())

    result.add_done_callback(wrapper)
```

Or more elegantly using `loop.call_soon()`:

```python
# In Task.step():
if isinstance(result, Future):
    result.add_done_callback(lambda: loop.call_soon(self.step))
```

Where `loop.call_soon()` is:

```python
def call_soon(self, callback):
    self.ready.append(callback)
```

**Why this design?**
- **Future** stays simple: just calls callbacks
- **Event loop** controls scheduling: decides when to run callbacks
- **Separation of concerns**: Future = completion notification, EventLoop = execution scheduling

So the complete flow is:
1. `future.set_result(data)` → calls wrapper callback
2. Wrapper calls `loop.call_soon(task.step)`
3. `call_soon()` adds `task.step` to `ready` queue
4. Current callback finishes
5. Event loop continues: `while ready:` loop processes it
6. `task.step()` runs, resuming coroutine


**The connection:**

```
await read() → Create Future + Register fd with epoll
                    ↓
            Coroutine suspends
                    ↓
            epoll_wait() blocks
                    ↓
            FD becomes readable
                    ↓
            Callback fires: future.set_result(data)
                    ↓
            Future triggers task.step callback
                    ↓
            Coroutine resumes with data
```

**When you do `await asyncio.sleep(1)`:**

```python
# Inside asyncio.sleep():
async def sleep(delay):
    # 1. Create Future
    future = Future()

    # 2. Schedule timer (NOT epoll!)
    loop = asyncio.get_event_loop()
    handle = loop.call_later(
        delay,                      # 1 second from now
        future.set_result, None     # Complete Future with None
    )
    # This adds to scheduled heap, sorted by time

    # 3. Suspend, waiting for Future
    return await future

# Inside call_later():
def call_later(self, delay, callback, *args):
    when = time() + delay
    timer = Timer(when, callback, args)
    heappush(self.scheduled, timer)  # Add to min-heap
```

**The connection:**

```
await sleep(1) → Create Future + Add timer to scheduled heap
                    ↓
            Coroutine suspends
                    ↓
            Calculate next timer: 1 second from now
                    ↓
            epoll_wait(timeout=1.0) blocks
                    ↓
            1 second passes (timeout)
                    ↓
            epoll_wait() returns (no I/O, just timeout)
                    ↓
            Check scheduled: timer expired!
                    ↓
            Callback fires: future.set_result(None)
                    ↓
            Future triggers task.step callback
                    ↓
            Coroutine resumes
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

**A: Futures are returned BY the `.send()` method when the coroutine suspends:**

```python
async def fetch(user_id):
    # When state machine executes...
    result = await asyncio.sleep(1)  # ← asyncio.sleep(1) returns a Future!
    return f"User {user_id}"

# What actually happens:
coro = fetch(42)            # Get coroutine (state machine)
future = coro.send(None)    # ← Advance coroutine until first await
                            # Inside: asyncio.sleep(1) creates a Future
                            # The await expression causes .send() to RETURN that Future
print(type(future))         # <class 'Future'>
```

**Key insight:** When a coroutine hits `await`, the `.send()` method returns whatever is being awaited (a Future in this case).

**Q: What does `await` do?**

**A: `await` is syntactic sugar for "save state, return this awaitable":**

There are two cases:

**Case 1: Awaiting asyncio.sleep()**

First, let's see what `asyncio.sleep()` actually is:

```python
# asyncio.sleep() source (simplified):
async def sleep(delay):
    future = Future()
    loop.call_later(delay, future.set_result, None)  # Add to scheduled queue (sleepers)!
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
4. The sleep coroutine is done (it only has one await point), so it's not tracked further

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

# 2. Advance fetch() until it suspends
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
1. The outer state machine **suspends** and returns the **nested coroutine**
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
- **`await x`** → Gets the result of `x` (which is usually a Future), suspends, and returns it

---

## Complete Example Trace

Now that you understand the state machine mechanics, let's trace this code.

**What you write:**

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

**What Python generates (conceptually):**

```python
class FetchStateMachine:
    def __init__(self):
        self.state = 0
        self.data = None  # Local variables saved here

    def send(self, value):
        if self.state == 0:
            # First execution: run until first suspension point
            print("Start")
            future = asyncio.sleep(1)  # Create Future, add timer
            self.state = 1             # Save position
            return future              # Return to event loop

        elif self.state == 1:
            # Second execution: run until next suspension point
            # value = None (sleep doesn't return meaningful value)
            print("After sleep")
            future = reader.read(1024)  # Create Future, register fd with epoll
            self.state = 2              # Save position
            return future               # Return to event loop

        elif self.state == 2:
            # Third execution: run to completion
            self.data = value           # value = data from read()
            print(f"Got {len(self.data)} bytes")
            raise StopIteration(self.data)  # Signal function return
```

**Execution:**

```
─── Bootstrap ───────────────────────────────────────────────────

asyncio.run(fetch())
  ↓
loop = EventLoop()              # ready = []
task = Task(fetch())            # Creates FetchStateMachine instance
loop.ready.append(task.step)  # ready = [task.step]
loop.run_forever()


─── Loop Iteration 1 ────────────────────────────────────────────

1. Run ready callbacks:
   # Starting state: ready = [task.step]

   while ready:  # True, has 1 item
     callback = ready.popleft()  # Gets task.step
                                  # (after popleft: ready is now [])

     callback()  # Executes task.step():
       ↓
       result = coro.send(None)  # Advance state machine
       ↓
       # Inside FetchStateMachine.send(), state == 0:
       print("Start")                      # Execute code
       future = asyncio.sleep(1)           # Create Future
       asyncio schedules timer             # Add to scheduled heap
       self.state = 1                      # Save position
       return future                       # Return Future to task.step
       ↓
       # Back in task.step:
       result is Future                    # Check what was returned
       future.add_done_callback(           # Register callback
           lambda f: loop.call_soon(task.step)  # When Future completes,
       )                                         # add task.step to ready queue

   while ready:  # False, empty → exit loop

2. Current state: ready is empty []

3. Check timers queue (scheduled):
   Next entry: timer scheduled for T+1.0
   Current time: T+0.0
   Time until next timer: 1.0 second (still in the future)

4. Calculate timeout for epoll:
   timeout = next_timer - now = 1.0 second

5. epoll_wait(timeout=1.0) ← THREAD BLOCKS
   [Thread sleeping for up to 1 second, or until I/O ready...]


─── 1 second passes ─────────────────────────────────────────────

   epoll_wait() returns (timeout)

5. Check timers: Expired!
   future.set_result(None)        # Complete the sleep Future
   Triggers callback
   ready.append(task.step)      # Add callback back
   # (after append: ready is now [task.step])


─── Loop Iteration 2 ────────────────────────────────────────────

1. Run ready callbacks:
   # Starting state: ready = [task.step]

   while ready:  # True, has 1 item
     callback = ready.popleft()  # Gets task.step
                                  # (after popleft: ready is now [])

     callback()  # Executes task.step():
       ↓
       result = coro.send(None)  # Advance state machine (value=None from sleep)
       ↓
       # Inside FetchStateMachine.send(), state == 1:
       print("After sleep")                # Execute code
       future = reader.read(1024)          # Call reader.read()
                                           # Inside reader.read():
                                           #   - Creates Future
                                           #   - Calls loop.add_reader(fd=3, callback)
                                           #   - Returns Future
       self.state = 2                      # Save position
       return future                       # Return Future to task.step
       ↓
       # Back in task.step:
       result is Future                    # Check what was returned
       future.add_done_callback(           # Register callback
           lambda f: loop.call_soon(task.step)  # When Future completes,
       )                                          # add task.step to ready queue

   while ready:  # False, empty → exit loop

2. Current state: ready is empty []

3. No timers

4. epoll_wait(timeout=None) ← THREAD BLOCKS
   [Thread sleeping until I/O...]


─── Network packet arrives ──────────────────────────────────────

   epoll_wait() returns: [(fd=3, READ)]

5. Process I/O:
   Call callback for fd=3
     ↓
   data = sock.recv(1024)         # Actual I/O (non-blocking, data ready)
   future.set_result(data)        # Complete the read Future
     ↓
   Triggers callback
   ready.append(task.step)
   # (after append: ready is now [task.step])


─── Loop Iteration 3 ────────────────────────────────────────────

1. Run ready callbacks:
   # Starting state: ready = [task.step]

   while ready:  # True, has 1 item
     callback = ready.popleft()  # Gets task.step
                                  # (after popleft: ready is now [])

     callback()  # Executes task.step():
       ↓
       result = coro.send(data)  # Advance state machine (value=data from read)
       ↓
       # Inside FetchStateMachine.send(), state == 2:
       self.data = data                     # Save to local variable
       print(f"Got {len(self.data)} bytes") # Execute code
       raise StopIteration(self.data)       # Function returns
       ↓
       # Back in task.step:
       except StopIteration as e:          # Catch the return
         task.result = e.value            # Save result
         task.done = True                 # Mark complete

   while ready:  # False, empty → exit loop

2. Task complete, loop exits
   Current state: ready is empty []
```

---

## Common Misconceptions

### Misconception 1: "await means spawn a thread"

**Wrong.**

```python
await asyncio.sleep(1)  # Does NOT create a thread
```

It creates a state machine suspension point. Everything runs on one thread.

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

- The **state machine** pauses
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
    - No suspension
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

        # Suspend coroutine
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
   - `await` → suspension point
   - Variables saved across suspensions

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
