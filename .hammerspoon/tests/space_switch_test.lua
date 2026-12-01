package.path = ".hammerspoon/?.lua;" .. package.path

local spaceSwitch = require("space_switch")

local function node(identifier, children, attributes)
  attributes = attributes or {}
  attributes.AXIdentifier = identifier
  attributes.AXChildren = children
  return {
    attributeValue = function(_, key) return attributes[key] end,
  }
end

local function newRuntime(version, minor)
  local runtime = {
    focus = 22, pointer = 22, order = {21, 22, 23}, posts = {}, pressed = {},
    clock = 0, timers = {}, toggles = 0, logs = {}, decodeCount = 0,
    otherFocus = 12, appSettings = {}, tasks = {}, restarts = 0, writes = {}, windowSpaces = {},
    windowOwners = {}, pointerWarps = {},
    symbolicHotkeys = {},
    preferences = { ["-g"] = {}, ["com.apple.dock"] = {} },
  }
  local screen = {
    id = function() return 9 end,
    getUUID = function() return "focused-display" end,
    fullFrame = function() return {x = 100, y = 0, w = 1600, h = 900} end,
  }
  local otherScreen = {
    id = function() return 99 end,
    getUUID = function() return "other-display" end,
    fullFrame = function() return {x = -1600, y = -200, w = 1600, h = 900} end,
  }
  local function pointerScreen()
    return runtime.pointer <= 14 and otherScreen or screen
  end
  function runtime.movePointer(x, y)
    runtime.pointerPosition = {x = x, y = y}
    runtime.pointer = x < 0 and runtime.otherFocus or (runtime.active or runtime.focus)
  end
  local function makeDisplay(display, order)
    local buttons = {}
    for index, id in ipairs(order) do
      local button = node(nil, nil, {AXRole = "AXButton"})
      function button:performAction(action)
        assert(action == "AXPress")
        table.insert(runtime.pressed, id)
        if runtime.rejectPressAt == #runtime.pressed then
          runtime.managerReadErrors = runtime.readErrorsAfterRejection
          if runtime.loseControlsOnRejection then runtime.partialTree = true end
          if runtime.dismissOnRejection then runtime.open, runtime.staleDockStub = false, true end
          return nil, "Space selection rejected"
        end
        if runtime.ignoredPresses and #runtime.pressed <= runtime.ignoredPresses then return self end
        if runtime.pressRequiresPointer and display ~= pointerScreen() then return self end
        if display == otherScreen then runtime.otherFocus = id else runtime.focus = id end
        if not runtime.keepOverview then runtime.open = false end
        return self
      end
      buttons[index] = button
    end
    return node("mc.display", {node("mc.spaces", {node("mc.spaces.list", buttons)})}, {
      AXDisplayID = not runtime.frameOnly and display:id() or nil, AXFrame = display:fullFrame(),
    })
  end
  local dock = {}
  local function dockShowsOverview()
    return runtime.staleDockStub or (runtime.open and not runtime.missingDockStub)
  end
  function dock:attributeValue(key)
    assert(key == "AXChildren")
    if not runtime.open and runtime.noDockChildren then return nil end
    if version == 26 and dockShowsOverview() then
      return {node("mc", {makeDisplay(screen, runtime.order)})}
    end
    return dockShowsOverview() and {node("mc")} or {}
  end
  local windowManager = {}
  function windowManager:pid() return 110 end
  function windowManager:attributeValue(key)
    assert(key == "AXChildren")
    if (runtime.managerReadErrors or 0) > 0 then
      runtime.managerReadErrors = runtime.managerReadErrors - 1
      if runtime.childReadError then return {{attributeValue = function() return nil, "Messaging failure" end}} end
      return nil, "Messaging failure"
    end
    if not runtime.open and runtime.noClosedManagerChildren then return nil, runtime.closedManagerError end
    if not runtime.open or runtime.partialTree then return {} end
    return {
      makeDisplay(otherScreen, {12, 13, 14}),
      makeDisplay(screen, runtime.thumbnailOrder or runtime.order),
    }
  end

  local function makeEvent()
    local event = {fields = {}, createdOn = pointerScreen():id()}
    function event:setProperty(field, value)
      self.fields[field] = value
      return self
    end
    function event:getProperty(field) return self.fields[field] or 0 end
    function event:getType() return self:getProperty(55) end
    function event:timestamp(value)
      if value then
        self.time = value
        return self
      end
      return self.time or 0
    end
    function event:asData()
      if runtime.badFormat then return string.pack(">I4", 3) end
      if self.data then return self.data end
      local bytes = {string.pack(">I4", 2)}
      for _, field in ipairs({55, 110, 123, 132}) do
        bytes[#bytes + 1] = string.pack(">I2I2I4", 1, 0x4000 + field, self.fields[field] or 0)
      end
      for _, field in ipairs({124, 125, 129, 130}) do
        bytes[#bytes + 1] = string.pack(">I2I2f", 1, 0xc000 + field, self.fields[field] or 0)
      end
      for _, field in ipairs({134, 138}) do
        if self.fields[field] then bytes[#bytes + 1] = string.pack(">I2I2I4", 1, 0x4000 + field, self.fields[field]) end
      end
      if self.fields[169] then bytes[#bytes + 1] = string.pack(">I2I2I8", 1, 169, self.fields[169]) end
      if self.hidPayload then
        bytes[#bytes + 1] = string.pack(">I2I2", #self.hidPayload, 4205) .. self.hidPayload
      end
      return table.concat(bytes)
    end
    function event:post()
      self.postedOn = pointerScreen():id()
      runtime.postCalls = (runtime.postCalls or 0) + 1
      if runtime.postCalls == runtime.failPostAt then error("simulated post failure\nwhile posting") end
      table.insert(runtime.posts, self)
    end
    return event
  end
  local api = {
    configdir = "/test/.hammerspoon",
    hash = {forFile = function(_, path)
      assert(path == "/test/.hammerspoon/space_switch_windows.swift")
      return "abcdef"
    end},
    fs = {
      temporaryDirectory = function() return "/test/tmp" end,
      symlinkAttributes = function()
        if not runtime.missingHelper then return {mode = "file", permissions = "rwx------"} end
      end,
    },
    processInfo = {processID = 100, bundleID = "org.hammerspoon.Hammerspoon"},
    accessibilityState = function() return not runtime.noAccessibility end,
    task = {new = function(path, callback, args)
      local task = {path = path, callback = callback, args = args}
      function task:start() table.insert(runtime.tasks, self); return self end
      function task:terminate() self.terminated = true; return self end
      return task
    end},
    json = {decode = function(value) return value end},
    plist = {
      read = function(path)
        assert(path == "~/Library/Preferences/com.apple.symbolichotkeys.plist")
        if runtime.unreadableHotkeys then return nil end
        return {AppleSymbolicHotKeys = runtime.symbolicHotkeys}
      end,
      readString = function(value) return runtime.preferences[value] end,
    },
    execute = function(command)
      if command:find("hw.tbfrequency", 1, true) then
        if runtime.noMachFrequency then return "", false end
        return "24000000\n", true
      end
      if command:find("/usr/bin/killall Dock", 1, true) then
        runtime.restarts = runtime.restarts + 1
        return "", not runtime.failRestart
      end
      local action, domain, key = command:match("^/usr/bin/defaults (%S+) (%S+) (%S+)")
      assert(runtime.preferences[domain])
      if action == "export" then return domain, true end
      table.insert(runtime.writes, command)
      if command:find(runtime.failingWrite or "NO_MATCH", 1, true) then return "", false end
      if action == "write" then
        runtime.preferences[domain][key] = command:find("%-bool true") ~= nil
      elseif action == "delete" then
        runtime.preferences[domain][key] = nil
      else
        error("Unexpected preferences command")
      end
      return "", true
    end,
    host = {operatingSystemVersion = function() return {major = version or 27, minor = minor or 0} end},
    settings = {get = function(key)
      if key:match("^dotfiles%.spaceSwitchApp") then return runtime.appSettings[key] end
      if key == "dotfiles.spaceSwitchVelocity" then return runtime.savedVelocity end
      if key == "dotfiles.spaceSwitchProgress" then return runtime.savedProgress end
      if key == "dotfiles.spaceSwitchTrackpad" then return runtime.savedTrackpad end
      assert(key == "com.apple.swipescrolldirection")
      return runtime.naturalScrolling
    end, set = function(key, value)
      if key:match("^dotfiles%.spaceSwitchApp") then
        runtime.appSettings[key] = value
      elseif key == "dotfiles.spaceSwitchVelocity" then
        runtime.savedVelocity = value
      elseif key == "dotfiles.spaceSwitchTrackpad" then
        runtime.savedTrackpad = value
      else
        assert(key == "dotfiles.spaceSwitchProgress")
        runtime.savedProgress = value
      end
    end},
    dialog = {
      textPrompt = function(_, _, current)
        runtime.promptDefault = current
        return runtime.dialogResult or "Apply", runtime.dialogInput
      end,
      blockAlert = function() runtime.invalidAlert = true end,
    },
    eventtap = {event = {
      newEvent = makeEvent,
      newEventFromData = function(data)
        runtime.decodeCount = runtime.decodeCount + 1
        if runtime.decodeCount == runtime.failDecodeAt then return nil end
        if runtime.decodeCount == runtime.movePointerAt then runtime.pointer = 12 end
        if runtime.decodeCount == runtime.moveWindowAt then runtime.windowSpaces[77] = {21} end
        local event = makeEvent()
        event.data = data
        return event
      end,
    }, checkMouseButtons = function() return runtime.dragging and {left = true} or {} end,
    new = function(types, callback)
      assert(#types == 2 and types[1] == 29 and types[2] == 30)
      runtime.swipeCallback = callback
      return {
        start = function() runtime.swipeTapStarted = true end,
        isEnabled = function() return runtime.swipeTapStarted end,
      }
    end},
    spaces = {
      focusedSpace = function() return runtime.focus end,
      spaceDisplay = function(id)
        if id == runtime.arriveBeforeRouting then runtime.active = id end
        return id <= 14 and "other-display" or "focused-display"
      end,
      spacesForScreen = function(uuid)
        if uuid == "other-display" then return {12, 13, 14} end
        assert(uuid == "focused-display")
        return runtime.order
      end,
      activeSpaceOnScreen = function(display)
        if display == "focused-display" or display == screen then return runtime.active or runtime.focus end
        assert(display == "other-display" or display == otherScreen)
        return runtime.otherFocus
      end,
      spaceType = function(id) return id == runtime.fullscreen and "fullscreen" or "user" end,
      windowsForSpace = function(id) return id == runtime.empty and {} or {42} end,
      activeSpaces = function() return {["focused-display"] = runtime.active or runtime.focus, ["other-display"] = runtime.otherFocus} end,
      windowSpaces = function(id) return runtime.windowSpaces[id] or {} end,
      watcher = {new = function(callback)
        return {
          start = function() runtime.spaceChanged = callback end,
          stop = function() runtime.spaceChanged = nil end,
        }
      end},
      toggleMissionControl = function()
        runtime.toggles = runtime.toggles + 1
        runtime.open = not runtime.open
        if runtime.open then runtime.openedOn = pointerScreen():id() end
      end,
    },
    geometry = {inside = function(point, frame)
      return point.x >= frame.x and point.x < frame.x + frame.w and point.y >= frame.y and point.y < frame.y + frame.h
    end},
    mouse = {
      getCurrentScreen = pointerScreen,
      absolutePosition = function(point)
        if point then
          table.insert(runtime.pointerWarps, point)
          if not runtime.refuseWarp then runtime.movePointer(point.x, point.y) end
        end
        local frame = pointerScreen():fullFrame()
        return runtime.pointerPosition or {x = frame.x + 40, y = frame.y + 75}
      end,
    },
    application = {
      frontmostApplication = function() return runtime.frontmost end,
      watcher = {activated = 1, new = function(callback)
        return {
          start = function() runtime.appActivated = callback end,
          stop = function() runtime.appActivated = nil end,
        }
      end},
      applicationsForBundleID = function(id)
        if id == "com.apple.dock" then return {dock} end
        if id == "com.apple.WindowManager" and not runtime.noWindowManager then return {windowManager} end
        return {}
      end,
    },
    window = {list = function(allWindows)
      assert(allWindows)
      if runtime.windowListUnavailable then return nil end
      local windows = {{kCGWindowOwnerPID = 120, kCGWindowLayer = 19}, {kCGWindowOwnerPID = 110, kCGWindowLayer = 0}}
      if runtime.open and not runtime.backdropDelayed then
        windows[#windows + 1] = {kCGWindowOwnerPID = 110, kCGWindowLayer = 19}
      end
      return windows
    end, get = function(id)
      return {
        application = function() return runtime.windowOwners[id] end,
        focus = function() runtime.focusedWindow = id end,
      }
    end},
    axuielement = {applicationElement = function(app) return app end},
    screen = {find = function(uuid)
      if uuid == runtime.disconnectedDisplay then return nil end
      if uuid == "other-display" then return otherScreen end
      assert(uuid == "focused-display")
      return screen
    end},
    timer = {
      absoluteTime = function() return 123456 + math.floor(runtime.clock * 1e9) end,
      doAfter = function(delay, fn)
        table.insert(runtime.timers, {time = runtime.clock + delay, fn = fn})
      end,
    },
    printf = function(format, ...) table.insert(runtime.logs, string.format(format, ...)) end,
  }
  function runtime.reload()
    runtime.handle, runtime.speedItems = spaceSwitch.new(api)
  end
  function runtime.activate(pid, window)
    local app = {
      pid = function() return pid end,
      bundleID = function() return "test.app" .. pid end,
      kind = function() return 1 end,
      focusedWindow = function() return window and {id = function() return window end} end,
    }
    if window then runtime.windowOwners[window] = app end
    runtime.frontmost = app
    if runtime.appActivated then runtime.appActivated(nil, 1, app) end
  end
  function runtime.shutdown()
    if api.shutdownCallback then api.shutdownCallback() end
  end
  runtime.reload()
  function runtime.swipe(phase, progress, velocity, motion, kind, hidPayload)
    local event = makeEvent()
    event.hidPayload = hidPayload
    event.fields = {
      [55] = kind or 30, [110] = 23, [123] = motion or 1, [132] = phase,
      [124] = progress or 0, [129] = velocity or 0,
    }
    local swallow, replacements = runtime.swipeCallback(event)
    return swallow, event, replacements
  end
  function runtime.press(key)
    return runtime.handle("keyDown", key or "right", {ctrl = true, fn = true}, false)
  end
  function runtime.step()
    table.sort(runtime.timers, function(a, b) return a.time < b.time end)
    local timer = assert(table.remove(runtime.timers, 1))
    runtime.clock = timer.time
    timer.fn()
  end
  function runtime.runUntil(condition)
    local count = 0
    while not condition() do
      count = count + 1
      assert(count < 100, "the switch should finish")
      runtime.step()
    end
  end
  function runtime.drain()
    runtime.runUntil(function() return #runtime.timers == 0 end)
  end
  function runtime.advance(delay)
    local elapsed = false
    api.timer.doAfter(delay, function() elapsed = true end)
    runtime.runUntil(function() return elapsed end)
  end
  return runtime
end

local function findItem(items, prefix)
  for _, item in ipairs(items) do
    if item.title:sub(1, #prefix) == prefix then return item end
  end
  error("Missing menu item: " .. prefix)
end

local function appTrace(runtime, pid)
  local trace
  local prefix = "Space switch: app pid=" .. pid .. " "
  for _, entry in ipairs(runtime.logs) do
    if entry:sub(1, #prefix) == prefix then
      assert(not trace, "log one result per app activation")
      trace = entry
    end
  end
  assert(trace, "missing result for app activation " .. pid)
  return trace
end

local function newAppSwitch(explicit, source)
  local runtime = newRuntime()
  findItem(runtime.speedItems(function() end), "Follow Activated Apps").fn()
  runtime.windowSpaces = {[77] = {23}}
  if source then runtime.focus, runtime.pointer = source, source end
  if explicit then
    runtime.handle("keyDown", "tab", {cmd = true}, false)
    runtime.handle("flagsChanged", "cmd", {}, false)
  end
  runtime.activate(210, 77)
  runtime.drain()
  return runtime
end

local function assertSwipe(posts, offset, progress, velocity, timestamp)
  for index, phase in ipairs({1, 2, 4}) do
    local gesture = posts[offset + 2 * index - 1]
    local companion = posts[offset + 2 * index]
    assert(companion.fields[55] == 29)
    local version, kind = string.unpack(">I4xxxxI4", gesture.data)
    assert(version == 2 and kind == 30)
    local eventPhase, floatProgress, position, floatVelocity = string.unpack(">I4xxxxfxxxxfxxxxf", gesture.data, 33)
    assert(eventPhase == phase and math.abs(floatProgress - progress) < 1e-7)
    local wireVelocity = string.unpack(">f", string.pack(">f", phase == 4 and velocity or 0))
    assert(math.abs(position - 0.1) < 1e-7 and floatVelocity == wireVelocity)
    assert(gesture.data:find(string.pack(">I2I2I4", 1, 0x4086, phase), 5, true), "missing Dock phase alias")
    assert(gesture.data:find(string.pack(">I2I2I4", 1, 0x408a, 3), 5, true), "missing Dock zoom delta")
    local machTicks = ((timestamp or 123456) * 3) // 125
    assert(gesture.data:find(string.pack(">I2I2I8", 1, 169, machTicks), 5, true), "missing Dock Mach timestamp")
    local payloadTag = string.pack(">I2I2", phase == 4 and 96 or 68, 4205)
    local payloadOffset = assert(gesture.data:find(payloadTag, 5, true)) + #payloadTag
    local ts, count, size, hidType, options, hidProgress, nextOffset =
      string.unpack("<I8xxxxxxxxxxxxxxxxI4I4I4I4xxxxxxxxxxxxxxxxxxxxxxxxI4", gesture.data, payloadOffset)
    assert(ts == machTicks, "IOHID must carry the same Mach ticks as the Dock timestamp field")
    assert(count == (phase == 4 and 2 or 1))
    assert(size == 40 and hidType == 23 and options == phase << 24)
    assert(hidProgress == (math.modf(floatProgress * 65536) & 0xffffffff))
    if phase == 4 then
      local sizeVelocity, velocityType, hidVelocity = string.unpack("<I4I4xxxxxxxxi4", gesture.data, nextOffset)
      assert(sizeVelocity == 28 and velocityType == 9 and hidVelocity == math.modf(wireVelocity * 65536))
    end
  end
end

do
  local runtime = newAppSwitch(true)
  runtime.movePointer(411, 212)
  runtime.windowSpaces[77] = {13}
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  assert(#runtime.posts == 6 and runtime.toggles == 0, "swipe the app's display while the pointer starts on another")
  for _, event in ipairs(runtime.posts) do assert(event.createdOn == 99 and event.postedOn == 99) end
  runtime.otherFocus = 13
  runtime.drain()
  assert(runtime.focus == 22 and runtime.focusedWindow == 77 and runtime.toggles == 0)
  assert(#runtime.pointerWarps == 2 and runtime.pointerPosition.x == 411 and runtime.pointerPosition.y == 212)
  assert(appTrace(runtime, 210):find("attempted=true route=swipe result=arrived", 1, true))
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77] = {14}
  runtime.pressRequiresPointer, runtime.missingDockStub, runtime.frameOnly = true, true, true
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(#runtime.posts == 0 and #runtime.pressed == 1 and runtime.otherFocus == 14,
    "select a nonadjacent app Space on the second display")
  assert(runtime.focus == 22 and runtime.focusedWindow == 77 and not runtime.open)
  assert(runtime.openedOn == 99 and runtime.pointer == 22)
end

for _, readError in ipairs({false, true}) do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.noClosedManagerChildren = {14}, true
  if readError then runtime.closedManagerError = "Messaging failure" end
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(runtime.otherFocus == 14 and runtime.focusedWindow == 77 and runtime.toggles == 1 and not runtime.open,
    "open a closed overview when WindowManager has no AXChildren value until it appears")
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.ignoredPresses = {14}, 1
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(runtime.otherFocus == 14 and runtime.focus == 22 and runtime.focusedWindow == 77,
    "recover when the first press is accepted but does not select the app's Space")
  assert(#runtime.pressed == 2 and runtime.pressed[1] == 14 and runtime.pressed[2] == 14)
  assert(not runtime.open and runtime.pointer == 22)
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.open, runtime.pressRequiresPointer = {14}, true, true
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(runtime.otherFocus == 14 and runtime.focusedWindow == 77 and runtime.toggles == 0,
    "select from an already open overview on the app's display")
  assert(runtime.pointer == 22)
end

for _, target in ipairs({13, 14}) do
  for _, noWindows in ipairs({false, true}) do
    local runtime = newAppSwitch()
    runtime.windowSpaces[77], runtime.windowListUnavailable = {target}, noWindows
    runtime.open, runtime.partialTree, runtime.keepOverview = true, true, true
    runtime.tasks[1].callback(0, {77})
    runtime.advance(0.40)
    assert(runtime.open and runtime.toggles == 0 and #runtime.posts == 0,
      "do not toggle or swipe an opening overview while its controls are late")
    runtime.partialTree = false
    runtime.drain()
    assert(runtime.open and runtime.toggles == 0 and runtime.otherFocus == target and runtime.focusedWindow == 77,
      "use the user's overview when the remote display appears")
  end
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77] = {14}
  runtime.open, runtime.partialTree, runtime.missingDockStub = true, true, true
  runtime.tasks[1].callback(0, {77})
  runtime.advance(0.40)
  assert(runtime.open and runtime.toggles == 0, "check the visible overview before opening when both AX markers are absent")
  runtime.partialTree = false
  runtime.drain()
  assert(runtime.otherFocus == 14 and runtime.focusedWindow == 77 and runtime.toggles == 0)
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77] = {14}
  runtime.open, runtime.partialTree, runtime.backdropDelayed = true, true, true
  runtime.tasks[1].callback(0, {77})
  runtime.advance(0.40)
  assert(runtime.open and runtime.toggles == 0, "wait when Dock reports an overview before its windows appear")
  runtime.partialTree, runtime.backdropDelayed = false, false
  runtime.drain()
  assert(runtime.otherFocus == 14 and runtime.focusedWindow == 77 and runtime.toggles == 0)
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.staleDockStub = {14}, true
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(runtime.otherFocus == 14 and runtime.toggles == 1 and not runtime.open,
    "open the overview when a stale Dock marker persists")
end

for _, noWindows in ipairs({false, true}) do
  for _, dismissed in ipairs({false, true}) do
    local runtime = newAppSwitch()
    runtime.windowSpaces[77], runtime.windowListUnavailable = {14}, noWindows
    runtime.rejectPressAt, runtime.readErrorsAfterRejection, runtime.dismissOnRejection = 1, 1, dismissed
    runtime.tasks[1].callback(0, {77})
    runtime.drain()
    assert(not runtime.open and runtime.toggles == (dismissed and 1 or 2),
      "dismiss an owned overview after a failed read without reopening one that already closed")
    assert(appTrace(runtime, 210):find('result=failed reason="Space selection rejected"', 1, true))
  end
end

for _, childReadError in ipairs({false, true}) do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.windowListUnavailable = {14}, true
  runtime.rejectPressAt, runtime.readErrorsAfterRejection = 1, 3
  runtime.childReadError, runtime.dismissOnRejection = childReadError, not childReadError
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(not runtime.open and runtime.toggles == (childReadError and 2 or 1),
    "recheck inconclusive display or identifier reads before trusting the Dock marker")
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.rejectPressAt, runtime.loseControlsOnRejection = {14}, 1, true
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(not runtime.open and runtime.toggles == 2, "dismiss a visible owned overview when its AX controls disappear")
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.windowListUnavailable = {14}, true
  runtime.rejectPressAt, runtime.readErrorsAfterRejection = 1, math.huge
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(not runtime.open and runtime.toggles == 2, "use a newly present Dock marker when other reads stay unavailable")
end

for _, nextInput in ipairs({"arrow", "activation"}) do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.ignoredPresses = {14}, 2
  runtime.tasks[1].callback(0, {77})
  runtime.runUntil(function() return #runtime.pressed == 1 end)
  runtime.windowSpaces[77] = {13}
  runtime.runUntil(function() return not runtime.open end)
  assert(appTrace(runtime, 210):find('result=cancelled reason="target window left its Space"', 1, true),
    "release the pending request as soon as the obsolete selection is dismissed")
  if nextInput == "arrow" then
    assert(runtime.press("right"))
    runtime.step()
    assert(#runtime.posts == 6, "handle an arrow immediately after cancellation")
  else
    runtime.windowSpaces[78] = {23}
    runtime.activate(211, 78)
    runtime.runUntil(function() return #runtime.tasks == 2 end)
    runtime.tasks[2].callback(0, {78})
    runtime.step()
    assert(#runtime.posts == 6, "follow the next app immediately after cancellation")
  end
  runtime.focus = 23
  runtime.drain()
  assert(#runtime.pressed == 1 and runtime.otherFocus == 12 and not runtime.open)
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.ignoredPresses = {14}, 1
  runtime.tasks[1].callback(0, {77})
  runtime.runUntil(function() return #runtime.pressed == 1 end)
  runtime.windowSpaces[77], runtime.otherFocus = {13}, 14
  runtime.runUntil(function() return not runtime.open end)
  assert(appTrace(runtime, 210):find('result=cancelled reason="target window left its Space"', 1, true),
    "cancel a moved window even if its old Space is now visible")
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.ignoredPresses, runtime.rejectPressAt = {14}, 1, 2
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(appTrace(runtime, 210):find('result=failed reason="Space selection rejected"', 1, true),
    "propagate an AX error from the retry")
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77], runtime.keepOverview, runtime.staleDockStub = {14}, true, true
  runtime.tasks[1].callback(0, {77})
  runtime.runUntil(function() return #runtime.pressed == 1 end)
  runtime.open = false
  runtime.drain()
  assert(#runtime.pressed == 1 and runtime.toggles == 1 and not runtime.open,
    "do not reopen an overview that dismissed asynchronously")
end

do
  local runtime = newAppSwitch()
  runtime.staleDockStub = true
  runtime.windowSpaces[77] = {13}
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  assert(#runtime.posts == 6 and runtime.toggles == 0, "a stale Dock stub must not block a swipe on the other display")
  runtime.otherFocus = 13
  runtime.drain()
  assert(not runtime.open and runtime.focusedWindow == 77)
end

for _, alreadyOpen in ipairs({false, true}) do
  for _, ignored in ipairs({false, true}) do
    local runtime = newAppSwitch(false, 21)
    runtime.open, runtime.ignoredPresses, runtime.keepOverview = alreadyOpen, ignored and 2 or 0, true
    runtime.missingDockStub = true
    runtime.tasks[1].callback(0, {77})
    runtime.drain()
    local expectedPresses = ignored and not alreadyOpen and 2 or 1
    assert(#runtime.pressed == expectedPresses, "retry once only while an owned overview is still at the source")
    assert(runtime.open == alreadyOpen, "dismiss only an owned overview that stays open after AXPress")
    assert(runtime.toggles == (alreadyOpen and 0 or 2))
    local expected = ignored and "failed" or "arrived"
    assert(appTrace(runtime, 210):find("route=mission_control result=" .. expected, 1, true))
  end
end

for _, input in ipairs({"key", "trackpad"}) do
  local runtime = newRuntime()
  runtime.movePointer(-210, 70)
  if input == "key" then
    assert(runtime.press())
  else
    findItem(runtime.speedItems(function() end), "Trackpad Swipes").fn()
    assert(runtime.swipe(1) and runtime.swipe(2, 0.2) and runtime.swipe(4, 0.2, 1.0))
  end
  runtime.step()
  assert(#runtime.posts == 6 and runtime.toggles == 0, "route the shortcut to the focused Space")
  for _, event in ipairs(runtime.posts) do assert(event.createdOn == 9 and event.postedOn == 9) end
  runtime.focus = 23
  runtime.drain()
  assert(runtime.otherFocus == 12 and runtime.pointerPosition.x == -210 and runtime.pointerPosition.y == 70)
end

do
  local runtime = newAppSwitch(true)
  runtime.movePointer(411, 212)
  runtime.windowSpaces[77], runtime.ignoredPresses, runtime.pressRequiresPointer = {13}, 1, true
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  assert(#runtime.posts == 6 and runtime.pointer == 12)
  runtime.advance(0.16)
  assert(runtime.pointer == 22 and not runtime.open, "restore the pointer before the swipe timeout")
  runtime.runUntil(function() return runtime.open end)
  assert(runtime.openedOn == 99, "open the remote display's overview")
  runtime.advance(0.16)
  assert(runtime.pointer == 22 and #runtime.pressed == 0, "restore the pointer while waiting for overview controls")
  runtime.runUntil(function() return #runtime.pressed == 1 end)
  runtime.advance(0.16)
  assert(runtime.pointer == 22 and runtime.open, "restore the pointer between selection attempts")
  runtime.drain()
  assert(runtime.otherFocus == 13 and runtime.focusedWindow == 77 and #runtime.pressed == 2)
  assert(runtime.pointerPosition.x == 411 and runtime.pointerPosition.y == 212)
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77] = {13}
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  runtime.advance(0.16)
  runtime.movePointer(480, 240)
  runtime.drain()
  assert(#runtime.pointerWarps == 2 and runtime.pointerPosition.x == 480 and runtime.pointerPosition.y == 240,
    "do not move the user's pointer again during fallback")
end

for _, interruption in ipairs({"move", "drag", "disconnect"}) do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77] = {13}
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  assert(#runtime.posts == 6 and #runtime.pointerWarps == 1)
  if interruption == "move" then runtime.movePointer(-450, 220)
  elseif interruption == "drag" then runtime.dragging = true
  else runtime.disconnectedDisplay = "focused-display" end
  runtime.otherFocus = 13
  runtime.drain()
  assert(#runtime.pointerWarps == 1, "skip pointer restoration after " .. interruption)
end

do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77] = {13}
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  runtime.shutdown()
  assert(#runtime.pointerWarps == 2 and runtime.pointer == 22 and not runtime.appActivated,
    "restore the pointer and run app-follow cleanup on configuration reload")
end

for _, condition in ipairs({"dragging", "refuseWarp"}) do
  local runtime = newAppSwitch()
  runtime.windowSpaces[77] = {13}
  runtime[condition] = true
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(#runtime.posts == 0 and runtime.pressed[1] == 13, "never swipe the original display when routing fails")
  assert(not runtime.open and runtime.pointer == 22)
  if condition == "dragging" then assert(#runtime.pointerWarps == 0) end
end

do
  local runtime = newRuntime()
  assert(not runtime.handle("keyDown", "h", {ctrl = true}, false))
  assert(not runtime.handle("keyDown", "right", {}, false))
  assert(not runtime.handle("keyDown", "right", {ctrl = true, shift = true}, false))
  assert(not runtime.handle("keyDown", "right", {ctrl = true}, true))
  runtime.dragging = true
  assert(not runtime.press())
  runtime.dragging = false
  runtime.noDockChildren = true
  assert(runtime.press())
  assert(#runtime.posts == 0)
  for _ = 1, 20 do assert(runtime.handle("keyDown", "right", {}, true)) end
  assert(runtime.handle("keyUp", "right", {}, false))
  assert(not runtime.handle("keyUp", "right", {}, false))
  runtime.step()
  assert(#runtime.posts == 6 and #runtime.pressed == 0)
  assertSwipe(runtime.posts, 0, -0.1, -9999)
  runtime.focus, runtime.pointer = 23, 23
  assert(runtime.press("left"))
  runtime.runUntil(function() return #runtime.posts == 12 end)
  assertSwipe(runtime.posts, 6, 0.1, 9999, 123456 + math.floor(runtime.clock * 1e9))
  runtime.focus, runtime.pointer = 22, 22
  runtime.drain()
  assert(#runtime.pressed == 0 and runtime.toggles == 0)
end

do
  local runtime = newRuntime()
  runtime.naturalScrolling = false
  assert(runtime.press())
  runtime.step()
  assertSwipe(runtime.posts, 0, 0.1, 9999)
end

do
  local runtime = newRuntime()
  runtime.savedVelocity = 40000
  runtime.reload()
  local refreshed = 0
  local items = runtime.speedItems(function() refreshed = refreshed + 1 end)
  assert(items[1].title == "Instant" and items[1].checked)
  assert(items[3].title == "Balanced" and not items[3].checked)
  items[3].fn()
  assert(runtime.savedVelocity == 60 and refreshed == 1)
  assert(runtime.press("right"))
  runtime.step()
  assertSwipe(runtime.posts, 0, -0.1, -60)
  runtime.focus, runtime.pointer = 23, 23
  runtime.drain()

  runtime.reload()
  items = runtime.speedItems(function() end)
  assert(not items[1].checked and items[3].checked)
  assert(runtime.press("left"))
  runtime.step()
  assertSwipe(runtime.posts, 6, 0.1, 60, 123456 + math.floor(runtime.clock * 1e9))
end

do
  local runtime = newRuntime()
  local function menu() return runtime.speedItems(function() end) end
  local function progressMenu() return findItem(menu(), "Swipe Progress").menu end
  runtime.dialogInput = "73.25"
  findItem(menu(), "Custom Velocity").fn()
  assert(runtime.savedVelocity == 73.25 and runtime.promptDefault == "9999")
  assert(findItem(menu(), "Custom Velocity").checked)
  runtime.dialogInput = "0.25"
  findItem(progressMenu(), "Custom").fn()
  assert(runtime.savedProgress == 0.25 and runtime.promptDefault == "0.1")
  assert(findItem(progressMenu(), "Custom").checked)

  runtime.dialogInput = "32768"
  findItem(menu(), "Custom Velocity").fn()
  assert(runtime.invalidAlert and runtime.savedVelocity == 73.25)
  runtime.invalidAlert = false
  runtime.dialogInput = "0"
  findItem(progressMenu(), "Custom").fn()
  assert(runtime.invalidAlert and runtime.savedProgress == 0.25)
  runtime.invalidAlert = false
  runtime.dialogInput, runtime.dialogResult = "0.5", "Cancel"
  findItem(progressMenu(), "Custom").fn()
  assert(not runtime.invalidAlert and runtime.savedProgress == 0.25)

  runtime.reload()
  assert(findItem(menu(), "Custom Velocity").checked and findItem(progressMenu(), "Custom").checked)
  assert(runtime.press())
  runtime.step()
  assertSwipe(runtime.posts, 0, -0.25, -73.25)
  runtime.focus, runtime.pointer = 23, 23
  runtime.drain()
  findItem(progressMenu(), "Default").fn()
  assert(runtime.savedProgress == 0.1 and runtime.savedVelocity == 73.25)
end

do
  local runtime = newRuntime()
  runtime.order, runtime.fullscreen = {21, 22}, 22
  assert(runtime.press("left"))
  runtime.step()
  assert(#runtime.posts == 6 and runtime.toggles == 0, "leaving fullscreen should send a horizontal swipe")
  assertSwipe(runtime.posts, 0, 0.1, 9999)
  runtime.focus, runtime.pointer = 21, 21
  assert(runtime.press("right"))
  runtime.runUntil(function() return #runtime.posts == 12 end)
  assert(#runtime.posts == 12 and runtime.toggles == 0, "entering fullscreen should send a horizontal swipe")
  assertSwipe(runtime.posts, 6, -0.1, -9999, 123456 + math.floor(runtime.clock * 1e9))
  runtime.focus, runtime.pointer = 22, 22
  runtime.drain()
  assert(runtime.toggles == 0 and #runtime.pressed == 0)
end

do
  local runtime = newRuntime()
  local function menu() return runtime.speedItems(function() end) end
  assert(not runtime.swipeTapStarted and not findItem(menu(), "Trackpad Swipes").checked)
  findItem(menu(), "Balanced").fn()
  runtime.dialogInput = "0.25"
  findItem(findItem(menu(), "Swipe Progress").menu, "Custom").fn()
  findItem(menu(), "Trackpad Swipes").fn()
  assert(runtime.swipeTapStarted and runtime.savedTrackpad and findItem(menu(), "Trackpad Swipes").checked)

  assert(not runtime.swipe(1, 0, 0, 2), "vertical swipe should be delivered unchanged")
  assert(not runtime.swipe(4, 0.4, 1, 2))
  assert(runtime.swipe(1))
  assert(runtime.swipe(0, 0, 0, 1, 29), "swallow the companion of a captured horizontal swipe")
  assert(runtime.swipe(2, 0.25))
  assert(#runtime.timers == 0, "wait until the gesture is committed")
  assert(runtime.swipe(8), "a cancelled gesture must not switch")
  assert(#runtime.timers == 0)

  runtime.open = true
  assert(not runtime.swipe(1), "pass through swipes inside Mission Control")
  assert(not runtime.swipe(4, 0.25, 1))
  runtime.open = false
  runtime.focus = nil
  assert(not runtime.swipe(1), "leave the gesture to macOS when the focused Space is unknown")
  runtime.focus = 22
  assert(runtime.swipe(1))
  assert(runtime.swipe(2, 0.25))
  assert(runtime.swipe(2, 0))
  assert(runtime.swipe(4), "a swipe that returned to its starting position must not switch")
  assert(#runtime.timers == 0)

  assert(runtime.swipe(1))
  assert(runtime.swipe(2, 0.25))
  runtime.badFormat = true
  assert(not runtime.swipe(4, 0.25, 1), "pass through the terminal when it cannot be rewritten")
  runtime.badFormat = false
  assert(#runtime.timers == 0)

  assert(runtime.swipe(1))
  assert(runtime.swipe(2, 0.25))
  local header = string.pack("<I8I8I4I4I4c4", 123456, 99, 0, 4, 2, "test")
  local swipeRecord = string.pack("<I4I4I4I4i4i4i4I4I2I2i4", 40, 23, 4 << 24, 0, 0, 0, 0, 0, 1, 3, 16384)
  local velocityRecord = string.pack("<I4I4I4I4i4i4i4", 28, 9, 0, 1, 81920, -65536, 12)
  local payload = header .. swipeRecord .. velocityRecord
  local swallow, ended, replacements = runtime.swipe(4, 0.25, 1.25, nil, nil, payload)
  assert(swallow and ended:getProperty(124) == 0.25 and #replacements == 1)
  local terminal = require("space_switch_gesture")
  assert(terminal.swipeAmount(replacements[1]) == 0 and terminal.swipeAmount(replacements[1], true) == 0)
  local neutralPayload = header .. swipeRecord:sub(1, 36) .. string.pack("<i4", 0)
    .. velocityRecord:sub(1, 16) .. string.pack("<i4i4i4", 0, 0, 12)
  assert(replacements[1]:asData():sub(-#payload) == neutralPayload)
  runtime.step()
  assertSwipe(runtime.posts, 0, -0.25, -60)
  for _, event in ipairs(runtime.posts) do
    assert(event:getProperty(42) ~= 0 and not runtime.swipeCallback(event), "synthetic swipes must pass through")
  end
  assert(runtime.press("left") and #runtime.posts == 6, "keyboard input waits for the trackpad switch")
  runtime.focus, runtime.pointer = 23, 23
  runtime.runUntil(function() return #runtime.posts == 12 end)
  assertSwipe(runtime.posts, 6, 0.25, 60, 123456 + math.floor(runtime.clock * 1e9))
  runtime.focus, runtime.pointer = 22, 22
  runtime.drain()
  runtime.reload()
  assert(findItem(menu(), "Trackpad Swipes").checked)
  findItem(menu(), "Trackpad Swipes").fn()
  assert(runtime.savedTrackpad == false and not runtime.swipe(1))
end

do
  local runtime = newRuntime()
  findItem(runtime.speedItems(function() end), "Trackpad Swipes").fn()
  runtime.order = {21, 23}
  assert(not runtime.swipe(1), "pass the entire swipe through when the focused Space is missing from its display")
  assert(not runtime.swipe(0, 0, 0, 1, 29))
  assert(not runtime.swipe(2, 0.25))
  local swallowed, _, replacements = runtime.swipe(4, 0.25, 1.25)
  assert(not swallowed and not replacements and #runtime.timers == 0)
end

do
  local runtime = newRuntime()
  findItem(runtime.speedItems(function() end), "Trackpad Swipes").fn()
  assert(runtime.swipe(1))
  assert(runtime.swipe(2, 0.25))
  runtime.order = {21, 23}
  local swallowed, _, replacements = runtime.swipe(4, 0.25, 1.25)
  assert(not swallowed and not replacements, "preserve the terminal when the switch request is rejected")
  assert(#runtime.timers == 0)
end

do
  local runtime = newRuntime()
  local function menu() return runtime.speedItems(function() end) end
  local function appItem() return findItem(menu(), "Follow Activated Apps") end
  local dock = runtime.preferences["com.apple.dock"]
  local global = runtime.preferences["-g"]
  dock["workspaces-auto-swoosh"] = true
  assert(not appItem().checked and not runtime.appActivated and #runtime.writes == 0)
  appItem().fn()
  assert(appItem().checked and runtime.appActivated and runtime.restarts == 1)
  assert(dock["workspaces-auto-swoosh"] == false and global.AppleSpacesSwitchOnActivate == false)
  findItem(menu(), "Balanced").fn()

  runtime.windowSpaces = {[77] = {23}, [78] = {12}, [79] = {21}, [80] = {14}}
  runtime.activate(200, 77)
  runtime.drain()
  assert(runtime.tasks[1].args[1] == "200")
  runtime.tasks[1].callback(0, {77, 78})
  assert(#runtime.timers == 0 and #runtime.posts == 0, "keep an app already visible on either display in place")
  assert(appTrace(runtime, 200):find('result=skipped reason="already visible"', 1, true))

  runtime.activate(201)
  runtime.drain()
  runtime.tasks[2].callback(0, {77, 79})
  assert(#runtime.timers == 0 and #runtime.posts == 0, "do not guess between inactive Spaces")
  assert(appTrace(runtime, 201):find('result=skipped reason="multiple destination Spaces"', 1, true))

  runtime.activate(202, 77)
  runtime.drain()
  runtime.activate(203, 77)
  runtime.drain()
  runtime.tasks[3].callback(0, {79})
  assert(#runtime.timers == 0 and #runtime.posts == 0, "discard an older Cmd-Tab result")
  assert(appTrace(runtime, 202):find('result=cancelled reason="app selection changed"', 1, true))
  runtime.tasks[4].callback(0, {77, 79})
  runtime.step()
  assertSwipe(runtime.posts, 0, -0.1, -60, 123456 + math.floor(runtime.clock * 1e9))
  runtime.focus, runtime.pointer = 23, 23
  runtime.drain()
  assert(runtime.focusedWindow == 77, "focus the selected window after arrival")

  runtime.activate(204, 80)
  runtime.drain()
  runtime.tasks[5].callback(0, {80})
  runtime.drain()
  assert(#runtime.posts == 6 and runtime.pressed[1] == 14 and runtime.otherFocus == 14,
    "use the absolute destination on the target display")

  appItem().fn()
  assert(not appItem().checked and not runtime.appActivated and runtime.restarts == 2)
  assert(dock["workspaces-auto-swoosh"] == true and global.AppleSpacesSwitchOnActivate == nil)
end

do
  local runtime = newRuntime()
  local function appItem() return findItem(runtime.speedItems(function() end), "Follow Activated Apps") end
  runtime.missingHelper = true
  appItem().fn()
  assert(not appItem().checked and runtime.tasks[1].path == "/usr/bin/swiftc" and #runtime.writes == 0)
  runtime.tasks[1].callback(1, "", "missing compiler")
  assert(not appItem().checked and not runtime.appActivated and #runtime.writes == 0)
  runtime.missingHelper = false
  runtime.failingWrite = "com.apple.dock workspaces-auto-swoosh -bool false"
  appItem().fn()
  assert(not appItem().checked and not runtime.appActivated)
  assert(runtime.preferences["-g"].AppleSpacesSwitchOnActivate == nil, "revert a partially installed setting")
  runtime.failingWrite = nil
  appItem().fn()
  assert(appItem().checked)
  runtime.shutdown()
  assert(not runtime.appActivated and runtime.preferences["-g"].AppleSpacesSwitchOnActivate == nil)
  runtime.reload()
  assert(appItem().checked, "restore the opt-in across config reloads")
end

do
  local runtime = newRuntime()
  local function menu() return runtime.speedItems(function() end) end
  local dock = runtime.preferences["com.apple.dock"]
  local global = runtime.preferences["-g"]
  global.AppleSpacesSwitchOnActivate = false
  dock["workspaces-auto-swoosh"] = true
  findItem(menu(), "Follow Activated Apps").fn()
  runtime.activate(205)
  runtime.drain()
  runtime.failRestart = true
  runtime.tasks[1].callback(1, "")
  assert(not runtime.appActivated and dock["workspaces-auto-swoosh"] == true)
  assert(global.AppleSpacesSwitchOnActivate == false and runtime.appSettings["dotfiles.spaceSwitchAppPreferences"])
  runtime.failRestart = false
  findItem(menu(), "Restore App Space Preferences").fn()
  assert(not runtime.appSettings["dotfiles.spaceSwitchAppPreferences"] and not findItem(menu(), "Follow Activated Apps").checked)
end

do
  local runtime = newRuntime()
  findItem(runtime.speedItems(function() end), "Follow Activated Apps").fn()
  runtime.windowSpaces = {[71] = {23}, [72] = {21}}
  runtime.activate(210, 71)
  runtime.drain()
  runtime.tasks[1].callback(0, {71})
  runtime.step()
  assert(#runtime.posts == 6)

  assert(not runtime.handle("keyDown", "tab", {cmd = true}, false), "keep the native app switcher")
  assert(not runtime.handle("flagsChanged", "cmd", {}, false))
  runtime.activate(211, 72)
  runtime.focus, runtime.pointer = 23, 23
  runtime.spaceChanged()
  runtime.drain()
  assert(runtime.tasks[2] and runtime.tasks[2].args[1] == "211", "retain a Cmd-Tab made during an earlier switch")
  runtime.tasks[2].callback(0, {72})
  runtime.drain()
  assert(runtime.pressed[1] == 21 and runtime.focusedWindow == 72)
end

do
  local runtime = newRuntime()
  findItem(runtime.speedItems(function() end), "Follow Activated Apps").fn()
  runtime.windowSpaces = {[77] = {23}}
  assert(not runtime.handle("keyDown", "tab", {cmd = true}, false))
  assert(not runtime.handle("flagsChanged", "cmd", {}, false))
  runtime.activate(210, 77)
  runtime.drain()
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  assert(#runtime.posts == 6)

  runtime.focus, runtime.pointer = 23, 23
  runtime.spaceChanged()
  runtime.activate(211)
  runtime.drain()
  assert(not runtime.focusedWindow, "arrival must not refocus the old app after the user chooses another")
  assert(appTrace(runtime, 211):find('result=skipped reason="recent Space change"', 1, true))
end

do
  local runtime = newAppSwitch()
  runtime.empty = 23
  runtime.clock = runtime.clock + 0.125
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  assert(#runtime.posts == 6 and runtime.toggles == 0, "a verified app window is enough to try a swipe")
  runtime.focus = 23
  runtime.drain()
  local trace = appTrace(runtime, 210)
  assert(trace:find("attempted=true route=swipe result=arrived", 1, true))
  assert(trace:find("lookup_wait_ms=50.0 lookup_ms=125.0", 1, true) and trace:match("swipe_ms=%d"))
  assert(runtime.focusedWindow == 77)
end

do
  local runtime = newAppSwitch()
  runtime.moveWindowAt = 3
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(#runtime.posts == 0 and #runtime.pressed == 0, "recheck the selected window after building the swipe")
  assert(appTrace(runtime, 210):find('result=cancelled reason="target window left its Space"', 1, true))
end

do
  local runtime = newAppSwitch()
  runtime.failPostAt = 2
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(runtime.postCalls == 6 and #runtime.pressed == 1 and runtime.pressed[1] == 23)
  local trace = appTrace(runtime, 210)
  assert(trace:find("attempted=true route=mission_control result=arrived", 1, true))
  assert(trace:find("synthetic swipe did not reach the target", 1, true) and trace:find("post_error=", 1, true))
  assert(not trace:find("\n", 1, true), "a multiline posting error must keep the result on one line")
end

do
  local runtime = newAppSwitch(false, 21)
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(#runtime.posts == 0 and #runtime.pressed == 1 and runtime.pressed[1] == 23)
  local trace = appTrace(runtime, 210)
  assert(trace:find("attempted=false route=mission_control result=arrived", 1, true))
  assert(trace:find("the target Space is not adjacent", 1, true))
end

do
  local runtime = newAppSwitch()
  runtime.noWindowManager = true
  runtime.tasks[1].callback(0, {77})
  runtime.drain()
  assert(#runtime.posts == 6 and #runtime.pressed == 0)
  local trace = appTrace(runtime, 210)
  assert(trace:find('result=failed reason="Mission Control is unavailable"', 1, true))
  assert(trace:find("synthetic swipe did not reach the target", 1, true))
end

do
  local runtime = newAppSwitch()
  runtime.tasks[1].callback(0, {77})
  runtime.runUntil(function() return runtime.open end)
  runtime.focus = 23
  runtime.drain()
  assert(#runtime.posts == 6 and #runtime.pressed == 0 and not runtime.open, "late arrival cancels the AX action")
  assert(appTrace(runtime, 210):find("attempted=true route=swipe result=arrived", 1, true))
end

for _, afterOpening in ipairs({false, true}) do
  local runtime = newAppSwitch(true)
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  assert(#runtime.posts == 6)
  if afterOpening then runtime.runUntil(function() return runtime.open end) end
  runtime.activate(211)
  runtime.drain()
  assert(#runtime.pressed == 0 and not runtime.open and not runtime.focusedWindow, "a new app cancels the old fallback")
  assert(appTrace(runtime, 210):find('result=cancelled reason="app selection changed"', 1, true))
end

do
  local runtime = newAppSwitch(true)
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  runtime.windowSpaces[78] = {22}
  runtime.handle("keyDown", "tab", {cmd = true}, false)
  runtime.handle("flagsChanged", "cmd", {}, false)
  runtime.activate(211, 78)
  runtime.runUntil(function() return runtime.clock >= 0.25 or #runtime.tasks > 1 end)
  assert(#runtime.tasks == 1, "keep a posted swipe in flight until its destination settles")

  runtime.focus, runtime.pointer = 23, 23
  runtime.spaceChanged()
  runtime.runUntil(function() return #runtime.tasks == 2 end)
  runtime.tasks[2].callback(0, {78})
  runtime.step()
  assert(#runtime.posts == 12 and #runtime.pressed == 0)
  runtime.focus, runtime.pointer = 22, 22
  runtime.drain()
  assert(runtime.focusedWindow == 78, "the new selection should resolve from the settled Space")
end

do
  local runtime = newAppSwitch(true)
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  assert(#runtime.posts == 6)

  runtime.focus, runtime.pointer = 23, 23
  runtime.spaceChanged()
  runtime.windowSpaces[78] = {23}
  runtime.activate(211, 78)
  assert(runtime.press("left"))
  assert(runtime.handle("keyUp", "left", {}, false))
  runtime.step()
  assert(#runtime.posts == 6, "the queued arrow should wait for the Space to settle")

  runtime.runUntil(function() return #runtime.posts > 6 or #runtime.timers == 0 end)
  assert(#runtime.posts == 12, "the queued arrow should run even after app follow is cancelled")
  assertSwipe(runtime.posts, 6, 0.1, 9999, 123456 + math.floor(runtime.clock * 1e9))
  runtime.focus, runtime.pointer = 22, 22
  runtime.drain()
  assert(#runtime.pressed == 0 and not runtime.focusedWindow)
  assert(appTrace(runtime, 210):find('result=cancelled reason="app selection changed"', 1, true))
end

for _, currentSpace in ipairs({21, 0}) do
  local runtime = newAppSwitch()
  runtime.tasks[1].callback(0, {77})
  runtime.step()
  runtime.active = currentSpace
  runtime.drain()
  assert(#runtime.posts == 6 and #runtime.pressed == 0 and not runtime.focusedWindow)
  local reason = currentSpace == 0 and "active Space unavailable" or "active Space changed"
  assert(appTrace(runtime, 210):find('result=cancelled reason="' .. reason .. '"', 1, true))
end

do
  local runtime = newAppSwitch()
  runtime.tasks[1].callback(0, {})
  runtime.drain()
  assert(#runtime.posts == 0 and #runtime.pressed == 0)
  assert(appTrace(runtime, 210):find('result=skipped reason="no app windows with known Spaces"', 1, true))
end

do
  local runtime = newAppSwitch()
  runtime.arriveBeforeRouting = 23
  runtime.tasks[1].callback(0, {77})
  assert(#runtime.timers == 0 and #runtime.posts == 0)
  assert(appTrace(runtime, 210):find('result=skipped reason="already visible"', 1, true))
end

do
  local runtime = newRuntime()
  runtime.focus = 21
  assert(runtime.press("left"))
  assert(#runtime.timers == 0)
  runtime.focus = nil
  assert(not runtime.press("right"))
  assert(not newRuntime(26, 5).handle)
end

do
  local runtime = newRuntime(26, 6)
  local function menu() return runtime.speedItems(function() end) end
  assert(findItem(menu(), "Instant").checked)
  assert(findItem(menu(), "Swipe Progress").menu[1].title == "Default (0.0001)")
  findItem(menu(), "Fast").fn()
  runtime.noMachFrequency = true
  runtime.reload()
  assert(runtime.press())
  runtime.step()
  assert(#runtime.posts == 3, "macOS 26 posts one Dock event per phase")
  for index, event in ipairs(runtime.posts) do
    local data = event:asData()
    assert(string.unpack(">I4", data, 9) == 30)
    assert(string.unpack(">I4", data, 33) == 2 ^ (index - 1))
    assert(math.abs(string.unpack(">f", data, 41) - 0.0001) < 0.000001)
    assert(string.unpack(">f", data, 57) == 80)
    assert(string.unpack(">f", data, 65) == 80)
    assert(#data == 68, "macOS 26 events omit the IOHID payload")
  end
  runtime.focus = 23
  runtime.drain()
end

do
  local runtime = newRuntime(26, 7)
  runtime.noWindowManager, runtime.empty = true, 23
  assert(runtime.press())
  runtime.drain()
  assert(runtime.pressed[1] == 23 and not runtime.open and #runtime.posts == 0)
end

do
  local runtime = newRuntime(26, 7)
  local function expectPassthrough(key)
    assert(not runtime.press(key))
    assert(not runtime.handle("keyDown", key, {ctrl = true}, true))
    assert(not runtime.handle("keyUp", key, {}, false))
    assert(#runtime.timers == 0 and #runtime.posts == 0)
  end

  runtime.symbolicHotkeys["79"] = {enabled = false}
  runtime.symbolicHotkeys["81"] = {enabled = true, value = {parameters = {65535, 123, 0x40000}}}
  expectPassthrough("left")
  expectPassthrough("right")
  assert(findItem(runtime.speedItems(function() end), "Instant").checked)

  runtime.symbolicHotkeys["81"] = {enabled = true, value = {parameters = {65535, 124, 0xc0000}}}
  expectPassthrough("right")

  runtime.symbolicHotkeys["81"] = {enabled = true, value = {parameters = {65535, 124, 0x840000}}}
  runtime.unreadableHotkeys = true
  expectPassthrough("right")
  runtime.unreadableHotkeys = false
  runtime.order = {22}
  expectPassthrough("right")
  runtime.order = {21, 22}
  expectPassthrough("right")

  runtime.order = {21, 22, 23}
  assert(runtime.press("right"))
  runtime.symbolicHotkeys["81"].enabled = false
  assert(runtime.handle("keyUp", "right", {}, false), "match the consumed key down even after settings change")
  runtime.step()
  assert(#runtime.posts == 3)
end

do
  local runtime = newRuntime(26, 7)
  findItem(runtime.speedItems(function() end), "Trackpad Swipes").fn()
  assert(runtime.swipe(1, 0))
  assert(runtime.swipe(2, -0.5))
  local swallow, _, replacements = runtime.swipe(4, -0.5)
  assert(swallow and not replacements, "macOS 26 consumes the physical end")
  runtime.step()
  assert(string.unpack(">f", runtime.posts[1]:asData(), 41) < 0)
  runtime.focus = 21
  runtime.drain()
end

for _, condition in ipairs({"empty", "badFormat", "failDecodeAt", "movePointerAt", "open"}) do
  local runtime = newRuntime()
  local values = {empty = 23, failDecodeAt = 3, movePointerAt = 3}
  runtime[condition] = values[condition] or true
  assert(runtime.press())
  runtime.drain()
  assert(#runtime.posts == 0, condition .. " should skip the entire swipe")
  assert(#runtime.pressed == 1 and runtime.pressed[1] == 23, condition .. " should use the focused display")
  assert(runtime.toggles == (condition == "open" and 0 or 1))
  assert(runtime.logs[1]:find("Mission Control fallback", 1, true), "log successful fallback attempts")
end

do
  local runtime = newRuntime()
  runtime.noMachFrequency = true
  runtime.reload()
  assert(runtime.press())
  runtime.drain()
  assert(#runtime.posts == 0 and runtime.pressed[1] == 23, "use Mission Control when Mach ticks cannot be calculated")
end

do
  local runtime = newRuntime()
  runtime.empty, runtime.noWindowManager = 23, true
  assert(runtime.press())
  runtime.drain()
  assert(#runtime.posts == 0 and #runtime.pressed == 0 and runtime.toggles == 0)
end

do
  local runtime = newRuntime()
  assert(runtime.press())
  runtime.step()
  runtime.focus, runtime.pointer = 23, 23
  for _ = 1, 50 do
    assert(runtime.press("right"))
    assert(runtime.press("left"))
    assert(runtime.handle("keyDown", "left", {ctrl = true}, true))
  end
  runtime.step()
  assert(#runtime.posts == 6, "observing the new Space once must not start a second swipe")
  runtime.active = 22
  runtime.step()
  assert(#runtime.posts == 6, "a transient destination must not release the next input")
  runtime.active = nil
  runtime.runUntil(function() return #runtime.posts == 12 end)
  assertSwipe(runtime.posts, 6, 0.1, 9999, 123456 + math.floor(runtime.clock * 1e9))
  runtime.focus, runtime.pointer = 22, 22
  runtime.drain()
  assert(#runtime.posts == 12 and #runtime.pressed == 0, "only the latest new press should be retained")
end

do
  local runtime = newRuntime()
  runtime.order = {21, 22, 23, 24}
  assert(runtime.press("right"))
  runtime.step()
  runtime.focus, runtime.pointer = 23, 23
  for _ = 1, 20 do assert(runtime.handle("keyDown", "right", {ctrl = true}, true)) end
  runtime.drain()
  assert(#runtime.posts == 6 and #runtime.pressed == 0, "held arrows must not queue another switch")
  assert(runtime.handle("keyUp", "right", {}, false))
  assert(runtime.press("right"))
  runtime.step()
  assert(#runtime.posts == 12)
end

do
  local runtime = newRuntime()
  runtime.noWindowManager = true
  assert(runtime.press())
  runtime.step()
  assert(runtime.press("left"))
  runtime.drain()
  assert(#runtime.posts == 6 and #runtime.pressed == 0)
  runtime.noWindowManager = false
  assert(runtime.press("right"))
  runtime.step()
  assert(#runtime.posts == 12 and #runtime.pressed == 0, "a failed switch must not disable subsequent swipes")
end

do
  local runtime = newRuntime()
  assert(runtime.press())
  runtime.drain()
  assert(runtime.pressed[1] == 23)
  assert(runtime.logs[1]:find("synthetic swipe did not reach the target", 1, true))
  runtime.pointer = 23
  assert(runtime.press("left"))
  runtime.step()
  assert(#runtime.posts == 12 and #runtime.pressed == 1, "a completed fallback must not disable subsequent swipes")
end

do
  local runtime = newRuntime()
  assert(runtime.press())
  runtime.step()
  runtime.runUntil(function() return runtime.open end)
  assert(runtime.open and #runtime.pressed == 0)
  runtime.focus = 23
  runtime.drain()
  assert(not runtime.open and #runtime.pressed == 0, "late success must cancel fallback")
end

do
  local runtime = newRuntime()
  runtime.empty, runtime.partialTree = 23, true
  runtime.frameOnly = true
  assert(runtime.press())
  runtime.step()
  runtime.step()
  assert(runtime.open and #runtime.pressed == 0)
  runtime.partialTree = false
  runtime.drain()
  assert(runtime.pressed[1] == 23)
end

for _, alreadyOpen in ipairs({false, true}) do
  local runtime = newRuntime()
  runtime.empty, runtime.open = 23, alreadyOpen
  runtime.thumbnailOrder = {22, 23}
  assert(runtime.press())
  runtime.drain()
  assert(#runtime.pressed == 0 and #runtime.posts == 0)
  assert(runtime.open == alreadyOpen, "close only Mission Control opened by the fallback")
end

do
  local runtime = newRuntime()
  runtime.empty = 23
  assert(runtime.press())
  runtime.step()
  runtime.order = {21, 23, 22}
  runtime.drain()
  assert(#runtime.posts == 0 and #runtime.pressed == 0 and not runtime.open)
end

print("space_switch tests passed")
