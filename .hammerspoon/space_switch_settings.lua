local M = {}

local SPEED_PRESETS = {
  {title = "Instant", velocity = 9999},
  {title = "Fast", velocity = 80},
  {title = "Balanced", velocity = 60},
  {title = "Smooth", velocity = 40},
}
local VELOCITY = {key = "dotfiles.spaceSwitchVelocity", default = SPEED_PRESETS[1].velocity, min = 1, max = 32767}

local function inRange(value, field)
  return type(value) == "number" and value >= field.min and value <= field.max
end

function M.new(hs, legacySwipe)
  local fields = {
    velocity = VELOCITY,
    progress = {
      key = "dotfiles.spaceSwitchProgress",
      default = legacySwipe and 0.0001 or 0.1,
      min = legacySwipe and 0.0001 or 0.03,
      max = 1,
    },
  }
  local motion = {}
  for name, field in pairs(fields) do
    local value = hs.settings.get(field.key)
    motion[name] = inRange(value, field) and value or field.default
  end

  local function menuItems(refreshMenu)
    local function save(name, value)
      hs.settings.set(fields[name].key, value)
      motion[name] = value
      refreshMenu()
    end

    local function customItem(name, title, checked)
      local field = fields[name]
      local current = tostring(motion[name])
      local range = ("Enter a number from %s to %s."):format(field.min, field.max)
      return {
        title = ("%s (%s)…"):format(title, current),
        checked = checked,
        fn = function()
          local button, text = hs.dialog.textPrompt(title, range, current, "Apply", "Cancel")
          if button ~= "Apply" then return end
          local value = tonumber(text)
          if inRange(value, field) then
            save(name, value)
          else
            hs.dialog.blockAlert("Invalid value", range)
          end
        end,
      }
    end

    local items = {}
    local matchesPreset = false
    for index, preset in ipairs(SPEED_PRESETS) do
      local selected = motion.velocity == preset.velocity
      matchesPreset = matchesPreset or selected
      items[index] = {
        title = preset.title,
        checked = selected,
        fn = function() save("velocity", preset.velocity) end,
      }
    end
    items[#items + 1] = customItem("velocity", "Custom Velocity", not matchesPreset)
    items[#items + 1] = {title = "-"}

    local defaultProgress = fields.progress.default
    items[#items + 1] = {
      title = "Swipe Progress",
      menu = {
        {
          title = ("Default (%s)"):format(defaultProgress),
          checked = motion.progress == defaultProgress,
          fn = function() save("progress", defaultProgress) end,
        },
        customItem("progress", "Custom", motion.progress ~= defaultProgress),
      },
    }
    return items
  end

  return motion, menuItems
end

return M
