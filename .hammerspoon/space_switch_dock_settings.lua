local M = {}
local BACKUP_KEY = "dotfiles.spaceSwitchAppPreferences"
local PREFERENCES = {
  {domain = "-g", key = "AppleSpacesSwitchOnActivate"},
  {domain = "com.apple.dock", key = "workspaces-auto-swoosh"},
}

local function read(hs, pref)
  local output, success = hs.execute("/usr/bin/defaults export " .. pref.domain .. " - 2>/dev/null")
  local values = success and hs.plist.readString(output)
  if type(values) ~= "table" then return nil end
  local value = values[pref.key]
  if value == nil then return "missing" end
  if type(value) == "boolean" then return tostring(value) end
end

local function write(hs, pref, value)
  local setting = pref.domain .. " " .. pref.key
  local command = value == "missing" and "delete " .. setting or "write " .. setting .. " -bool " .. value
  local _, success = hs.execute("/usr/bin/defaults " .. command .. " 2>/dev/null")
  return success and read(hs, pref) == value
end

local function restart(hs)
  local _, success = hs.execute("/usr/bin/killall Dock 2>/dev/null")
  return success or not hs.application.applicationsForBundleID("com.apple.dock")[1]
end

function M.restore(hs)
  local backup = hs.settings.get(BACKUP_KEY)
  if type(backup) ~= "table" then return true end
  local restored = true
  for _, pref in ipairs(PREFERENCES) do
    local original = backup[pref.key]
    if original == "missing" or original == "true" then
      local current = read(hs, pref)
      if not current or (current == "false" and not write(hs, pref, original)) then restored = false end
    end
  end
  if restored and restart(hs) then
    hs.settings.set(BACKUP_KEY, nil)
    return true
  end
  return false
end

function M.suppress(hs)
  local saved = hs.settings.get(BACKUP_KEY)
  local backup = type(saved) == "table" and saved or {}
  local changes = {}
  for _, pref in ipairs(PREFERENCES) do
    local current = read(hs, pref)
    if not current then return false end
    if current ~= "false" then
      backup[pref.key] = current
      changes[#changes + 1] = pref
    end
  end
  if not next(backup) then return true end

  hs.settings.set(BACKUP_KEY, backup)
  for _, pref in ipairs(changes) do
    if not write(hs, pref, "false") then return false end
  end
  return restart(hs)
end

return M
