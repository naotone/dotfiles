local M = {}
local RETRY_DELAY, MAX_ATTEMPTS = 0.05, 12
local OVERVIEW_LAYER = 19

local function appElement(hs, bundleID)
  local app = hs.application.applicationsForBundleID(bundleID)[1]
  return app and hs.axuielement.applicationElement(app)
end

local function children(element)
  return element and element:attributeValue("AXChildren")
end

local function childWithID(elements, identifier)
  local readError
  for _, item in ipairs(elements or {}) do
    local value, err = item:attributeValue("AXIdentifier")
    if value == identifier then return item end
    readError = readError or err
  end
  return nil, readError
end

local function hasGroup(element, identifier)
  if not element then return nil end
  local ok, present = pcall(function()
    local elements, err = element:attributeValue("AXChildren")
    if err then return nil end
    local group, readError = childWithID(elements, identifier)
    if not readError then return group ~= nil end
  end)
  if ok then return present end
end

local function overviewWindow(hs, manager)
  if not manager then return nil end
  local identified, pid = pcall(manager.pid, manager)
  if not identified or not pid then return nil end
  local ok, windows = pcall(hs.window.list, true)
  if not ok or type(windows) ~= "table" or not next(windows) then return nil end
  -- macOS 27 puts the overview backdrop in WindowManager's window layer 19.
  for _, window in ipairs(windows) do
    if window.kCGWindowOwnerPID == pid and window.kCGWindowLayer == OVERVIEW_LAYER then return true end
  end
  return false
end

local function overviewShowing(hs, manager, displays, dockShowing)
  local visible = overviewWindow(hs, manager)
  if visible ~= nil then return visible end
  if dockShowing ~= nil then return dockShowing end
  return displays
end

function M.isShowing(hs, legacySwipe)
  if legacySwipe then return hasGroup(appElement(hs, "com.apple.dock"), "mc") end
  local manager = appElement(hs, "com.apple.WindowManager")
  local displays = hasGroup(manager, "mc.display")
  if displays then return true end
  local dockShowing = hasGroup(appElement(hs, "com.apple.dock"), "mc")
  if displays == false and dockShowing == false then return false end
  return overviewShowing(hs, manager, displays, dockShowing)
end

local function matchesDisplay(element, screen)
  local displayID = element:attributeValue("AXDisplayID")
  if displayID then return displayID == screen:id() end
  local frame = element:attributeValue("AXFrame")
  if not frame then
    local position = element:attributeValue("AXPosition")
    local size = element:attributeValue("AXSize")
    if not position or not size then return false end
    frame = {x = position.x, y = position.y, w = size.w, h = size.h}
  end
  local screenFrame = screen:fullFrame()
  return frame and frame.x == screenFrame.x and frame.y == screenFrame.y
    and frame.w == screenFrame.w and frame.h == screenFrame.h
end

local function spaceButton(overview, screen, request)
  local display
  for _, element in ipairs(children(overview) or {}) do
    if element:attributeValue("AXIdentifier") == "mc.display" and matchesDisplay(element, screen) then
      if display then return nil end
      display = element
    end
  end
  local spaces = childWithID(children(display), "mc.spaces")
  local buttons = children(childWithID(children(spaces), "mc.spaces.list"))
  if buttons and #buttons == request.spaceCount then
    local button = buttons[request.targetIndex]
    if button and button:attributeValue("AXRole") == "AXButton" then return button end
  end
end

function M.select(hs, request, selectionState, routePointer, done, legacySwipe)
  local dock = appElement(hs, "com.apple.dock")
  local manager = not legacySwipe and appElement(hs, "com.apple.WindowManager")
  local screen = hs.screen.find(request.display)
  if not (manager or (legacySwipe and dock)) or not screen or screen:getUUID() ~= request.display then
    return done("failed", "Mission Control is unavailable")
  end

  local function controlsShowing()
    if legacySwipe then return hasGroup(dock, "mc") end
    return hasGroup(manager, "mc.display")
  end

  local sawDisplay, dockWasShowing
  local openedHere = false
  local openDelay = hs.spaces.MCwaitTime or 0.3
  local function finish(status, reason, remaining)
    if not openedHere then return done(status, reason) end
    local controls = controlsShowing()
    local showing = controls
    if not controls then
      showing = overviewWindow(hs, manager)
      remaining = remaining or MAX_ATTEMPTS
      if showing == nil and controls == nil and remaining > 0 then
        return hs.timer.doAfter(RETRY_DELAY, function() finish(status, reason, remaining - 1) end)
      end
      if showing == nil and (controls == nil or not sawDisplay) and dockWasShowing == false then
        showing = hasGroup(dock, "mc")
      end
    end
    if showing then
      local ok, err = pcall(hs.spaces.toggleMissionControl)
      if not ok then return done("failed", tostring(err)) end
    end
    done(status, reason)
  end

  local function pressTarget()
    local overview = manager
    if legacySwipe then overview = childWithID(children(dock), "mc") end
    local button = spaceButton(overview, screen, request)
    if not button then return "wait" end
    local state, reason = selectionState()
    if state ~= "current" then return state, reason end
    routePointer()
    local pressed, err = button:performAction("AXPress")
    if pressed then return "pressed" end
    return "failed", err or "Mission Control rejected the Space selection"
  end

  local function waitForDismissal(remaining, canRetry)
    local state, reason = selectionState()
    if state == "cancelled" then return finish(state, reason) end
    local showing = controlsShowing()
    if showing == false then return done("pressed") end
    if remaining > 0 then
      return hs.timer.doAfter(RETRY_DELAY, function() waitForDismissal(remaining - 1, canRetry) end)
    end
    if canRetry and state == "current" and showing then
      local ok, status, reason = pcall(pressTarget)
      if not ok then return finish("failed", status) end
      if status == "cancelled" or status == "failed" then return finish(status, reason) end
      if status == "pressed" then return waitForDismissal(MAX_ATTEMPTS, false) end
    end
    finish("pressed")
  end

  local attempts = 0
  local function selectWhenReady()
    local ok, status, reason = pcall(function()
      local state, reason = selectionState()
      if state ~= "current" then return state, reason end
      local showing = controlsShowing()
      if showing == false and sawDisplay then return "cancelled", "Mission Control closed" end
      if not showing then return "wait" end
      sawDisplay = true

      return pressTarget()
    end)
    if not ok then
      finish("failed", status)
    elseif status == "wait" then
      attempts = attempts + 1
      if attempts >= MAX_ATTEMPTS then return finish("failed", "Mission Control did not expose the expected Spaces") end
      hs.timer.doAfter(RETRY_DELAY, selectWhenReady)
    elseif status == "pressed" and openedHere then
      -- AXPress can be accepted while the overview remains on screen.
      waitForDismissal(MAX_ATTEMPTS, true)
    else
      finish(status, reason)
    end
  end

  local function begin(remaining)
    local state, reason = selectionState()
    if state ~= "current" then return finish(state, reason) end
    sawDisplay = controlsShowing()
    if sawDisplay then return selectWhenReady() end
    dockWasShowing = hasGroup(dock, "mc")
    local showing = overviewShowing(hs, manager, sawDisplay, dockWasShowing)
    if showing == nil then return finish("failed", "Mission Control visibility is unavailable") end
    if not showing then
      -- Dock can report an opening overview before its windows or controls appear.
      if dockWasShowing and remaining > 0 then
        local delay = remaining == MAX_ATTEMPTS and openDelay or RETRY_DELAY
        return hs.timer.doAfter(delay, function() begin(remaining - 1) end)
      end
      routePointer()
      local ok, err = pcall(hs.spaces.toggleMissionControl)
      if not ok then return finish("failed", tostring(err)) end
      openedHere = true
    end
    hs.timer.doAfter(openDelay, selectWhenReady)
  end
  begin(MAX_ATTEMPTS)
end

return M
