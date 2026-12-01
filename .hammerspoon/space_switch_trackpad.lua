local gesture = require("space_switch_gesture")

local M = {}
local BEGAN, CHANGED, ENDED, CANCELLED = 1, 2, 4, 8
local TRACKPAD_SETTING = "dotfiles.spaceSwitchTrackpad"

function M.new(hs, canCapture, requestDirection, legacySwipe)
  local enabled = false
  local tap
  local tracking = false
  local progress

  local function handle(event)
    if (not enabled and not tracking) or gesture.isSynthetic(event) then return false end
    if event:getType() == gesture.companionType then return tracking end

    local phase = gesture.horizontalPhase(event)
    if phase == BEGAN then
      progress = nil
      tracking = enabled and canCapture() and gesture.swipeAmount(event) ~= nil
      return tracking
    end
    if not phase then
      tracking, progress = false, nil
      return false
    end
    if not tracking then return false end
    if phase == CHANGED then
      local amount = gesture.swipeAmount(event)
      if amount then progress = amount end
    elseif phase == ENDED then
      local amount = progress or gesture.swipeAmount(event, true)
      tracking, progress = false, nil
      local terminal
      if not legacySwipe then
        -- Let the physical end close Dock's gesture without committing a second move.
        terminal = gesture.neutralEnd(hs.eventtap.event, event)
        if not terminal then return false end
      end
      if enabled and amount and amount ~= 0 then
        local direction = amount > 0 and "right" or "left"
        if not requestDirection(direction) then return false end
      end
      return true, terminal and {terminal}
    elseif phase == CANCELLED then
      tracking, progress = false, nil
    end
    return true
  end

  local function start()
    if not tap then tap = hs.eventtap.new({gesture.companionType, gesture.swipeType}, handle) end
    tap:start()
    enabled = tap:isEnabled()
    if not enabled then hs.printf("Space switch: could not start the trackpad event tap") end
  end

  if hs.settings.get(TRACKPAD_SETTING) == true then start() end

  return function(refreshMenu)
    return {
      title = "Trackpad Swipes",
      checked = enabled,
      fn = function()
        if enabled then
          enabled = false
        else
          start()
        end
        hs.settings.set(TRACKPAD_SETTING, enabled)
        refreshMenu()
      end,
    }
  end
end

return M
