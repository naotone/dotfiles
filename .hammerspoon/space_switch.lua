local gesture = require("space_switch_gesture")
local missionControl = require("space_switch_mission_control")
local switchSettings = require("space_switch_settings")
local trackpad = require("space_switch_trackpad")
local apps = require("space_switch_apps")

local M = {}
local CHECK_INTERVAL = 0.05
local POINTER_RELEASE_DELAY = 0.15
local SETTLE_NS = 150 * 1000000
local TIMEOUT_NS = 1000 * 1000000
local DIRECTION_OFFSET = {left = -1, right = 1}
local SWIPE_SPACE_TYPES = {user = true, fullscreen = true}
local SYMBOLIC_HOTKEYS_PATH = "~/Library/Preferences/com.apple.symbolichotkeys.plist"
local SPACE_HOTKEYS = {
  left = {id = "79", keyCode = 123},
  right = {id = "81", keyCode = 124},
}
local CONTROL_MODIFIER, FUNCTION_MODIFIER = 1 << 18, 1 << 23

local function usesDefaultSpaceShortcut(hs, direction)
  local preferences = hs.plist.read(SYMBOLIC_HOTKEYS_PATH)
  if type(preferences) ~= "table" then return false end
  local hotkeys = preferences.AppleSymbolicHotKeys
  if hotkeys == nil then return true end
  if type(hotkeys) ~= "table" then return false end

  local binding = SPACE_HOTKEYS[direction]
  local shortcut = hotkeys[binding.id]
  if shortcut == nil then return true end
  if type(shortcut) ~= "table" then return false end
  local enabled = shortcut.enabled
  if enabled ~= nil and enabled ~= true and enabled ~= 1 then return false end
  if shortcut.value == nil then return true end

  local parameters = type(shortcut.value) == "table" and shortcut.value.parameters
  if type(parameters) ~= "table" or parameters[2] ~= binding.keyCode then return false end
  -- System Settings can store the function-key flag on arrow shortcuts.
  local modifiers = parameters[3]
  return modifiers == CONTROL_MODIFIER or modifiers == (CONTROL_MODIFIER | FUNCTION_MODIFIER)
end

local function requestOnDisplay(spaces, display, source, direction, target)
  local order = display and spaces.spacesForScreen(display)
  local sourceIndex, targetIndex
  for index, id in ipairs(order or {}) do
    if id == source then sourceIndex = index end
    if id == target then targetIndex = index end
  end
  if not sourceIndex then return nil end
  if direction then
    targetIndex = sourceIndex + DIRECTION_OFFSET[direction]
  elseif target and (not targetIndex or targetIndex == sourceIndex) then
    return nil
  elseif targetIndex and math.abs(targetIndex - sourceIndex) == 1 then
    direction = targetIndex > sourceIndex and "right" or "left"
  end
  return {
    source = source, sourceIndex = sourceIndex, display = display, spaceCount = #order,
    target = order[targetIndex], targetIndex = targetIndex, direction = direction,
  }
end

local function focusedRequest(spaces, direction)
  local source = spaces.focusedSpace()
  local display = source and source > 0 and spaces.spaceDisplay(source)
  return requestOnDisplay(spaces, display, source, direction)
end

local function activeSpace(spaces, display)
  local ok, space = pcall(spaces.activeSpaceOnScreen, display)
  if ok and type(space) == "number" and space > 0 then return space end
end

local function stillAtSource(spaces, request)
  local active = activeSpace(spaces, request.display)
  if not active then return false, "active Space unavailable" end
  if active ~= request.source then return false, "active Space changed", active == request.target end
  local order = spaces.spacesForScreen(request.display)
  if not order or #order ~= request.spaceCount or order[request.sourceIndex] ~= request.source
      or order[request.targetIndex] ~= request.target then return false, "Space layout changed or is unavailable" end
  return true
end

local function pointerIsOnSource(hs, request)
  local pointerScreen = hs.mouse.getCurrentScreen()
  return pointerScreen and hs.spaces.activeSpaceOnScreen(pointerScreen) == request.source
end

local function restorePointer(request)
  if request and request.restorePointer then
    local restore = request.restorePointer
    request.restorePointer = nil
    pcall(restore)
  end
end

local function routePointer(hs, request)
  local origin = hs.mouse.getCurrentScreen()
  if not origin then return false end
  if origin:getUUID() == request.display or hs.spaces.activeSpaceOnScreen(origin) == request.source then return true end
  if origin:getUUID() ~= request.pointerDisplay or next(hs.eventtap.checkMouseButtons()) then return false end
  local position, current = request.pointerPosition, hs.mouse.absolutePosition()
  if not position or position.x ~= current.x or position.y ~= current.y then return false end
  local screen = hs.screen.find(request.display)
  if not screen or screen:getUUID() ~= request.display then return false end

  -- Dock routes the swipe to the display under the pointer.
  local frame = screen:fullFrame()
  local parked = {x = math.floor(frame.x + frame.w / 2), y = math.floor(frame.y + frame.h / 2)}
  local function restore()
    local point = hs.mouse.absolutePosition()
    if point.x ~= parked.x or point.y ~= parked.y or next(hs.eventtap.checkMouseButtons()) then
      request.pointerDisplay = nil
      return
    end
    local originalScreen = hs.screen.find(request.pointerDisplay)
    if originalScreen and originalScreen:getUUID() == request.pointerDisplay
        and hs.geometry.inside(position, originalScreen:fullFrame()) then
      hs.mouse.absolutePosition(position)
    end
  end
  request.restorePointer = restore
  hs.timer.doAfter(POINTER_RELEASE_DELAY, function()
    if request.restorePointer == restore then restorePointer(request) end
  end)
  hs.mouse.absolutePosition(parked)
  return pointerIsOnSource(hs, request)
end

local function prepareGesture(hs, request, motion, machFrequency, legacySwipe)
  local origin = hs.mouse.getCurrentScreen()
  request.pointerDisplay = origin and origin:getUUID()
  request.pointerPosition = origin and hs.mouse.absolutePosition()
  local showing = missionControl.isShowing(hs, legacySwipe)
  if showing == nil then return nil, "Mission Control visibility is unavailable" end
  if showing then return nil, "Mission Control is open" end
  if not request.direction then return nil, "the target Space is not adjacent" end
  local sourceType = hs.spaces.spaceType(request.source)
  local targetType = hs.spaces.spaceType(request.target)
  if not SWIPE_SPACE_TYPES[sourceType] or not SWIPE_SPACE_TYPES[targetType] then return nil, "unsupported Space type" end
  -- App requests verify their destination window before posting.
  if targetType == "user" and not request.app then
    local windows = hs.spaces.windowsForSpace(request.target, false)
    if not windows or #windows == 0 then return nil, "no known windows on the target Space" end
  end

  local naturalScrolling = hs.settings.get("com.apple.swipescrolldirection")
  if naturalScrolling ~= nil and type(naturalScrolling) ~= "boolean" then return nil, "invalid scrolling preference" end
  if not routePointer(hs, request) then return nil, "the pointer is on a different display" end
  local events = gesture.build(
    hs.eventtap.event, request.direction, naturalScrolling ~= false, hs.timer.absoluteTime, motion, machFrequency,
    legacySwipe
  )
  if not events then return nil, "could not build the synthetic swipe" end
  return events
end

function M.new(hs)
  local version = hs.host.operatingSystemVersion()
  local legacySwipe = version.major == 26 and version.minor >= 6
  if not legacySwipe and version.major ~= 27 then return nil end

  local machFrequency
  if not legacySwipe then
    local output, success = hs.execute("/usr/sbin/sysctl -n hw.tbfrequency 2>/dev/null")
    machFrequency = success and math.tointeger(tonumber(output)) or nil
    if machFrequency and machFrequency <= 0 then machFrequency = nil end
  end

  local captured = {}
  local pending
  local queuedDirection
  local motion, speedMenuItems = switchSettings.new(hs, legacySwipe)
  local switch
  local observeAppShortcut

  local function enqueue(request)
    pending = request
    hs.timer.doAfter(0, function() switch(request) end)
  end

  local function start(direction, previous, requireTarget)
    local ok, request = pcall(focusedRequest, hs.spaces, direction)
    if not ok or not request then return false end
    if previous and (request.display ~= previous.display or request.source ~= previous.target) then return false end
    if not request.target then return not requireTarget end
    enqueue(request)
    return true
  end

  local function isCurrent(request, requireFocus)
    if pending ~= request then return false, "request changed" end
    local ok, current, reason, atTarget = pcall(function()
      if request.app then
        local relevant, cause = request.app.isRelevant(requireFocus)
        if not relevant then return false, cause end
      elseif requireFocus and hs.spaces.focusedSpace() ~= request.source then
        return false, "focused Space changed"
      end
      return stillAtSource(hs.spaces, request)
    end)
    if not ok then return false, tostring(current) end
    return current, reason, atTarget
  end

  local function finish(request, result, reason)
    if pending ~= request then return end
    restorePointer(request)
    local direction = queuedDirection
    pending, queuedDirection = nil, nil
    if request.app then
      request.app.report(result, reason)
    elseif reason then
      hs.printf("Space switch: %s", tostring(reason))
    end
    if result ~= "arrived" then return end
    if direction then start(direction, request)
    elseif request.app then pcall(request.app.onArrival) end
  end

  local function waitForTarget(request, onTimeout)
    local deadline = hs.timer.absoluteTime() + TIMEOUT_NS
    local firstSeen
    local function check()
      if pending ~= request then return end
      local now = hs.timer.absoluteTime()
      local active = activeSpace(hs.spaces, request.display)
      if active == request.target then
        firstSeen = firstSeen or now
      else
        firstSeen = nil
        if active and active ~= request.source then return finish(request, "cancelled", "active Space changed") end
      end
      local settled = firstSeen and now - firstSeen >= SETTLE_NS
      -- A settled move can release queued input after app selection changes.
      if settled then return finish(request, "arrived") end
      if not firstSeen and now >= deadline then
        if request.app and not request.app.isSelected() then
          return finish(request, "cancelled", "app selection changed")
        end
        if not active then return finish(request, "cancelled", "active Space unavailable") end
        if onTimeout then return onTimeout() end
        return finish(request, "failed", "Space did not settle")
      end
      hs.timer.doAfter(CHECK_INTERVAL, check)
    end
    hs.timer.doAfter(CHECK_INTERVAL, check)
  end

  local function fallback(request, reason)
    local current, cause = isCurrent(request, true)
    if not current then
      if activeSpace(hs.spaces, request.display) == request.target then return waitForTarget(request) end
      return finish(request, "cancelled", cause)
    end
    request.route, request.fallbackReason = "mission_control", reason
    if request.swipeStartedAt then request.swipeFinishedAt = hs.timer.absoluteTime() end
    if not request.app then hs.printf("Space switch: Mission Control fallback (%s)", reason) end
    local function selectionState()
      local valid, reason, atTarget = isCurrent(request)
      if valid then return "current" end
      if atTarget then return "atTarget" end
      return "cancelled", reason
    end
    local function routeForSelection()
      pcall(routePointer, hs, request)
    end
    local function selectionFinished(status, reason)
      restorePointer(request)
      if status == "pressed" then return waitForTarget(request) end
      if status == "atTarget" or (status == "failed" and activeSpace(hs.spaces, request.display) == request.target) then
        request.route = request.swipeStartedAt and "swipe" or nil
        request.swipeFinishedAt = nil
        return waitForTarget(request)
      end
      finish(request, status, reason)
    end
    local ok, err = pcall(
      missionControl.select, hs, request, selectionState, routeForSelection, selectionFinished, legacySwipe
    )
    if not ok then finish(request, "failed", tostring(err)) end
  end

  switch = function(request)
    local current, cause = isCurrent(request, true)
    if not current then return finish(request, "cancelled", cause) end
    local built, events, reason = pcall(prepareGesture, hs, request, motion, machFrequency, legacySwipe)
    if not built or not events then
      return fallback(request, built and reason or tostring(events))
    end
    if request.app then
      current, cause = isCurrent(request, true)
      if not current then return finish(request, "cancelled", cause) end
    end
    local pointerKnown, onSource = pcall(pointerIsOnSource, hs, request)
    if not pointerKnown or not onSource then
      return fallback(request, pointerKnown and "the pointer moved to a different display" or tostring(onSource))
    end

    request.route, request.swipeStartedAt = "swipe", hs.timer.absoluteTime()
    for _, event in ipairs(events) do
      local posted, err = pcall(event.post, event)
      if not posted then request.postError = request.postError or tostring(err) end
    end
    if request.postError and not request.app then hs.printf("Space switch: %s", request.postError) end
    waitForTarget(request, function()
      -- Use the absolute destination so a late swipe cannot advance twice.
      fallback(request, "synthetic swipe did not reach the target")
    end)
  end

  local function requestDirection(direction, requireTarget)
    if pending then
      queuedDirection = direction
      return true
    end
    return start(direction, nil, requireTarget)
  end

  local function handleShortcut(eventType, key, flags, repeated)
    observeAppShortcut(eventType, key, flags)
    if not DIRECTION_OFFSET[key] then return false end
    if eventType == "keyUp" then
      local wasCaptured = captured[key]
      captured[key] = nil
      return wasCaptured == true
    end
    if eventType ~= "keyDown" then return false end
    if repeated then return captured[key] == true end
    captured[key] = nil
    if not flags.ctrl or flags.cmd or flags.alt or flags.shift then return false end
    if next(hs.eventtap.checkMouseButtons()) then return false end
    if legacySwipe and not usesDefaultSpaceShortcut(hs, key) then return false end

    if not requestDirection(key, legacySwipe) then return false end
    captured[key] = true
    return true
  end

  local trackpadItem = trackpad.new(hs, function()
    local ok, canCapture = pcall(function()
      return focusedRequest(hs.spaces) ~= nil and missionControl.isShowing(hs, legacySwipe) == false
    end)
    return ok and canCapture == true
  end, requestDirection, legacySwipe)

  local appItem
  appItem, observeAppShortcut = apps.new(hs, function() return pending ~= nil end, function(target, app)
    if pending then return app.report("skipped", "another Space switch is in progress") end
    local ok, request, reason = pcall(function()
      local spaces = hs.spaces
      local display = spaces.spaceDisplay(target)
      local source = display and activeSpace(spaces, display)
      if source == target then return nil, "already visible" end
      return requestOnDisplay(spaces, display, source, nil, target)
    end)
    if not ok then return app.report("failed", tostring(request)) end
    if not request then return app.report("skipped", reason or "source or destination Space unavailable") end
    request.app = app
    enqueue(request)
    return request
  end)

  local previousShutdown = hs.shutdownCallback
  hs.shutdownCallback = function()
    restorePointer(pending)
    if previousShutdown then previousShutdown() end
  end

  return handleShortcut, function(refreshMenu)
    local items = speedMenuItems(refreshMenu)
    items[#items + 1] = trackpadItem(refreshMenu)
    items[#items + 1] = appItem(refreshMenu)
    return items
  end
end

return M
