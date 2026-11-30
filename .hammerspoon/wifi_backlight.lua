local M = {}

local domain = "com.apple.CoreBrightness"
local key = "LEBacklightMode"
local arguments = {
  write = {"-n", "/usr/bin/defaults", "write", domain, key, "-int", "0"},
  delete = {"-n", "/usr/bin/defaults", "delete", domain, key},
}

local function loadNetworks(path)
  local file = io.open(path, "r")
  if not file then return nil end
  local contents = file:read("*a")
  file:close()
  if not contents then return nil end

  local networks = {}
  for ssid in contents:gmatch("[^\r\n]+") do
    networks[ssid] = true
  end
  return networks
end

function M.start(api, path)
  local networks = loadNetworks(path)
  if not networks then return end

  local task, desired, applied
  local function apply()
    if task or not desired or desired == applied then return end
    local action = desired
    task = api.task.new("/usr/bin/sudo", function(code, _, stderr)
      task = nil
      if code == 0 then
        applied = action
      else
        applied = nil
        api.printf("Wi-Fi backlight: %s", stderr)
      end
      if desired ~= action then apply() end
    end, arguments[action])
    if not task or not task:start() then
      task = nil
      api.printf("Wi-Fi backlight: %s", "Could not start sudo")
    end
  end

  if not next(networks) then
    desired = "delete"
    apply()
    return
  end

  local function update(ssid)
    desired = nil
    if ssid and ssid ~= "" then
      desired = networks[ssid] and "write" or "delete"
    end
    apply()
  end

  local watcher = api.wifi.watcher.new(function(_, _, interface)
    update(api.wifi.currentNetwork(interface))
  end):start()
  update(api.wifi.currentNetwork())
  return watcher
end

return M
