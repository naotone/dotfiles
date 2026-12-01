local dockSettings = require("space_switch_dock_settings")

local M = {}
local ENABLED_KEY = "dotfiles.spaceSwitchAppFollow"
local ACTIVATION_DELAY, SPACE_QUIET_NS = 0.05, 300 * 1000000
local COMMAND_TAB_NS, SWITCH_WAIT_NS = 250 * 1000000, 2500 * 1000000

local function prepareHelper(hs, done)
  local source = hs.configdir .. "/space_switch_windows.swift"
  local ok, digest = pcall(hs.hash.forFile, "SHA256", source)
  if not ok or not digest then return done(nil, "Swift source is unavailable") end
  local binary = hs.fs.temporaryDirectory() .. "/dotfiles-space-window-ids-" .. digest
  local file = hs.fs.symlinkAttributes(binary)
  if file and file.mode == "file" and file.permissions:sub(3, 3) == "x" then return done(binary) end

  local temporary = binary .. "." .. hs.processInfo.processID .. "." .. hs.timer.absoluteTime()
  local task = hs.task.new("/usr/bin/swiftc", function(code, _, stderr)
    if code == 0 and os.rename(temporary, binary) then return done(binary) end
    os.remove(temporary)
    done(nil, "Swift helper could not be built: " .. (stderr or ""))
  end, {"-parse-as-library", "-O", "-o", temporary, source})
  if task and task:start() then return task end
  done(nil, "Swift compiler could not be started")
end

local function appDestination(hs, app, windowIDs)
  local active = hs.spaces.activeSpaces()
  if type(active) ~= "table" or not next(active) then return nil, nil, "active Spaces unavailable" end
  local visible = {}
  for _, space in pairs(active) do visible[space] = true end

  local candidates, windowSpace = {}, {}
  for _, window in ipairs(windowIDs) do
    if type(window) ~= "number" or window < 1 or window % 1 ~= 0 then
      return nil, nil, "invalid application window list"
    end
    local spaces = hs.spaces.windowSpaces(window)
    if not spaces then return nil, nil, "window Space membership unavailable" end
    for _, space in ipairs(spaces) do
      if visible[space] then return nil, nil, "already visible" end
      candidates[space] = candidates[space] or window
    end
    if #spaces == 1 then windowSpace[window] = spaces[1] end
  end

  local target, candidate = next(candidates)
  if not target then return nil, nil, "no app windows with known Spaces" end
  local ok, focused = pcall(function()
    local window = app:focusedWindow()
    return window and window:id()
  end)
  if ok and focused and windowSpace[focused] then return windowSpace[focused], focused end
  if not next(candidates, target) then return target, candidate end
  return nil, nil, "multiple destination Spaces"
end

local function milliseconds(startedAt, finishedAt)
  if not startedAt or not finishedAt then return "-" end
  return string.format("%.1f", (finishedAt - startedAt) / 1000000)
end

local function quoteLogValue(value)
  return string.format("%q", (value:gsub("[\r\n]", " ")))
end

function M.new(hs, isSwitching, requestSpace)
  local enabled, build, helper
  local appWatcher, spaceWatcher
  local selection, lookup
  local lastSpaceChange = -math.huge
  local commandTabHeld, commandTabReleased
  local restoreFailed = false
  local refreshMenu

  local function report(activation, result, reason)
    if activation.reported then return end
    activation.reported = true
    local now = hs.timer.absoluteTime()
    local request = activation.request or {}
    activation.request = nil
    local detail = request.fallbackReason and " fallback_reason=" .. quoteLogValue(request.fallbackReason) or ""
    if request.postError then detail = detail .. " post_error=" .. quoteLogValue(request.postError) end
    local lookupStarted = activation.lookupStartedAt
    hs.printf(
      "Space switch: app pid=%d attempted=%s route=%s result=%s reason=%s "
        .. "lookup_wait_ms=%s lookup_ms=%s swipe_ms=%s elapsed_ms=%s%s",
      activation.pid, tostring(request.swipeStartedAt ~= nil), request.route or "none",
      result, quoteLogValue(reason or "target Space observed"), milliseconds(activation.at, lookupStarted),
      milliseconds(lookupStarted, activation.lookupFinishedAt or now),
      milliseconds(request.swipeStartedAt, request.swipeFinishedAt or now), milliseconds(activation.at, now), detail
    )
  end

  local function discardSelection(reason)
    local previous, task = selection, lookup
    selection, lookup = nil, nil
    if task then task:terminate() end
    if previous then report(previous, "cancelled", reason) end
  end

  local function stop()
    enabled = false
    commandTabHeld, commandTabReleased = nil, nil
    lastSpaceChange = -math.huge
    discardSelection("app follow stopped")
    if appWatcher then appWatcher:stop() end
    if spaceWatcher then spaceWatcher:stop() end
    appWatcher, spaceWatcher = nil, nil
  end

  local function restore()
    restoreFailed = not dockSettings.restore(hs)
    if restoreFailed then hs.printf("Space switch: could not restore the app Space preferences") end
  end

  local function fail(message)
    stop()
    hs.settings.set(ENABLED_KEY, false)
    restore()
    if message then hs.printf("Space switch: %s", message) end
    if refreshMenu then refreshMenu() end
  end

  local function onActivation(_, event, app)
    if not enabled or event ~= hs.application.watcher.activated or not app or app:kind() ~= 1
        or app:bundleID() == hs.processInfo.bundleID then return end
    local pid = app:pid()
    if not pid or pid < 1 then return end
    local now = hs.timer.absoluteTime()
    local explicit = commandTabHeld or (commandTabReleased and now - commandTabReleased < COMMAND_TAB_NS)
    commandTabHeld, commandTabReleased = nil, nil
    local selected = {pid = pid, explicit = explicit, at = now}
    if selection and selection.pid ~= pid then discardSelection("app selection changed") end
    if not explicit and now - lastSpaceChange < SPACE_QUIET_NS then
      return report(selected, "skipped", "recent Space change")
    end
    if not explicit and isSwitching() then return report(selected, "skipped", "another Space switch is in progress") end

    discardSelection("new activation of the same app")
    selection = selected
    local deadline = now + SWITCH_WAIT_NS
    local function isSelected()
      return selection == selected
    end
    local function remainsFrontmost()
      local frontmost = hs.application.frontmostApplication()
      return frontmost and frontmost:pid() == pid
    end
    local function deferWhileSwitching(resume)
      if not isSwitching() then return false end
      if explicit and hs.timer.absoluteTime() < deadline then
        hs.timer.doAfter(ACTIVATION_DELAY, resume)
      else
        report(selected, "skipped", "another Space switch is in progress")
      end
      return true
    end
    local function failLookup(reason)
      report(selected, "failed", reason)
      fail()
    end
    local function resolve()
      if not isSelected() or deferWhileSwitching(resolve) then return end
      if not remainsFrontmost() then return report(selected, "cancelled", "app selection changed") end
      selected.lookupStartedAt, selected.lookupFinishedAt = hs.timer.absoluteTime(), nil
      local task
      task = hs.task.new(helper, function(code, stdout)
        if not isSelected() or lookup ~= task then return end
        lookup = nil
        selected.lookupFinishedAt = hs.timer.absoluteTime()
        if deferWhileSwitching(resolve) then return end
        if not remainsFrontmost() then return report(selected, "cancelled", "app selection changed") end
        if code ~= 0 then return failLookup("could not get application windows") end
        local decoded, windowIDs = pcall(hs.json.decode, stdout)
        if not decoded or type(windowIDs) ~= "table" then return failLookup("invalid application window list") end
        local ok, target, window, reason = pcall(appDestination, hs, app, windowIDs)
        if not ok then return report(selected, "failed", tostring(target)) end
        if not target then return report(selected, "skipped", reason) end

        local function isRelevant(requireFrontmost)
          if not isSelected() then return false, "app selection changed" end
          local frontmost = hs.application.frontmostApplication()
          if (requireFrontmost or (frontmost and frontmost:kind() == 1))
              and (not frontmost or frontmost:pid() ~= pid) then return false, "app selection changed" end
          local spaces = hs.spaces.windowSpaces(window)
          if not spaces then return false, "target window Space unavailable" end
          for _, space in ipairs(spaces) do
            if space == target then return true end
          end
          return false, "target window left its Space"
        end
        local function onArrival()
          if not isRelevant(true) then return end
          local win = hs.window.get(window)
          local owner = win and win:application()
          if owner and owner:pid() == pid and remainsFrontmost() then win:focus() end
        end
        selected.request = requestSpace(target, {
          isSelected = isSelected,
          isRelevant = isRelevant,
          onArrival = onArrival,
          report = function(result, cause) report(selected, result, cause) end,
        })
      end, {tostring(pid)})
      if not task or not task:start() then return failLookup("Swift helper could not be started") end
      lookup = task
    end
    hs.timer.doAfter(ACTIVATION_DELAY, resolve)
  end

  local function enable()
    if not hs.accessibilityState(false) then return fail("Accessibility permission is required for app Space follow") end
    build = prepareHelper(hs, function(path, err)
      build = nil
      if not path then return fail(err) end
      helper = path
      local started = pcall(function()
        appWatcher = hs.application.watcher.new(onActivation)
        spaceWatcher = hs.spaces.watcher.new(function()
          lastSpaceChange = hs.timer.absoluteTime()
          if not isSwitching() and selection and not selection.explicit then
            discardSelection("Space changed during app lookup")
          end
        end)
        appWatcher:start()
        spaceWatcher:start()
      end)
      if not started then return fail("could not watch app and Space changes") end
      if not dockSettings.suppress(hs) then return fail("could not change the app Space preferences") end
      enabled = true
      restoreFailed = false
      hs.settings.set(ENABLED_KEY, true)
      if refreshMenu then refreshMenu() end
    end)
  end

  local previousShutdown = hs.shutdownCallback
  hs.shutdownCallback = function()
    if build then build:terminate() end
    stop()
    restore()
    if previousShutdown then previousShutdown() end
  end

  if hs.settings.get(ENABLED_KEY) == true then enable() else restore() end

  local function observeShortcut(eventType, key, flags)
    if not enabled then return end
    if eventType == "keyDown" and key == "tab" and flags.cmd and not flags.ctrl and not flags.alt then
      commandTabHeld, commandTabReleased = true, nil
    elseif eventType == "keyDown" and key == "escape" then
      commandTabHeld, commandTabReleased = nil, nil
    elseif commandTabHeld and eventType == "flagsChanged" and not flags.cmd then
      commandTabHeld, commandTabReleased = nil, hs.timer.absoluteTime()
    end
  end

  return function(refresh)
    refreshMenu = refresh
    return {
      title = restoreFailed and "Restore App Space Preferences" or "Follow Activated Apps",
      checked = enabled == true,
      disabled = build ~= nil,
      fn = function()
        if restoreFailed then
          restore()
        elseif enabled then
          stop()
          hs.settings.set(ENABLED_KEY, false)
          restore()
        elseif not build then
          enable()
        end
        refresh()
      end,
    }
  end, observeShortcut
end

return M
