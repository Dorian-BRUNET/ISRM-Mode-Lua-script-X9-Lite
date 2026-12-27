--[[ =========================================================================
  ISRM MODE - Change the regulatory mode of the internal ACCESS module
  EdgeTX version (adapted from the original OpenTX script)
  Tested on: FrSky Taranis X9 Lite (128x64 B&W screen, internal ISRM module)

  This file behaves exactly like isrm_mode.lua, but is fully commented.
  To use it on the radio, rename it to "isrm_mode.lua" and place it in
  /SCRIPTS/TOOLS/ (it will show up in the radio's Tools menu).
========================================================================= ]]

-- Name shown in the Tools menu. The TNS| and |TNE tags delimit the name
-- (OpenTX/EdgeTX convention for tool scripts).
local toolName = "TNS|Change ISRM mode|TNE"

---- #########################################################################
---- #                                                                       #
---- # Copyright (C) OpenTX / EdgeTX                                         #
---- #                                                                       #
---- # License GPLv2: http://www.gnu.org/licenses/gpl-2.0.html               #
---- #                                                                       #
---- # This program is free software; you can redistribute it and/or modify  #
---- # it under the terms of the GNU General Public License version 2 as     #
---- # published by the Free Software Foundation.                            #
---- #                                                                       #
---- # This program is distributed in the hope that it will be useful        #
---- # but WITHOUT ANY WARRANTY; without even the implied warranty of        #
---- # MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the         #
---- # GNU General Public License for more details.                          #
---- #                                                                       #
---- #########################################################################

-- ===========================================================================
-- SCRIPT STATE
-- ===========================================================================

-- Mode currently known for the module:
--   -1 = unknown / reading in progress
--    0 = LBT / EU (European regulation)
--    1 = FCC (US regulation)
local mode = -1

-- Last raw 32-bit value received from the module (used only for the debug
-- display in the top-right corner of the screen). nil until something is received.
local lastRaw = nil

-- ===========================================================================
-- EVENT HANDLING (keys, rotary encoder, touch screen)
-- ===========================================================================
-- OpenTX and EdgeTX do not use the same event names. We build two "sets"
-- (tables keyed by the event value), adding only the constants that actually
-- exist on the radio in use.

local EXIT_EVTS = {}    -- events that exit the script
local CHANGE_EVTS = {}  -- events that toggle the mode

-- Adds the global constant "name" to the set "list" if it exists.
-- _G[name] reads the global variable with that name (nil if it does not exist).
local function addEvt(list, name)
  local v = _G[name]
  if v ~= nil then list[v] = true end
end

-- Exit: EdgeTX (EVT_VIRTUAL_EXIT) or OpenTX (EVT_EXIT_BREAK)
for _, n in ipairs({ "EVT_VIRTUAL_EXIT", "EVT_EXIT_BREAK" }) do addEvt(EXIT_EVTS, n) end

-- Toggle mode: rotary encoder, +/- keys, left/right, ENTER, touch
for _, n in ipairs({
  "EVT_VIRTUAL_NEXT", "EVT_VIRTUAL_PREV", "EVT_VIRTUAL_INC", "EVT_VIRTUAL_DEC",
  "EVT_VIRTUAL_ENTER", "EVT_ROT_RIGHT", "EVT_ROT_LEFT",
  "EVT_PLUS_FIRST", "EVT_PLUS_REPT", "EVT_MINUS_FIRST", "EVT_MINUS_REPT",
  "EVT_RIGHT_FIRST", "EVT_LEFT_FIRST", "EVT_TOUCH_FIRST"
}) do addEvt(CHANGE_EVTS, n) end

-- ===========================================================================
-- DISPLAY
-- ===========================================================================

-- Draws the screen title.
-- lcd.drawScreenTitle exists on B&W radios; otherwise we draw plain text
-- (color radios).
local function drawTitle(text)
  if lcd.drawScreenTitle then
    lcd.drawScreenTitle(text, 0, 0)
  else
    lcd.drawText(5, 2, text, MIDSIZE or 0)
  end
end

-- Converts a number to an 8-character hexadecimal string.
-- string.format("%08X") is not used because, on the radio, Lua numbers are
-- floats and format() fails ("number has no integer representation") when
-- the value is not an exact integer.
local function toHex(v)
  if v < 0 then v = v + 4294967296 end  -- signed value -> unsigned 32-bit
  v = math.floor(v)                     -- drop any fractional part
  local digits = "0123456789ABCDEF"
  local out = ""
  -- Extract each hex digit, from most significant (16^7) to least significant
  for i = 7, 0, -1 do
    local d = math.floor(v / (16 ^ i)) % 16
    out = out .. string.sub(digits, d + 1, d + 1)
  end
  return out
end

-- Redraws the whole screen on every call.
local function redrawPage()
  lcd.clear()
  drawTitle("ISRM MODE")

  -- Layout: two boxes of equal width, scaled to the screen size
  local boxW = math.floor((LCD_W - 15) / 2)  -- width of one box
  local boxH = LCD_H - 25                    -- height of one box
  local x1 = 5                               -- x of the left box
  local x2 = x1 + boxW + 5                   -- x of the right box
  local y = 14                               -- shared y (below the title)
  local textY = math.floor(LCD_H / 2) - 6    -- y of the text (roughly centered)

  -- LBT / EU box: filled when selected (mode 0), outline otherwise.
  -- The text is inverted (INVERS) when the box is filled, to stay readable.
  if mode == 0 then
    lcd.drawFilledRectangle(x1, y, boxW, boxH, 0)
  else
    lcd.drawRectangle(x1, y, boxW, boxH, 0)
  end
  lcd.drawText(x1 + math.floor(boxW / 2), textY, "LBT / EU", CENTER + (mode == 0 and INVERS or 0))

  -- FCC box: same logic, selected when mode == 1
  if mode == 1 then
    lcd.drawFilledRectangle(x2, y, boxW, boxH, 0)
  else
    lcd.drawRectangle(x2, y, boxW, boxH, 0)
  end
  lcd.drawText(x2 + math.floor(boxW / 2), textY, "FCC", CENTER + (mode == 1 and INVERS or 0))

  -- DEBUG: raw value received, top right, small font.
  -- This block can be removed without affecting how the script works.
  if lastRaw then
    lcd.drawText(LCD_W - 2, 2, toHex(lastRaw), RIGHT + SMLSIZE)
  end

  -- Bottom message: reading in progress, or legal reminder once the mode is known
  if mode == -1 then
    lcd.drawText(LCD_W / 2, LCD_H - 8, "Reading mode...", CENTER)
  else
    lcd.drawText(LCD_W / 2, LCD_H - 8, "Check your country law!", CENTER)
  end
end

-- ===========================================================================
-- COMMUNICATION WITH THE INTERNAL MODULE (ISRM)
-- ===========================================================================

-- Sends a frame to the internal ACCESS module.
--   frameId : frame type (0x30 = read, 0x31 = write)
--   dataId  : target register (0x0C40 = regulatory mode)
--   value   : 32-bit payload
-- 0x17 is the physical ID of the internal module.
-- accessTelemetryPush (ACCESS-specific function) is preferred if it exists;
-- otherwise sportTelemetryPush is used.
local function push(frameId, dataId, value)
  if accessTelemetryPush then
    return accessTelemetryPush(0, 0, 0x17, frameId, dataId, value)
  elseif sportTelemetryPush then
    return sportTelemetryPush(0x17, frameId, dataId, value)
  end
  return false  -- no send function available
end

-- Asks the module for its current mode (the reply arrives later and is
-- read by telemetryPop()).
local function modeRead()
  return push(0x30, 0x0C40, 0xA0AA5555)
end

-- Asks the module to switch to mode "value" (0 = LBT/EU, 1 = FCC).
-- The first byte of the command is 0xA0 for LBT/EU and 0xA1 for FCC.
local function modeWrite(value)
  local command
  if value == 0 then
    command = 0xA0AA5555
  else
    command = 0xA1AA5555
  end
  return push(0x31, 0x0C40, command)
end

-- Reads one pending telemetry frame and updates "mode" if it is the
-- module's reply.
local function telemetryPop()
  -- Returns nil if no frame is available
  local physicalId, primId, dataId, value = sportTelemetryPop()

  -- Only handle replies (0x32) for registers 0x0C40..0x0C4F
  if primId == 0x32 and dataId and dataId >= 0x0C40 and dataId <= 0x0C4F and value then
    lastRaw = value  -- kept for the debug display

    -- The value may arrive signed (negative): convert it to unsigned 32-bit
    if value < 0 then
      value = value + 4294967296
    end

    -- Most significant byte: 0xA0 -> mode 0 (LBT/EU), 0xA1 -> mode 1 (FCC)
    local highByte = math.floor(value / 0x1000000) % 256
    local m = highByte - 0xA0

    -- Only 0 or 1 are accepted; anything else is ignored
    -- (the script keeps re-reading while mode == -1)
    if m == 0 or m == 1 then
      mode = m
    end
  end
end

-- ===========================================================================
-- MAIN LOOP
-- ===========================================================================

-- Called every cycle with the current event (key, rotary encoder...).
-- Returns 2 to exit the script, 0 to keep running.
local function runPage(event)
  if EXIT_EVTS[event] then
    return 2  -- exit
  elseif CHANGE_EVTS[event] then
    -- Toggle: if we were in LBT/EU (0) -> FCC (1), otherwise -> LBT/EU (0)
    local newmode
    if mode == 0 then
      newmode = 1
    else
      newmode = 0
    end
    mode = -1           -- back to "reading in progress" until confirmed
    modeWrite(newmode)  -- send the command to the module
  else
    -- No event: while the mode is unknown, ask for it again,
    -- then check whether the module has replied
    if mode == -1 then
      modeRead()
    end
    telemetryPop()
  end
  redrawPage()
  return 0
end

-- Called once when the script is loaded (nothing to initialize here).
local function init()
end

-- Entry point called by the radio every cycle.
local function run(event)
  -- A tool script always receives an event; nil means it was launched as a
  -- model script, which is not supported.
  if event == nil then
    error("Cannot run as a model script!")
    return 2
  end

  return runPage(event)
end

-- Table returned to the radio: initialization and run functions.
return { init = init, run = run }
