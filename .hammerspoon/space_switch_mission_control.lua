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

local function isShowing(dock)
  if not dock then return nil end
  local elements, err = dock:attributeValue("AXChildren")
  if err then return nil end
  return childWithID(elements, "mc") ~= nil
end

function M.isShowing(hs)
  return isShowing(appElement(hs, "com.apple.dock"))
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
  -- macOS 27 keeps the visibility stub in Dock and publishes the controls in WindowManager.
  local dock = appElement(hs, "com.apple.dock")
  local manager = appElement(hs, "com.apple.WindowManager")
  local screen = hs.screen.find(request.display)
  local visible = isShowing(dock)
  if not manager or not screen or screen:getUUID() ~= request.display or visible == nil then
    return done(false, "Mission Control is unavailable")
  end

  local openedHere = not visible
  local function finish(success, reason)
    if not success and openedHere then
      pcall(function()
        if isShowing(dock) then hs.spaces.toggleMissionControl() end
      end)
    end
    done(success, reason)
  end

  local attempts = 0
  local function selectWhenReady()
    local ok, status, reason = pcall(function()
      if not isCurrent() then return "cancel" end
      local showing = isShowing(dock)
      if showing == false and visible then return "cancel" end
      if not showing then return "wait" end
      visible = true

      local button = spaceButton(manager, screen, request)
      if not button then return "wait" end
      if not isCurrent() then return "cancel" end
      local pressed, err = button:performAction("AXPress")
      if pressed then return "pressed" end
      return "failed", err or "Mission Control rejected the Space selection"
    end)
    attempts = attempts + 1
    if not ok then
      finish(false, status)
    elseif status == "wait" and attempts < MAX_ATTEMPTS then
      hs.timer.doAfter(RETRY_DELAY, selectWhenReady)
    elseif status == "wait" then
      finish(false, "Mission Control did not expose the expected Spaces")
    else
      finish(status == "pressed", reason)
    end
  end

  if openedHere then
    hs.spaces.toggleMissionControl()
    hs.timer.doAfter(hs.spaces.MCwaitTime or 0.3, selectWhenReady)
  else
    selectWhenReady()
  end
end

return M
