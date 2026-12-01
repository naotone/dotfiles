local M = {}
local RETRY_DELAY, MAX_ATTEMPTS = 0.05, 12

local function appElement(hs, bundleID)
  local app = hs.application.applicationsForBundleID(bundleID)[1]
  return app and hs.axuielement.applicationElement(app)
end

local function children(element)
  return element and element:attributeValue("AXChildren")
end

local function childWithID(elements, identifier)
  for _, item in ipairs(elements or {}) do
    if item:attributeValue("AXIdentifier") == identifier then return item end
  end
end

local function hasGroup(element, identifier)
  if not element then return nil end
  local elements, err = element:attributeValue("AXChildren")
  if err then return nil end
  return childWithID(elements, identifier) ~= nil
end

function M.isShowing(hs)
  local showing = hasGroup(appElement(hs, "com.apple.WindowManager"), "mc.display")
  if showing ~= nil then return showing end
  return hasGroup(appElement(hs, "com.apple.dock"), "mc")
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

local function spaceButton(manager, screen, request)
  local display
  for _, element in ipairs(children(manager) or {}) do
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

function M.select(hs, request, isCurrent, done)
  local manager = appElement(hs, "com.apple.WindowManager")
  local screen = hs.screen.find(request.display)
  local sawDisplay = hasGroup(manager, "mc.display")
  local dock = not sawDisplay and appElement(hs, "com.apple.dock")
  local dockWasShowing = hasGroup(dock, "mc")
  if not manager or not screen or screen:getUUID() ~= request.display
      or (sawDisplay == nil and dockWasShowing == nil) then
    return done(false, "Mission Control is unavailable")
  end

  local openedHere = false
  local openDelay = hs.spaces.MCwaitTime or 0.3
  local function finish(success, reason)
    if openedHere then
      pcall(function()
        -- Dock can expose its stub before WindowManager publishes the first display.
        local showing = hasGroup(manager, "mc.display")
        if showing or (not sawDisplay and dockWasShowing == false and hasGroup(dock, "mc")) then
          hs.spaces.toggleMissionControl()
        end
      end)
    end
    done(success, reason)
  end

  local function pressTarget()
    local button = spaceButton(manager, screen, request)
    if not button then return "wait" end
    if not isCurrent() then return "cancel" end
    local pressed, err = button:performAction("AXPress")
    if pressed then return "pressed" end
    return "failed", err or "Mission Control rejected the Space selection"
  end

  local function waitForDismissal(remaining, canRetry)
    local ok, showing = pcall(hasGroup, manager, "mc.display")
    if ok and showing == false then return done(true) end
    if remaining > 0 then
      return hs.timer.doAfter(RETRY_DELAY, function() waitForDismissal(remaining - 1, canRetry) end)
    end
    if canRetry and ok and showing then
      local checked, status = pcall(pressTarget)
      if checked and status == "pressed" then return waitForDismissal(MAX_ATTEMPTS, false) end
    end
    finish(true)
  end

  local attempts = 0
  local function selectWhenReady()
    local ok, status, reason = pcall(function()
      if not isCurrent() then return "cancel" end
      local showing = hasGroup(manager, "mc.display")
      if showing == false and sawDisplay then return "cancel" end
      if not showing and not sawDisplay and not openedHere then
        dockWasShowing = hasGroup(dock, "mc")
        if showing == nil and dockWasShowing ~= false then return "wait" end
        hs.spaces.toggleMissionControl()
        openedHere = true
        return "opened"
      end
      if not showing then return "wait" end
      sawDisplay = true

      return pressTarget()
    end)
    if not ok then
      finish(false, status)
    elseif status == "opened" then
      hs.timer.doAfter(openDelay, selectWhenReady)
    elseif status == "wait" then
      attempts = attempts + 1
      if attempts >= MAX_ATTEMPTS then return finish(false, "Mission Control did not expose the expected Spaces") end
      hs.timer.doAfter(RETRY_DELAY, selectWhenReady)
    elseif status == "pressed" and openedHere then
      -- AXPress can be accepted while the overview remains on screen.
      waitForDismissal(MAX_ATTEMPTS, true)
    else
      finish(status == "pressed", reason)
    end
  end

  if not sawDisplay and dockWasShowing then
    -- An overview may already be opening, before its display controls exist.
    hs.timer.doAfter(openDelay, selectWhenReady)
  else
    selectWhenReady()
  end
end

return M
