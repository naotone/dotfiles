package.path = ".hammerspoon/?.lua;" .. package.path
local backlight = require("wifi_backlight")

local ssid, notify, finish
local expectedInterface
local commands, errors = {}, {}
local watcher = {start = function(self) return self end}
local api = {
  wifi = {
    currentNetwork = function(...)
      local args = table.pack(...)
      if expectedInterface then
        assert(args.n == 1 and args[1] == expectedInterface)
      else
        assert(args.n == 0, "startup must omit the interface argument")
      end
      return ssid
    end,
    watcher = {new = function(callback)
      notify = callback
      return watcher
    end},
  },
  task = {new = function(path, callback, args)
    assert(path == "/usr/bin/sudo" and not finish)
    return {start = function(self)
      table.insert(commands, table.concat(args, " "))
      finish = function(code)
        finish = nil
        callback(code, "", code == 0 and "" or "permission denied")
      end
      return self
    end}
  end},
  printf = function(_, msg) table.insert(errors, msg) end,
}

local config = os.tmpname()
local function configure(contents)
  local file = assert(io.open(config, "w"))
  assert(file:write(contents))
  assert(file:close())
end

local write = "-n /usr/bin/defaults write com.apple.CoreBrightness LEBacklightMode -int 0"
local delete = "-n /usr/bin/defaults delete com.apple.CoreBrightness LEBacklightMode"

os.remove(config)
assert(not backlight.start(api, config) and not notify)
assert(not backlight.start(api, ".hammerspoon/tests") and not notify)
assert(#commands == 0)
for _, contents in ipairs({"", "\r\n\n"}) do
  configure(contents)
  assert(not backlight.start(api, config) and not notify)
  assert(#commands == 1 and commands[1] == delete)
  finish(0)
  commands = {}
end
configure("Home\r\nStudio Wi-Fi\n")
ssid = "Home"
assert(backlight.start(api, config) == watcher)
os.remove(config)

assert(#commands == 1 and commands[1] == write)
local function connect(name)
  ssid = name
  expectedInterface = "en0"
  notify(watcher, "SSIDChange", expectedInterface)
end
connect("Cafe")
connect(nil)
finish(0)
assert(#commands == 1)
connect("Home guest")
assert(commands[2] == delete)
connect("Studio Wi-Fi")
connect("Home")
assert(#commands == 2)
finish(0)
assert(commands[3] == write)
finish(1)
assert(#errors > 0 and errors[#errors]:find("permission denied", 1, true))
connect("Home")
assert(commands[4] == write)
finish(0)
connect("Home")
assert(#commands == 4)
print("Wi-Fi backlight tests passed")
