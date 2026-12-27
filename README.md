# ISRM Mode: EdgeTX Lua script

A Lua tool that reads and changes the **radio regulatory mode** of the **ISRM** internal module (FrSky ACCESS protocol): **LBT / EU** or **FCC**.

Adapted from the original OpenTX script to run on **EdgeTX**. Tested on a **FrSky Taranis X9 Lite** (128x64 black-and-white screen).

> ⚠️ **Legal warning**: whether you must use LBT/EU or FCC depends on the laws of your country. Once the mode is read, the script displays "Check your country law!". Check the regulations before changing anything.

---

## 1. Files

| File | Purpose |
|---|---|
| `isrm_mode.lua` | Working script, no comments |
| `isrm_mode_commente.lua` | Same code, fully commented (rename to `isrm_mode.lua` to use it) |
| `isrm_mode_description.md` | This document |

## 2. Installation

1. Copy the script to the radio's SD card, in `/SCRIPTS/TOOLS/`, named `isrm_mode.lua`.
2. If an `isrm_mode.luac` file exists in the same folder, delete it: the radio loads the `.luac` first.
3. In the model setup, set the **internal module to ACCESS mode** (otherwise it will not answer).
4. Launch the script from the **Tools** menu and select "Change ISRM mode".

## 3. Usage

- On startup, the script queries the module. "**Reading mode...**" is briefly displayed.
- Once the reply is received, the box of the active mode is **filled** (inverted text):
  - **LBT / EU** on the left
  - **FCC** on the right
- To toggle: rotary encoder (left/right), +/- keys, or ENTER depending on the radio. The script sends the command, goes back to reading, and displays the new mode once confirmed.
- To exit: press EXIT.
- The **raw received value** (8 hexadecimal characters) is shown in the top-right corner, for diagnostics only. It can be removed without affecting how the script works (see §7).

## 4. Communication protocol

The script talks to the internal module using ACCESS telemetry frames.

| Item | Value | Meaning |
|---|---|---|
| Physical ID | `0x17` | Internal module |
| Read frame (sent) | `0x30` | Request the mode |
| Write frame (sent) | `0x31` | Change the mode |
| Reply frame (received) | `0x32` | Module reply |
| Register (dataId) | `0x0C40` to `0x0C4F` | Regulatory mode |

**Payload (32 bits)**: `0xAAAA5555`, where the first byte carries the mode.

| Most significant byte | Mode |
|---|---|
| `0xA0` | 0 = LBT / EU |
| `0xA1` | 1 = FCC |

- **Read**: send `0xA0AA5555` with frame `0x30`.
- **Write**: send `0xA0AA5555` (LBT/EU) or `0xA1AA5555` (FCC) with frame `0x31`.
- **Reply**: the most significant byte of the received value gives the mode (`byte - 0xA0`).

## 5. How the code works

### 5.1 State variables
- `mode`: `-1` unknown / reading in progress, `0` LBT/EU, `1` FCC.
- `lastRaw`: last raw value received (debug display).

### 5.2 Events
Two sets of constants are built at load time:
- `EXIT_EVTS`: events that exit (`EVT_VIRTUAL_EXIT`, `EVT_EXIT_BREAK`).
- `CHANGE_EVTS`: events that toggle the mode (rotary encoder, +/-, ENTER, touch...).

The `addEvt` function only adds a constant if it exists on the radio. This makes the script compatible with EdgeTX (`EVT_VIRTUAL_*` events) and with the old OpenTX constants.

### 5.3 Sending: `push()`
Uses `accessTelemetryPush` if it exists, otherwise `sportTelemetryPush(0x17, frameId, dataId, value)`. Returns `false` if neither is available. `modeRead()` and `modeWrite()` rely on it.

### 5.4 Receiving: `telemetryPop()`
1. Reads a frame with `sportTelemetryPop()` (nothing if no frame is pending).
2. Keeps only `0x32` replies whose `dataId` is in `0x0C40–0x0C4F`.
3. Converts the value to unsigned 32-bit (`+ 4294967296` if negative).
4. Computes the most significant byte: `floor(value / 0x1000000) % 256`.
5. Mode = byte - `0xA0`. Accepted only if 0 or 1.

### 5.5 Loop: `runPage(event)`
- Exit event: returns `2` (quit).
- Change event: computes the opposite mode, sets `mode = -1`, sends `modeWrite()`.
- Otherwise: if `mode == -1`, calls `modeRead()` again, then calls `telemetryPop()`.
- Redraws the screen every cycle and returns `0`.

### 5.6 Display: `redrawPage()`
- Dimensions computed from `LCD_W` and `LCD_H` (no hard-coded coordinates).
- Filled box + inverted text for the active mode, plain outline for the other.
- Bottom message: "Reading mode..." or "Check your country law!".
- Title: `lcd.drawScreenTitle` if available, otherwise plain text.

### 5.7 Entry point
`run(event)` rejects a `nil` event (script launched as a model script) with an explicit error. The script returns `{ init = init, run = run }`.

## 6. Changes compared to the original OpenTX script

| # | Original OpenTX | EdgeTX version | Why |
|---|---|---|---|
| 1 | Fixed list of `EVT_*` constants | `EXIT_EVTS` / `CHANGE_EVTS` tables built dynamically with `EVT_VIRTUAL_*` | Some OpenTX constants do not exist in EdgeTX |
| 2 | `accessTelemetryPush(0, 0, 0x17, ...)` called directly | `push()` function with fallback to `sportTelemetryPush` | Compatibility across versions |
| 3 | `mode = math.floor(value / 0x1000000) - 0xA0` | Value converted to unsigned, `% 256`, validated as 0 or 1 | **Main fix**: the value arrives signed (negative) on the radio, so no mode was displayed |
| 4 | Global variables `command`, `physicalId`, `primId`, `dataId`, `value` | All `local` | Avoid conflicts with other scripts |
| 5 | No `nil` checks | Checks on `dataId` and `value` | No crash when no frame is received |
| 6 | Fixed coordinates | Computed from `LCD_W` / `LCD_H` | Adapts to the screen |
| 7 | Normal text in the filled box | Inverted text (`INVERS`) | Readability |
| 8 | `lcd.drawScreenTitle` required | Fallback to `lcd.drawText` | Color radios |
| 9 | (absent) | `lastRaw` + `toHex()` | Diagnostics: raw value display |

## 7. Removing the debug display

To remove the hexadecimal value in the top-right corner, delete this block from `redrawPage()`:

```lua
if lastRaw then
  lcd.drawText(LCD_W - 2, 2, toHex(lastRaw), RIGHT + SMLSIZE)
end
```

The `toHex()` function and the `lastRaw` variable (and its assignment in `telemetryPop()`) can then be removed as well.

## 8. Problems encountered and lessons learned

- **No box selected**: the received value is signed on the radio, which broke the mode calculation (see change #3).
- **Error `bad argument #2 to 'format' (number has no integer representation)`**: `string.format("%08X", ...)` fails on floats. Replaced by `toHex()`, which uses arithmetic operations only.
- **Lua numbers are floats**: on the radio, Lua numbers are floats. Large 32-bit values may lose precision. Here reading and writing work on the X9 Lite, but this remains a point to watch on other radios or versions.

## 9. Compatibility and limits

- Requires an **ACCESS internal module (ISRM)**: X9 Lite, X-Lite, X9D+ 2019, X10, X12S, etc.
- Tested only on the **X9 Lite**. Behavior on other radios is not guaranteed.
- The script only changes the mode of the **internal** module, not an external one.
- The `.luac` (bytecode) is not needed for this script.
- The protocol described here comes from the original script and from what was observed on the X9 Lite, not from official FrSky documentation.

## 10. License

GNU GPL v2, same as the original script (see the file header).
