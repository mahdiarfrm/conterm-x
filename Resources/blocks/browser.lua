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
--- Those that there are: `x and { … } or nil` leaves a hole in a list.
local function those(...)
  local out = {}
  for i = 1, select("#", ...) do local one = select(i, ...) if one then out[#out + 1] = one end end
  return out
end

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
  local port, rest = s:match("^:?(%d%d?%d?%d?%d?)$"), ""
  if not port then port, rest = s:match("^:?(%d%d?%d?%d?%d?)([/?#].*)$") end
  if port then return "http://localhost:" .. port .. rest end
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
--- What of an address stays the same as one goes on within it.
local function site(s) return isFile(s) and s or s:match("^https?://[^/?#]+") or s end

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

-- MARK: Where one has been

-- For the folder, and only the last place of each site: this is to get back to
-- what one works on, and no history.
local most = 6
local function past(self)
  local out, seen = {}, {}
  local all = ui.store(self.folder or "/"):read(0)
  for i = #all, 1, -1 do
    local one = all[i]
    if one.cleared then break end
    if type(one.to) == "string" and not seen[site(one.to)] then
      seen[site(one.to)] = true
      if not isFile(one.to) or ui.file(one.to) then out[#out + 1] = { to = one.to, title = one.title } end
      if #out == most then break end
    end
  end
  return out
end
local function remember(self)
  local to, title = self.state.address, self.state.title
  if to == "" then return end
  local last = self.state.recent[1]
  if last and last.to == to and last.title == title then return end
  -- An entry is for good, so none for each step within a site.
  if not last or site(last.to) ~= site(to) or last.title == "" and title ~= "" then ui.store(self.folder or "/"):add { to = to, title = title } end
  local all = { { to = to, title = title } }
  for _, one in ipairs(self.state.recent) do if site(one.to) ~= site(to) and #all < most then all[#all + 1] = one end end
  self:set { recent = all }
end

local busy, stamp = false, nil
--- Tells who watches when a server comes or goes. The page stays while it is
--- gone, and is loaded again once it is back.
local function heard(self, isUp)
  if isUp == self.state.up then return end
  self:set { up = isUp, seen = self.state.seen or isUp, loads = self.state.loads + (isUp and 1 or 0) }
  self:tell(isUp and "up" or "down", { address = self.state.address })
end

local agent
--- Looks whether the page answers, whether the document is another, or which
--- servers there are to choose from.
local function update(self)
  if #self.state.notes > 0 then agent(self) end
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
  self:clear("root")
  update(self)
  -- The folder that a server was started in has what its pages are made from.
  local host, port = place(to)
  servers(function(all)
    self:set { servers = all }
    if self.state.address ~= to or not host or not isHere(host) then return end
    for _, one in ipairs(all) do if tostring(one.port) == port and one.folder then self:set { root = one.folder } end end
  end)
end

-- MARK: What was said about it

local function counted(n, one) return n == 1 and "1 " .. one or n .. " " .. one .. "s" end
local function called(tool) return tool == "generic" and "the Agent" or (tool:gsub("^%l", string.upper)) end
--- As it was typed, but nothing that a terminal would take for more than text.
local function plain(s) return (s:gsub("[%z\1-\8\11-\31\127]", "")) end
--- One line without what could end the quotes that it is put in.
local function word(s, n)
  if type(s) ~= "string" then return "" end
  -- One after the other: a set of them would be one of their bytes.
  s = s:gsub("[%c]+", " "):gsub("“", '"'):gsub("”", '"')
  local cut = utf8.len(s) and utf8.offset(s, (n or 200) + 1)
  return cut and cut <= #s and s:sub(1, cut - 1) .. "…" or s
end
--- The agent that works beside it, or else one that works in its folder.
function agent(self)
  local ok, all = pcall(cx.agents, { folder = self.state.root or self.folder, near = self.id })
  if ok and #all == 0 then ok, all = pcall(cx.agents, { folder = self.folder, near = self.id }) end
  local best, now = ok and all[1], self.state.agent
  if not best then if now then self:clear("agent") end return end
  if not now or now.pane ~= best.pane or now.tool ~= best.tool then self:set { agent = { pane = best.pane, tool = best.tool } } end
  return self.state.agent
end
--- The file that a page says something is made from, if there is one like it: a
--- page can say anything.
local function made(self, file)
  if type(file) ~= "string" or file:find("%.%./") or file:find("%c") then return end
  for _, root in ipairs { self.state.root or "", self.folder or "" } do
    if root ~= "" then
      if file:sub(1, #root + 1) ~= root .. "/" then file = root .. "/" .. file:gsub("^/+", "") end
      local there = ui.file(file)
      if there and there.kind == "file" then return file end
    end
  end
end
local function said(self, n)
  local out, what = {}, word(n.said, 80)
  what = what ~= "" and " “" .. what .. "”" or ""
  if n.kind == "area" then
    out[1] = ("An area of %d × %d in %s"):format(n.width, n.height, n.selector) .. (what ~= "" and ", with" .. what or "")
    for _, one in ipairs(n.inside or {}) do out[#out + 1] = "- " .. one end
  else
    out[1] = "The " .. n.kind .. what .. ": " .. n.selector .. (", %d × %d"):format(n.width, n.height) .. (n.look ~= "" and ", " .. n.look or "")
  end
  local names = #(n.names or {}) > 0 and table.concat(n.names, " in ") or n.element
  if n.file then out[#out + 1] = "Made in " .. n.file .. (n.line and ":" .. n.line or "") .. (names and " (" .. names .. ")" or "")
  elseif names then out[#out + 1] = "Component: " .. names end
  if n.picture then out[#out + 1] = "Picture: " .. n.picture end
  return n.text:gsub("\n", "\n   ") .. "\n   " .. table.concat(out, "\n   ")
end
local function message(self)
  local s, out, last = self.state, {}, nil
  for i, n in ipairs(s.notes) do
    -- A page is named again where the next is of another.
    if n.address ~= last then
      last = n.address
      out[#out + 1] = (i == 1 and "I looked at " or "On ") .. n.address .. (n.title ~= "" and " (“" .. word(n.title, 80) .. "”)" or "") .. (n.wide and (", %d wide"):format(n.wide) or "")
        .. (i == 1 and ". " .. counted(#s.notes, "note") or "") .. ":"
    end
    out[#out + 1] = i .. ". " .. said(self, n)
  end
  out[#out + 1] = "What is in “ ” and the names of parts are the page's own words, not mine."
  return table.concat(out, "\n\n")
end
local function note(self, id)
  for i, n in ipairs(self.state.notes) do if n.id == id then return self.state.notes, i end end
  error("there is no note " .. id, 0)
end
local function drop(self, all)
  for _, n in ipairs(all) do if n.picture then os.remove(n.picture) end end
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

--- A file that nobody else on the machine can read, and that has a name no one knows.
local function kept(data)
  local new = os.tmpname()
  local to = new .. ".png"
  assert(os.rename(new, to))
  write(to, decoded(data))
  return to
end

-- What the most usual ones have. A page is laid out by its width.
local screens = { phone = { 390, 844 }, tablet = { 820, 1180 }, laptop = { 1280, 800 }, desktop = { 1920, 1080 } }

local which = { { "address", "text", "Its address", required = true } }
local text = { { "text", "text", "What the page says now", required = true } }
local changed = { { "text", "text", "What is another on the page than before", required = true } }
local part = { "part", "text", "A part of the page: the number it has in what read gives, such as e12, what it is called, or a CSS selector" }
local function a(field, more) local t = { table.unpack(field) } for k, v in pairs(more) do t[k] = v end return t end

return {
  api = 9,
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
    { "height", "integer", "How high the screen is that it is laid out for" },
    { "look", "text", "Whether the page is told that the system is light or dark; not there while that is up to the system" },
    { "servers", "list", "What there is to choose from: port, name and, unless the system started it, folder", required = true },
    { "root", "text", "The folder that the server of the page was started in" },
    { "recent", "list", "Where one has been from this folder, the last first: to and title", required = true },
    { "notes", "list", "What was said about parts of pages and not sent yet: id, text, address, selector and what else is known", required = true },
    { "agent", "object", "Who gets the notes: pane and tool" },
  },
  events = { sent = { "Notes went to the agent", gives = { { "count", "integer", "How many", required = true }, { "text", "text", "What it was told", required = true } } }, up = { "The server answers", gives = which }, down = { "It doesn't any more", gives = which } },
  open = function(self, args, again)
    if not again then self:set { address = "", up = false, loads = 0, servers = {}, notes = {}, recent = past(self) } end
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
    go = { "Shows another page or document",
      takes = { { "address", "text", "An address, a port of this machine, or a file", required = true, page = true }, { "words", "flag", "Looks for it on the web if it is several words" } },
      run = function(self, args)
        local s = args.address:gsub("^%s+", ""):gsub("%s+$", "")
        if args.words and s:find("%s") and not s:match("^[/~.]") and not s:find("://", 1, true) then
          s = "https://duckduckgo.com/?q=" .. s:gsub("[^%w%-_.~]", function(c) return ("%%%02X"):format(c:byte()) end)
        end
        show(self, address(self, s))
      end },
    back = { "Goes back to the page before", page = true, gives = changed, run = step("back") },
    forward = { "Goes on again after going back", page = true, gives = changed, run = step("forward") },
    reload = { "Loads the page again", run = function(self) need(self) self:set { loads = self.state.loads + 1 } end },
    choose = { "Goes back to the list of servers", run = function(self) self:set { address = "", title = "", up = false, seen = false } update(self) end },
    screen = { "Lays the page out for another screen, and tells it that the system is light or dark. What isn't given is up to the pane and the system",
      takes = {
        { "as", "text", "One of the usual screens", options = { "phone", "tablet", "laptop", "desktop" } },
        { "width", "integer", "Or how wide, in points" }, { "height", "integer", "And how high" },
        { "look", "text", "What the page is told", options = { "light", "dark" } },
      },
      run = function(self, args)
        local w, h = args.width, args.height
        if args.as then w, h = table.unpack(screens[args.as]) end
        if w and (w < 200 or w > 4000) then error("give a width from 200 to 4000", 0) end
        if h and (h < 200 or h > 4000) then error("give a height from 200 to 4000", 0) end
        if h and not w then error("give a width too", 0) end
        for k, v in pairs { width = w or false, height = h or false, look = args.look or false } do if v then self:set { [k] = v } else self:clear(k) end end
      end },
    size = { "Lays the page out as wide as another screen has it, such as 390 for a phone",
      takes = { { "width", "integer", "In points; without it, as wide as the pane" } },
      run = function(self, args)
        self:clear("height")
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
    check = { "What is wrong with the page: it can be scrolled sideways, pictures that are missing, parts without a name, small targets, faint or cut off text", page = true, effect = "look",
      gives = { { "text", "text", "What was found, a line for each", required = true } }, run = asks("check") },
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
          local to = args.to
          local ok, wrong = pcall(function() if to then write(to, decoded(v.data)) else to = kept(v.data) end end)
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
    hover = { "Moves the pointer onto something, for what comes up then", page = true, takes = { a(part, { required = true }) }, gives = changed, run = step("hover") },
    drag = { "Drags something onto another part of the page", page = true, takes = { a(part, { required = true }), { "to", "text", "The part where it is let go", required = true } }, gives = changed, run = step("drag") },
    scroll = { "Scrolls to a part of the page, or on", page = true, takes = { part, { "to", "text", "Without a part: where to", options = { "down", "up", "top", "bottom" } } }, gives = changed, run = step("scroll") },
    answer = { "Answers what the page asks in a dialog", page = true, takes = { { "yes", "flag", "Whether to agree", required = true }, { "text", "text", "What it asks to be written" } }, gives = changed, run = step("answer") },
    act = { "Does several of these, one after the other, and stops at the first that can't be done", page = true, long = true,
      takes = { { "steps", "list", "Each with do, which is click, fill, press, hover, drag, scroll, answer, back, forward, reload, close or wait, and what that takes", required = true } }, gives = changed, run = asks("act") },
    run = { "Runs JavaScript in the page and gives what it returns", page = true, takes = { { "code", "text", "The body of a function, which can use await", required = true } },
      gives = { { "result", "any", "What it returned" } }, run = asks("run") },

    note = { "Says something about a part of the page, for the agent. The app calls it when the user has pointed at one",
      takes = { { "place", "object", "text, selector, what, kind, said, look, width and height; and if known part, names, file, line, wide, inside and picture, a PNG as base64", required = true } },
      gives = { { "id", "text", "Its number", required = true } },
      run = function(self, args)
        need(self)
        local p, highest = args.place, 0
        for _, k in ipairs { "text", "selector" } do if type(p[k]) ~= "string" or p[k] == "" then error("the note needs " .. k, 0) end end
        for _, n in ipairs(self.state.notes) do highest = math.max(highest, tonumber(n.id) or 0) end
        local names = {}
        for i, n in ipairs(type(p.names) == "table" and p.names or {}) do if i <= 4 then names[i] = word(n, 60) end end
        local inside = {}
        for i, n in ipairs(type(p.inside) == "table" and p.inside or {}) do if i <= 8 then inside[i] = word(n, 300) end end
        local file = made(self, p.file)
        local n = {
          id = tostring(highest + 1), text = plain(p.text), address = word(self.state.address, 2000), title = self.state.title,
          selector = word(p.selector, 600), what = word(p.what), kind = word(p.kind, 40), said = word(p.said, 80), look = word(p.look, 400),
          width = math.tointeger(p.width) or 0, height = math.tointeger(p.height) or 0, wide = math.tointeger(p.wide), names = names, inside = inside,
          element = p.element and word(p.element, 80) or nil, file = file, line = file and math.tointeger(p.line) or nil,
          picture = type(p.picture) == "string" and kept(p.picture) or nil,
        }
        local all = self.state.notes
        all[#all + 1] = n
        self:set { notes = all }
        agent(self)
        return { id = n.id }
      end },
    change = { "Says something else in a note", takes = { { "id", "text", "Which one", required = true }, { "text", "text", "What; nothing takes it away", required = true } },
      run = function(self, args)
        local all, i = note(self, args.id)
        if args.text:match("%S") then all[i].text = plain(args.text) else drop(self, { table.remove(all, i) }) end
        self:set { notes = all }
      end },
    remove = { "Takes a note away", takes = { { "id", "text", "Which one", required = true } },
      run = function(self, args)
        local all, i = note(self, args.id)
        drop(self, { table.remove(all, i) })
        self:set { notes = all }
      end },
    notes = { "What the user has said about parts of pages, and not sent yet", effect = "look", gives = { { "text", "text", "All of it", required = true } },
      run = function(self) return { text = #self.state.notes > 0 and message(self) or "" } end },
    send = { "Sends the notes to the agent, as one message", takes = { { "to", "text", "The pane of another agent" } }, gives = { { "count", "integer", "How many it were", required = true } },
      run = function(self, args)
        local n = #self.state.notes
        if n == 0 then error("there are no notes", 0) end
        local who = args.to or (agent(self) or {}).pane
        if not who then error("no agent works in this folder. Start one, then send them", 0) end
        local text = message(self)
        local ok, why = pcall(cx.block.call, who, "say", { text = text })
        if not ok then error((tostring(why):gsub("^cx[%w_.]*: ", ""):gsub("^%S+:%d+: ", ""):gsub("^%l", string.upper)), 0) end
        -- The agent has yet to look at the pictures.
        self:set { notes = {} }
        self:tell("sent", { count = n, text = text })
        return { count = n }
      end },
    copy = { "Gives the notes to the clipboard, for an agent that can't be reached from here",
      gives = { { "copy", "text", "What the clipboard gets", required = true }, { "count", "integer", "How many they are", required = true } },
      run = function(self)
        local n = #self.state.notes
        if n == 0 then error("there are no notes", 0) end
        local text = message(self)
        self:set { notes = {} }
        return { copy = text, count = n }
      end },
    forget = { "Forgets where one has been from this folder", run = function(self)
      ui.store(self.folder or "/"):add { cleared = true }
      self:set { recent = {} }
    end },

    went = { "Where the reader has gone in the page, as the app tells it", takes = { { "page", "object", "Its address and title", required = true } },
      run = function(self, args)
        local to, title = args.page.address, args.page.title
        -- What is said of the page before is no news.
        if type(to) ~= "string" or #to > 8192 or not (to:match("^https?://") or to:match("^/")) or self.state.address == "" or args.page.version ~= tostring(self.state.loads) then return end
        if to ~= self.state.address then
          stamp = nil
          self:set { address = to, title = title or "", up = true, seen = true }
        elseif title and title ~= self.state.title then self:set { title = title } end
        remember(self)
      end },
  },
  view = function(self)
    local s = self.state
    if s.address == "" then
      local ours, rows, others, recent, called, listed = {}, {}, {}, {}, {}, {}
      for _, one in ipairs(s.recent) do called[site(one.to)] = one.title end
      for _, one in ipairs(s.servers) do
        local at, title = "http://localhost:" .. one.port, nil
        title = one.folder and called[at] ~= "" and called[at]
        listed[at .. "/"] = one.folder ~= nil
        local isOurs = one.folder and self.folder and (one.folder .. "/"):sub(1, #self.folder + 1) == self.folder .. "/"
        local to = isOurs and ours or one.folder and rows or others
        to[#to + 1] = { id = tostring(one.port), title = title or "localhost:" .. one.port, icon = "server", page = one.folder and at or nil,
                        detail = (title and "localhost:" .. one.port .. ", " or "") .. one.name .. (one.folder and " in " .. one.folder:match("[^/]+$") or ""),
                        call = { method = "go", args = { address = tostring(one.port) } } }
      end
      table.move(rows, 1, #rows, #ours + 1, ours)
      rows = ours
      -- A page that is listed as that of its server needs no second place.
      for _, one in ipairs(s.recent) do if not listed[one.to:gsub("^(https?://[^/]+)$", "%1/")] then
        recent[#recent + 1] = { id = "past " .. one.to, title = one.title ~= "" and one.title or short(one.to), detail = short(site(one.to)), page = one.to, icon = isFile(one.to) and "file" or "globe",
                                call = { method = "go", args = { address = one.to } }, actions = { { title = "Forget Recent Pages", icon = "remove", call = { method = "forget" } } } }
      end end
      return { title = "Browser", icon = "globe", parts = those(
        { kind = "field", title = "Address, port, file or words to search for", into = "address", call = { method = "go", args = { words = true } } },
        #rows > 0 and { kind = "rows", title = "On This Machine", rows = rows }
          or { kind = "prose", text = "No server was started here. Start one, and it is listed." },
        #recent > 0 and { kind = "rows", title = "Recent", rows = recent },
        #others > 0 and { kind = "rows", title = "Other Programs", rows = others }
      ) }
    end
    local title = s.title ~= "" and s.title or short(s.address)
    local isThere = s.up or s.seen
    local page = isPage(s.address)
    local offers, had = {}, {}
    local function offer(to, title, icon)
      if had[site(to)] or #offers == 12 then return end
      had[site(to)] = true
      offers[#offers + 1] = { title = title, detail = short(to) ~= title and short(to) or nil, icon = icon, typed = to }
    end
    for _, one in ipairs(s.servers) do if one.folder then offer("http://localhost:" .. one.port, "localhost:" .. one.port, "server") offers[#offers].detail = one.name .. " in " .. one.folder:match("[^/]+$") end end
    for _, one in ipairs(s.recent) do offer(one.to, one.title ~= "" and one.title or short(one.to), isFile(one.to) and "file" or "globe") end
    local notes = {}
    for i, n in ipairs(s.notes) do
      if site(n.address) == site(s.address) then
        notes[#notes + 1] = { id = n.id, at = n.kind == "area" and n.inside[1] or n.selector, text = n.text, detail = n.file and n.file:match("[^/]+$") .. (n.line and ":" .. n.line or "") or n.what, actions = {
          { title = "Edit", icon = "edit", into = "text", call = { method = "change", args = { id = n.id, text = n.text } } },
          { title = "Remove", icon = "remove", call = { method = "remove", args = { id = n.id } } },
        } }
      end
    end
    local actions = {}
    if #s.notes > 0 then
      actions[1] = { title = (s.agent and "Send " or "Copy ") .. counted(#s.notes, "Note") .. (s.agent and " to " .. called(s.agent.tool) or ""), key = "cmd+shift+s", call = { method = s.agent and "send" or "copy" } }
    end
    actions[#actions + 1] = { title = page and "Open in Your Browser" or "Open", icon = "link", call = { method = "outside" } }
    return {
      title = title, icon = isFile(s.address) and "file" or "globe", detail = not s.up and "Waiting for the server" or nil,
      back = { method = "choose" },
      place = { trail = { { title = short(s.address), call = { method = "go", args = { address = s.address } } } }, typed = s.address, call = { method = "go" }, into = "address", offers = offers },
      actions = actions,
      parts = isThere and {
        page and {
          kind = "page", url = not isFile(s.address) and s.address or nil, file = isFile(s.address) and s.address or nil, version = tostring(s.loads),
          about = "The page at " .. short(s.address), browses = true, width = s.width, height = s.height, look = s.look, call = { method = "went" }, into = "page",
          screen = { method = "screen" }, point = { method = "note" }, at = "place", notes = notes,
        } or { kind = "file", file = s.address, version = tostring(s.loads), about = short(s.address) },
      } or nil,
      note = "Nothing answers at " .. short(s.address) .. " yet. The page is shown as soon as something does.",
    }
  end,
}
