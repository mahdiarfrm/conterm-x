-- Pages and documents: what a server on this machine shows, any address, and
-- HTML, Markdown, PDF, pictures and text from its disk. The page itself is in
-- the app. An agent reads and uses it through the methods here, and whoever
-- looks sees it happen. See "Blocks" in PLUGINS.md.
local ui = cx.ui

-- MARK: Addresses

--- The host and the port that an address leads to.
local function place(url)
  local scheme, all = url:match("^(https?)://([^/?#]+)")
  if not all then return end
  all = all:gsub("^.*@", "")
  local host, port = all:match("^%[(.-)%]:?(%d*)$")
  if not host then host, port = all:match("^([^:]*):?(%d*)$") end
  return host or all, port and port ~= "" and port or scheme == "https" and "443" or "80"
end
--- Whether a host is this machine.
local function isHere(host)
  return host == "localhost" or host == "::1" or host == "0.0.0.0" or host:match("^127%.") or host:match("%.localhost$")
end
--- Whether it is one that has a certificate, as far as its name tells.
local function isPublic(host)
  return host:find(".", 1, true) and not host:match("^[%d.]+$") and not isHere(host) and not host:match("%.local$") and not host:match("%.internal$")
end
local function isFile(s) return s:sub(1, 1) == "/" end

--- An address, or the full path of a file, from what was typed: a port, a host,
--- a path, or all of it.
local function address(self, s)
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then error("type an address, a port or a file", 0) end
  if s:match("^file://") then s = s:gsub("^file://[^/]*", ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end) end
  if s:match("^~/") then s = (os.getenv("HOME") or "") .. s:sub(2) end
  if s:match("^%.%.?/") then s = (self.folder or "") .. "/" .. s end
  if isFile(s) then
    local there = ui.file(s)
    if not there then error("there is no file at " .. s, 0) end
    if there.kind ~= "file" then error(s .. " is a folder; name a file in it", 0) end
    return s
  end
  if s:match("^:?%d+$") then return "http://localhost:" .. s:gsub(":", "") end
  if s:find("%s") then error("“" .. s .. "” is no address", 0) end
  if not s:match("^%a[%w+.-]*://") then
    local host = place("http://" .. s)
    s = (host and isPublic(host) and "https://" or "http://") .. s
  end
  if not s:match("^https?://[^/]+") then error("only http and https pages, and files, can be shown", 0) end
  return s
end
local function short(s)
  if isFile(s) then return s:match("[^/]+$") or s end
  return (s:gsub("^https?://", ""):gsub("/$", ""))
end

-- What a page can show by itself. The system shows other files.
local shown = {}
for e in ("html htm xhtml md markdown pdf svg png jpg jpeg gif webp avif heic bmp ico txt text log json csv xml yaml yml toml"):gmatch("%S+") do shown[e] = true end
local function isPage(s) return not isFile(s) or shown[(s:match("%.([%w]+)$") or ""):lower()] or false end

-- MARK: What there is

--- The servers of this account that wait for connections, by port. `folder`:
--- where one was started, which tells whose it is; what the system starts has
--- none, and the system's own are left out.
local find = [[
if command -v ss >/dev/null; then
  A=$(ss -ltnpH); echo "$A"
  for p in $(echo "$A" | grep -o 'pid=[0-9]*' | cut -d= -f2 | sort -u); do echo "@$p $(readlink "/proc/$p/cwd" 2>/dev/null)"; done
else
  A=$(/usr/sbin/lsof -nP -a -u "$(id -u)" -iTCP -sTCP:LISTEN -Fpcn); echo "$A"
  P=$(echo "$A" | sed -n 's/^p//p' | paste -sd, -)
  [ -n "$P" ] || exit 0
  /usr/sbin/lsof -a -p "$P" -d cwd -Fpn | awk '/^p/ { p = substr($0, 2) } /^n/ { print "@" p " " substr($0, 2) }'
  ps -o pid= -o comm= -p "$P" | sed 's/^ */%/'
fi]]
local function servers(done)
  return ui.exec(find, function(_, text)
    local out, seen, name, pid = {}, {}, nil, nil
    local function add(port, what, of)
      port = tonumber(port)
      -- From there on ports are handed out, and nobody chose them.
      if not port or port >= 49152 or seen[port] or not what then return end
      seen[port] = true
      out[#out + 1] = { port = port, name = what, pid = of }
    end
    local folder, isSystem = {}, {}
    for l in text:gmatch("[^\n]+") do
      local kind, rest = l:sub(1, 1), l:sub(2)
      if kind == "p" then pid = rest
      elseif kind == "c" then name = rest
      elseif kind == "n" then add(rest:match(":(%d+)$"), name, pid)
      elseif kind == "@" then local p, at = rest:match("^(%d+) (/.+)$") if p and not at:match("/Library/Containers/") then folder[p] = at end
      elseif kind == "%" then local p, at = rest:match("^(%d+) (.+)$") if p then isSystem[p] = at:match("^/System/") or at:match("^/usr/libexec/") or at:match("/cxd$") end
      elseif l:match("^LISTEN") then add(l:match("^%S+%s+%d+%s+%d+%s+%S*:(%d+)%s"), l:match('users:%(%("([^"]+)"')) if out[1] then out[#out].pid = out[#out].pid or l:match("pid=(%d+)") end end
    end
    local all = {}
    for _, x in ipairs(out) do if not isSystem[x.pid] then all[#all + 1] = { port = x.port, name = x.name, folder = folder[x.pid] } end end
    table.sort(all, function(a, b)
      if (a.folder == nil) ~= (b.folder == nil) then return a.folder ~= nil end
      return a.port < b.port
    end)
    done(all)
  end)
end

local function same(a, b)
  if #a ~= #b then return false end
  for i, x in ipairs(a) do if x.port ~= b[i].port or x.name ~= b[i].name or x.folder ~= b[i].folder then return false end end
  return true
end

local busy, stamp = false, nil
--- Tells who watches when a server comes or goes. The page stays while it is
--- gone, and is loaded again once it is back.
local function heard(self, isUp)
  if isUp == self.state.up then return end
  self:set { up = isUp, seen = self.state.seen or isUp, loads = self.state.loads + (isUp and 1 or 0) }
  self:tell(isUp and "up" or "down", { address = self.state.address })
end

--- Looks whether the page answers, whether the document is another, or which
--- servers there are to choose from.
local function update(self)
  if busy then return end
  local s = self.state
  local asked = s.address
  if asked == "" then
    busy = true
    return servers(function(all)
      busy = false
      if self.state.address == "" and not same(self.state.servers, all) then self:set { servers = all } end
    end)
  end
  if isFile(asked) then
    local there = ui.file(asked)
    local now = there and there.modified .. " " .. there.size
    -- An editor may take it away for a moment to put another in its place.
    if now and stamp and now ~= stamp then self:set { loads = s.loads + 1 } end
    stamp = now or stamp
    return
  end
  local host, port = place(asked)
  if not host or not isHere(host) then return end
  busy = true
  -- Only knocks: a request each time would fill the log of the server.
  ui.exec({ "bash", "-c", 'exec 3<>"/dev/tcp/$0/$1"', host, port }, function(status)
    busy = false
    -- Without bash there is no telling, and the page is shown.
    if self.state.address == asked then heard(self, status == 0 or status == 127) end
  end)
end

--- Shows another, as whoever calls wants it.
local function show(self, to)
  local isKnown = not isFile(to) and isHere((place(to)))
  stamp = nil
  self:set { address = to, title = "", up = not isKnown, seen = not isKnown, loads = self.state.loads + 1 }
  update(self)
end

-- MARK: Using the page

local function need(self)
  if self.state.address == "" then error("no page is shown; cx browser ADDRESS shows one", 0) end
end
--- Asks the page, once its server is there: who has just started one goes on at
--- once. `version`: the app may not have heard yet that it is to show another.
local function ask(self, what, args, done, tries)
  need(self)
  local s = self.state
  if s.up or s.seen then
    local with = { version = tostring(s.loads) }
    for k, v in pairs(args) do with[k] = v end
    return self:page(what, with, done)
  end
  tries = tries or 20
  if tries == 0 then return done(nil, "nothing answers at " .. short(s.address)) end
  update(self)
  ui.after(0.5, function()
    local ok, why = pcall(ask, self, what, args, done, tries - 1)
    if not ok then done(nil, why) end
  end)
end
--- A method that is the page's to do.
local function asks(what, with)
  return function(self, args, done)
    ask(self, what, with and with(args) or args, done)
    return self.later
  end
end
local function step(name)
  return asks("act", function(args)
    local one = { ["do"] = name }
    for k, v in pairs(args) do one[k] = v end
    return { steps = { one } }
  end)
end

local letters = {}
for i, c in ipairs { ("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"):byte(1, -1) } do letters[c] = i - 1 end
local function decoded(s)
  local out, char = {}, string.char
  for i = 1, #s, 4 do
    local a, b, c, d = s:byte(i, i + 3)
    local n = letters[a] << 18 | letters[b] << 12 | (letters[c] or 0) << 6 | (letters[d] or 0)
    out[#out + 1] = letters[d] and char(n >> 16, n >> 8 & 255, n & 255) or letters[c] and char(n >> 16, n >> 8 & 255) or char(n >> 16)
  end
  return table.concat(out)
end
local function write(path, data)
  local f, why = io.open(path, "wb")
  if not f then error("can't write the picture: " .. why, 0) end
  f:write(data)
  f:close()
end

local which = { { "address", "text", "Its address", required = true } }
local text = { { "text", "text", "What the page says now", required = true } }
local changed = { { "text", "text", "What is another on the page than before", required = true } }
local part = { "part", "text", "A part of the page: the number it has in what read gives, such as e12, what it is called, or a CSS selector" }
local function a(field, more) local t = { table.unpack(field) } for k, v in pairs(more) do t[k] = v end return t end

return {
  api = 8,
  about = "A web page or a document, which can be read and used from here.",
  takes = { { "address", "text", "An address, a port of this machine, or a file; without it, the server that was started in this folder, or a list to choose from", page = true } },
  again = "go",
  state = {
    { "address", "text", "The page it shows, or the full path of a file; empty while one is chosen", required = true },
    { "title", "text", "What the page calls itself" },
    { "up", "flag", "Whether its server answers, for one on this machine", required = true },
    { "seen", "flag", "Whether it has been there since it was asked for" },
    { "loads", "integer", "Another when the page is to be loaded again", required = true },
    { "width", "integer", "How wide the page is laid out, in points; not there while that is up to the pane" },
    { "servers", "list", "What there is to choose from: port, name and, unless the system started it, folder", required = true },
  },
  events = { up = { "The server answers", gives = which }, down = { "It doesn't any more", gives = which } },
  open = function(self, args, again)
    if not again then self:set { address = "", up = false, loads = 0, servers = {} } end
    if not again and args.address then show(self, address(self, args.address))
    elseif not again and self.folder then
      -- The one that was started in this folder is most likely what is meant.
      servers(function(all)
        local ours = {}
        for _, one in ipairs(all) do if one.folder and (one.folder .. "/"):sub(1, #self.folder + 1) == self.folder .. "/" then ours[#ours + 1] = one end end
        if self.state.address ~= "" then return end
        if #ours == 1 and self.folder ~= os.getenv("HOME") then show(self, "http://localhost:" .. ours[1].port) else self:set { servers = all } end
      end)
    else update(self) end
    ui.every(1.5, function() update(self) end)
  end,
  methods = {
    go = { "Shows another page or document", takes = { { "address", "text", "An address, a port of this machine, or a file", required = true, page = true } },
      run = function(self, args) show(self, address(self, args.address)) end },
    back = { "Goes back to the page before", page = true, gives = changed, run = step("back") },
    forward = { "Goes on again after going back", page = true, gives = changed, run = step("forward") },
    reload = { "Loads the page again", run = function(self) need(self) self:set { loads = self.state.loads + 1 } end },
    choose = { "Goes back to the list of servers", run = function(self) self:set { address = "", title = "", up = false, seen = false } update(self) end },
    size = { "Lays the page out as wide as another screen has it, such as 390 for a phone",
      takes = { { "width", "integer", "In points; without it, as wide as the pane" } },
      run = function(self, args)
        if not args.width then return self:clear("width") end
        if args.width < 200 or args.width > 4000 then error("give a width from 200 to 4000", 0) end
        self:set { width = args.width }
      end },
    outside = { "Opens the page in the browser, wherever the user is looking",
      run = function(self, _, done)
        need(self)
        ui.exec({ "cx", "open", self.state.address }, function(status, said) if status == 0 then done({}) else done(nil, (said:gsub("^cx: ", ""))) end end)
        return self.later
      end },
    servers = { "The servers on this machine", effect = "look", gives = { { "servers", "list", "Each with port, name and, unless the system started it, folder", required = true } },
      run = function(self, _, done) servers(function(all) done({ servers = all }) end) return self.later end },

    read = { "What the page says, with a number for each part that can be used", page = true, effect = "look",
      takes = { a(part, { [3] = "Only this part, by its number, what it is called, or a CSS selector" }) }, gives = text, run = asks("read") },
    log = { "What the page wrote to its console, its errors, and what it couldn't load", page = true, effect = "look",
      takes = { { "errors", "flag", "Only what went wrong" } }, gives = { { "text", "text", "A line for each, the latest last", required = true } }, run = asks("log") },
    picture = { "A picture of the page as it looks now, as a PNG file", page = true, effect = "look",
      takes = {
        { "to", "text", "Where the file goes; without it, to the temporary files", path = true },
        a(part, { [3] = "Only this part of it" }),
        { "whole", "flag", "All of the page, and not only what is in sight" },
        { "data", "flag", "Gives the picture itself, as base64, instead of a file" },
      },
      gives = { { "file", "text", "Where it is" }, { "data", "text", "The PNG as base64" }, { "width", "integer", "In pixels" }, { "height", "integer", "In pixels" } },
      run = function(self, args, done)
        ask(self, "picture", { part = args.part, whole = args.whole }, function(v, why)
          if not v then return done(nil, why) end
          if args.data then return done(v) end
          -- Without a name it gets one that nobody else on the machine can read.
          local new = not args.to and os.tmpname()
          local to = args.to or new .. ".png"
          if new then assert(os.rename(new, to)) end
          local ok, wrong = pcall(function() write(to, decoded(v.data)) end)
          if ok then done({ file = to, width = v.width, height = v.height }) else done(nil, wrong) end
        end)
        return self.later
      end },
    wait = { "Waits until the page says something, or has gone somewhere", page = true, effect = "look", long = true,
      takes = {
        { "text", "text", "What is to be there" }, { "gone", "text", "What is to be gone" }, { "address", "text", "What the address is to have in it" },
        { "timeout", "number", "For how many seconds at most; 30 unless given" },
      },
      gives = text,
      run = function(self, args, done)
        if not (args.text or args.gone or args.address) then error("say what to wait for: text, gone or address", 0) end
        args.timeout = math.min(math.max(args.timeout or 30, 1), 3600)
        return asks("wait")(self, args, done)
      end },

    click = { "Clicks on something", page = true, takes = { a(part, { required = true }) }, gives = changed, run = step("click") },
    fill = { "Writes into a field, in place of what is there, or chooses from a list", page = true,
      takes = { a(part, { required = true }), { "text", "text", "What to write, or the choice", required = true }, { "enter", "flag", "Presses return after it" } },
      gives = changed, run = step("fill") },
    press = { "Presses a key where the page has the cursor", page = true, takes = { { "key", "text", "Such as enter, tab, esc, down or cmd+a", required = true }, part }, gives = changed, run = step("press") },
    scroll = { "Scrolls to a part of the page, or on", page = true, takes = { part, { "to", "text", "Without a part: where to", options = { "down", "up", "top", "bottom" } } }, gives = changed, run = step("scroll") },
    answer = { "Answers what the page asks in a dialog", page = true, takes = { { "yes", "flag", "Whether to agree", required = true }, { "text", "text", "What it asks to be written" } }, gives = changed, run = step("answer") },
    act = { "Does several of these, one after the other, and stops at the first that can't be done", page = true, long = true,
      takes = { { "steps", "list", "Each with do, which is click, fill, press, scroll, answer, back, forward, reload or wait, and what that takes", required = true } }, gives = changed, run = asks("act") },
    run = { "Runs JavaScript in the page and gives what it returns", page = true, takes = { { "code", "text", "The body of a function, which can use await", required = true } },
      gives = { { "result", "any", "What it returned" } }, run = asks("run") },

    went = { "Where the reader has gone in the page, as the app tells it", takes = { { "page", "object", "Its address and title", required = true } },
      run = function(self, args)
        local to, title = args.page.address, args.page.title
        -- What is said of the page before is no news.
        if type(to) ~= "string" or #to > 8192 or not (to:match("^https?://") or to:match("^/")) or self.state.address == "" or args.page.version ~= tostring(self.state.loads) then return end
        if to ~= self.state.address then
          stamp = nil
          self:set { address = to, title = title or "", up = true, seen = true }
        elseif title and title ~= self.state.title then self:set { title = title } end
      end },
  },
  view = function(self)
    local s = self.state
    if s.address == "" then
      local rows, others = {}, {}
      for _, one in ipairs(s.servers) do
        local to = one.folder and rows or others
        to[#to + 1] = { id = tostring(one.port), title = "localhost:" .. one.port, icon = "server",
                        detail = one.name .. (one.folder and " in " .. one.folder:match("[^/]+$") or ""),
                        call = { method = "go", args = { address = tostring(one.port) } } }
      end
      return { title = "Browser", icon = "globe", parts = {
        { kind = "field", title = "Address, port or file", into = "address", call = { method = "go" } },
        #rows > 0 and { kind = "rows", title = "On This Machine", rows = rows }
          or { kind = "prose", text = "No server was started here. Start one, and it is listed." },
        #others > 0 and { kind = "rows", title = "Other Programs", rows = others } or nil,
      } }
    end
    local title = s.title ~= "" and s.title or short(s.address)
    local isThere = s.up or s.seen
    local page = isPage(s.address)
    return {
      title = title, icon = isFile(s.address) and "file" or "globe", detail = not s.up and "Waiting for the server" or nil,
      back = { method = "choose" },
      place = { trail = { { title = short(s.address), call = { method = "go", args = { address = s.address } } } }, typed = s.address, call = { method = "go" }, into = "address" },
      actions = page and {
        { title = s.width and "As Wide as the Pane" or "As Wide as a Phone", icon = "phone", on = s.width ~= nil, call = { method = "size", args = { width = not s.width and 390 or nil } } },
        { title = "Open in Browser", icon = "link", call = { method = "outside" } },
      } or { { title = "Open", icon = "link", call = { method = "outside" } } },
      parts = isThere and {
        page and {
          kind = "page", url = not isFile(s.address) and s.address or nil, file = isFile(s.address) and s.address or nil, version = tostring(s.loads),
          about = "The page at " .. short(s.address), browses = true, width = s.width, call = { method = "went" }, into = "page",
        } or { kind = "file", file = s.address, version = tostring(s.loads), about = short(s.address) },
      } or nil,
      note = "Nothing answers at " .. short(s.address) .. " yet. The page is shown as soon as something does.",
    }
  end,
}
