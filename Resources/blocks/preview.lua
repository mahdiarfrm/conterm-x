-- The page of a server that runs on this machine, which is loaded again when
-- the server comes back. It uses nothing that isn't there for every block: see
-- "Blocks" in PLUGINS.md.
local ui = cx.ui

--- An address from what was typed: a port, a host, or all of it.
local function address(s)
  s = s:gsub("%s", "")
  if s:match("^:?%d+$") then return "http://localhost:" .. s:gsub(":", "") end
  if not s:match("^%a[%w+.-]*://") then s = "http://" .. s end
  if not s:match("^https?://[^/]+") then error("only http and https pages can be shown", 0) end
  return s
end
--- The host and the port that an address leads to.
local function place(url)
  local scheme, all = url:match("^(https?)://([^/?#]+)")
  all = all:gsub("^.*@", "")
  local host, port = all:match("^%[(.-)%]:?(%d*)$")
  if not host then host, port = all:match("^([^:]*):?(%d*)$") end
  return host or all, port and port ~= "" and port or scheme == "https" and "443" or "80"
end
local function short(url) return (url:gsub("^https?://", ""):gsub("/$", "")) end

--- The servers of this account that wait for connections, by port.
local function servers(done)
  local find = [[if command -v ss >/dev/null; then ss -ltnpH; else /usr/sbin/lsof -nP -a -u "$(id -u)" -iTCP -sTCP:LISTEN -Fcn; fi]]
  return ui.exec(find, function(_, text)
    local out, seen, name = {}, {}, nil
    local function add(port, what)
      port = tonumber(port)
      -- From there on ports are handed out, and nobody chose them.
      if not port or port >= 49152 or seen[port] or not what then return end
      seen[port] = true
      out[#out + 1] = { port = port, name = what }
    end
    for l in text:gmatch("[^\n]+") do
      if l:sub(1, 1) == "c" then name = l:sub(2)
      elseif l:sub(1, 1) == "n" then add(l:match(":(%d+)$"), name)
      elseif l:match("^LISTEN") then add(l:match("^%S+%s+%d+%s+%d+%s+%S*:(%d+)%s"), l:match('users:%(%("([^"]+)"')) end
    end
    table.sort(out, function(a, b) return a.port < b.port end)
    done(out)
  end)
end

local busy = false
local function sameServers(a, b)
  if #a ~= #b then return false end
  for i, x in ipairs(a) do if x.port ~= b[i].port or x.name ~= b[i].name then return false end end
  return true
end

--- Looks whether the page answers, or which there are to choose from.
local function update(self)
  if busy then return end
  busy = true
  local s = self.state
  if s.address == "" then
    return servers(function(all)
      busy = false
      if not sameServers(self.state.servers, all) then self:set { servers = all } end
    end)
  end
  local asked = s.address
  local host, port = place(asked)
  -- Only knocks: a request each time would fill the log of the server.
  ui.exec({ "bash", "-c", 'exec 3<>"/dev/tcp/$0/$1"', host, port }, function(status)
    busy = false
    if self.state.address ~= asked then return end
    -- Without bash there is no telling, and the page is shown.
    local isUp = status == 0 or status == 127
    if isUp == self.state.up then return end
    self:set { up = isUp, loads = self.state.loads + (isUp and 1 or 0) }
    self:tell(isUp and "up" or "down", { address = asked })
  end)
end
local which = { { "address", "text", "Its address", required = true } }

return {
  api = 1,
  about = "The page of a server on this machine.",
  takes = { { "address", "text", "The page, or only the port; without it there is a list to choose from" } },
  state = {
    { "address", "text", "The page it shows; empty while one is chosen", required = true },
    { "up", "flag", "Whether the server answers", required = true },
    { "loads", "integer", "Another when the page is to be loaded again", required = true },
    { "servers", "list", "What there is to choose from: port and name", required = true },
  },
  events = { up = { "The server answers", gives = which }, down = { "It doesn't any more", gives = which } },
  open = function(self, args, again)
    if not again then self:set { address = args.address and address(args.address) or "", up = false, loads = 0, servers = {} } end
    update(self)
    ui.every(2, function() update(self) end)
  end,
  methods = {
    go = { "Shows another page", takes = { { "address", "text", "The page, or only the port", required = true } },
      run = function(self, args)
        self:set { address = address(args.address), up = false }
        update(self)
      end },
    reload = { "Loads the page again", run = function(self) self:set { loads = self.state.loads + 1 } end },
    choose = { "Goes back to the list of servers", run = function(self) self:set { address = "", up = false } update(self) end },
    browser = { "Opens the page in the browser, wherever the user is looking",
      run = function(self, _, done)
        if self.state.address == "" then error("no page is shown", 0) end
        ui.exec({ "cx", "open", self.state.address }, function(status, said) if status == 0 then done({}) else done(nil, (said:gsub("^cx: ", ""))) end end)
        return self.later
      end },
    servers = { "The servers on this machine", effect = "look", gives = { { "servers", "list", "Each with port and name", required = true } },
      run = function(self, _, done) servers(function(all) done({ servers = all }) end) return self.later end },
  },
  view = function(self)
    local s = self.state
    if s.address == "" then
      local rows = {}
      for i, one in ipairs(s.servers) do
        rows[i] = { id = tostring(one.port), title = "localhost:" .. one.port, detail = one.name, icon = "server",
                    call = { method = "go", args = { address = tostring(one.port) } } }
      end
      return { title = "Preview", icon = "server", parts = {
        { kind = "field", title = "Address or port", into = "address", call = { method = "go" } },
        #rows > 0 and { kind = "rows", title = "On This Machine", rows = rows }
          or { kind = "prose", text = "No server is running here. Start one, and it is listed." },
      } }
    end
    return {
      title = short(s.address), icon = "server", detail = not s.up and "waiting" or nil,
      back = { method = "choose" },
      parts = s.up and { { kind = "page", url = s.address, version = tostring(s.loads), about = "The page at " .. short(s.address) } } or nil,
      note = "Nothing answers at " .. short(s.address) .. " yet. The page is shown as soon as something does.",
      actions = {
        { title = "Load Again", icon = "refresh", call = { method = "reload" } },
        { title = "Open in Browser", icon = "link", call = { method = "browser" } },
      },
    }
  end,
}
