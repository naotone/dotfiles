-- Dock swipe format adapted from https://github.com/mmathys/noswoosh
-- Copyright (c) 2026 Max Mathys
-- SPDX-License-Identifier: MIT
-- Permission is hereby granted, free of charge, to any person obtaining a copy
-- of this software and associated documentation files (the "Software"), to deal
-- in the Software without restriction, including without limitation the rights
-- to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
-- copies of the Software, and to permit persons to whom the Software is
-- furnished to do so, subject to the following conditions:
-- The above copyright notice and this permission notice shall be included in all
-- copies or substantial portions of the Software.
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
-- IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
-- FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
-- AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
-- LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
-- OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
-- SOFTWARE.

local M = {}
local EVENT_VERSION = string.pack(">I4", 2)
local FIELD_WIDTH = {[0x0000] = 8, [0x4000] = 4, [0xc000] = 4}
local DOCK_SWIPE, HORIZONTAL = 23, 1
local IOHID_VELOCITY = 9
local DOCK_CONTROL_EVENT, GESTURE_EVENT = 30, 29
local EVENT_TYPE_FIELD, GESTURE_TYPE_FIELD, MOTION_FIELD, PHASE_FIELD = 55, 110, 123, 132
local PROGRESS_FIELD, VELOCITY_X_FIELD, VELOCITY_Y_FIELD = 124, 129, 130
local PHASE_ALIAS_FIELD, ZOOM_DELTA_Y_FIELD, MACH_TIMESTAMP_FIELD = 134, 138, 169
local SOURCE_USER_DATA_FIELD, SWIPE_EVENT_TAG = 42, 0x53504345
local IOHID_PAYLOAD_TAG = 4205
local PHASES, PHASE_ENDED = {1, 2, 4}, 4
local SWIPE_POSITION = 0.1
local NS_PER_SECOND = 1000000000

M.companionType = GESTURE_EVENT
M.swipeType = DOCK_CONTROL_EVENT

function M.isSynthetic(event)
  return event:getProperty(SOURCE_USER_DATA_FIELD) == SWIPE_EVENT_TAG
end

function M.horizontalPhase(event)
  if event:getType() == DOCK_CONTROL_EVENT and event:getProperty(GESTURE_TYPE_FIELD) == DOCK_SWIPE
      and event:getProperty(MOTION_FIELD) == HORIZONTAL then
    return event:getProperty(PHASE_FIELD)
  end
end

local function fixedPoint(value)
  return math.modf(value * 65536)
end

local function appendIOHIDPayload(data, machTicks, phase, progress, velocity)
  local ended = phase == PHASE_ENDED
  local header = string.pack("<I8I8I4I4I4", machTicks, 0, 0, 0, ended and 2 or 1)
  local swipe = string.pack("<I4I4I4I4i4i4i4I4I2I2i4",
    40, DOCK_SWIPE, phase << 24, 0, fixedPoint(SWIPE_POSITION), 0, 0, 0, HORIZONTAL, 3, fixedPoint(progress))
  local payload = header .. swipe
  if ended then
    payload = payload .. string.pack("<I4I4I4I4i4i4i4", 28, IOHID_VELOCITY, 0, 1, fixedPoint(velocity), 0, 0)
  end
  return data .. string.pack(">I2I2", #payload, IOHID_PAYLOAD_TAG) .. payload
end

local function fieldRecord(data, offset)
  local count, field, start = string.unpack(">I2I2", data, offset)
  local width = field == IOHID_PAYLOAD_TAG and 1 or FIELD_WIDTH[field & 0xc000]
  if width then
    local nextField = start + count * width
    if nextField <= #data + 1 then return field, count, start, nextField end
  end
end

function M.swipeAmount(event, velocity)
  local data = event:asData()
  if not data or data:sub(1, 4) ~= EVENT_VERSION then return nil end
  local tag = 0xc000 | (velocity and VELOCITY_X_FIELD or PROGRESS_FIELD)
  local offset = 5
  while offset + 3 <= #data do
    local field, count, start, nextField = fieldRecord(data, offset)
    if not field then return nil end
    if field == tag and count == 1 then
      local amount = string.unpack(">f", data, start)
      if math.abs(amount) < math.huge then return amount end
      return nil
    end
    offset = nextField
  end
end

local function clearHIDMotion(payload)
  if #payload < 28 then return nil end
  local attributeLength, count = string.unpack("<I4I4", payload, 21)
  local offset = 29 + attributeLength
  if offset > #payload + 1 then return nil end
  local chunks = {payload:sub(1, offset - 1)}

  for _ = 1, count do
    if offset + 15 > #payload then return nil end
    local size, kind = string.unpack("<I4I4", payload, offset)
    local nextRecord = offset + size
    if size < 16 or nextRecord > #payload + 1 then return nil end
    local record = payload:sub(offset, nextRecord - 1)
    if kind == DOCK_SWIPE then
      if size < 40 then return nil end
      record = record:sub(1, 36) .. string.pack("<i4", 0) .. record:sub(41)
    elseif kind == IOHID_VELOCITY then
      if size < 28 then return nil end
      record = record:sub(1, 16) .. string.pack("<i4i4", 0, 0) .. record:sub(25)
    end
    chunks[#chunks + 1] = record
    offset = nextRecord
  end
  if offset == #payload + 1 then return table.concat(chunks) end
end

local function writeSwipeFields(data, values, replacePayload)
  if not data or data:sub(1, 4) ~= EVENT_VERSION then return nil end

  -- Hammerspoon's setter treats these private float fields as integers.
  local written, chunks = {}, {EVENT_VERSION}
  local offset = 5
  while offset + 3 <= #data do
    local field, count, start, nextField = fieldRecord(data, offset)
    if not field then return nil end
    if field == IOHID_PAYLOAD_TAG then
      if not replacePayload then return nil end
      local payload = replacePayload(data:sub(start, nextField - 1))
      if not payload then return nil end
      chunks[#chunks + 1] = data:sub(offset, start - 1) .. payload
    elseif values[field] ~= nil then
      if count ~= 1 or written[field] then return nil end
      written[field] = true
      chunks[#chunks + 1] = data:sub(offset, start - 1) .. string.pack(">f", values[field])
    else
      chunks[#chunks + 1] = data:sub(offset, nextField - 1)
    end
    offset = nextField
  end
  if offset ~= #data + 1 then return nil end
  for field in pairs(values) do
    if not written[field] then return nil end
  end
  return table.concat(chunks)
end

function M.neutralEnd(eventAPI, event)
  local data = writeSwipeFields(event:asData(), {
    [0xc000 | PROGRESS_FIELD] = 0,
    [0xc000 | VELOCITY_X_FIELD] = 0,
    [0xc000 | VELOCITY_Y_FIELD] = 0,
  }, clearHIDMotion)
  local replacement = data and eventAPI.newEventFromData(data)
  if replacement then replacement:setProperty(SOURCE_USER_DATA_FIELD, SWIPE_EVENT_TAG) end
  return replacement
end

local function newDockEvent(eventAPI, phase)
  local dock = eventAPI.newEvent()
  dock:setProperty(EVENT_TYPE_FIELD, DOCK_CONTROL_EVENT)
  dock:setProperty(GESTURE_TYPE_FIELD, DOCK_SWIPE)
  dock:setProperty(MOTION_FIELD, HORIZONTAL)
  dock:setProperty(PHASE_FIELD, phase)
  return dock
end

local function buildLegacy(eventAPI, direction, motion)
  local sign = direction == "right" and 1 or -1
  local fields = {
    [0xc000 | PROGRESS_FIELD] = sign * motion.progress,
    [0xc000 | VELOCITY_X_FIELD] = sign * motion.velocity,
    [0xc000 | VELOCITY_Y_FIELD] = sign * motion.velocity,
  }
  local events = {}
  for _, phase in ipairs(PHASES) do
    local data = writeSwipeFields(newDockEvent(eventAPI, phase):asData(), fields)
    local event = data and eventAPI.newEventFromData(data)
    if not event then return nil end
    event:setProperty(SOURCE_USER_DATA_FIELD, SWIPE_EVENT_TAG)
    events[#events + 1] = event
  end
  return events
end

function M.build(eventAPI, direction, naturalScrolling, absoluteTime, motion, machFrequency, legacySwipe)
  if legacySwipe then return buildLegacy(eventAPI, direction, motion) end
  if not machFrequency then return nil end
  local sign = direction == "right" and -1 or 1
  if not naturalScrolling then sign = -sign end
  -- Derive the HID values from the same float32 values as the Quartz fields.
  local progress = sign * string.unpack(">f", string.pack(">f", motion.progress))
  local flingVelocity = sign * string.unpack(">f", string.pack(">f", motion.velocity))
  local events = {}
  for _, phase in ipairs(PHASES) do
    local velocity = phase == PHASE_ENDED and flingVelocity or 0
    local dock = newDockEvent(eventAPI, phase)
    -- Standalone macOS 27 swipes need the same fields as a physical gesture.
    dock:setProperty(PHASE_ALIAS_FIELD, phase)
    dock:setProperty(ZOOM_DELTA_Y_FIELD, 3)
    local timestamp = dock:timestamp()
    if timestamp == 0 then
      timestamp = absoluteTime()
      dock:timestamp(timestamp)
    end
    if timestamp <= 0 then return nil end
    -- Convert the Quartz nanoseconds to Mach ticks for IOHID.
    local machTicks = (timestamp // NS_PER_SECOND) * machFrequency
      + ((timestamp % NS_PER_SECOND) * machFrequency) // NS_PER_SECOND
    dock:setProperty(MACH_TIMESTAMP_FIELD, machTicks)
    local data = writeSwipeFields(dock:asData(), {[0xc07c] = progress, [0xc07d] = SWIPE_POSITION, [0xc081] = velocity})
    if not data then return nil end
    local event = eventAPI.newEventFromData(appendIOHIDPayload(data, machTicks, phase, progress, velocity))
    if not event then return nil end
    event:setProperty(SOURCE_USER_DATA_FIELD, SWIPE_EVENT_TAG)
    local companion = eventAPI.newEvent()
    companion:setProperty(EVENT_TYPE_FIELD, GESTURE_EVENT)
    companion:setProperty(SOURCE_USER_DATA_FIELD, SWIPE_EVENT_TAG)
    events[#events + 1] = event
    events[#events + 1] = companion
  end
  return events
end

return M
