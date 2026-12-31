/// `cx.ui`: a plugin's screen. What it holds is laid out here; the terminal
/// itself is in PluginScreen.swift.
let luaUI = #"""
local primitive, cx, isLoading = ...
local ui = {}
local running, focused, areas, timers, waiting, ending
local cols, rows, now, frame = 80, 24, 0, 0
local styles = { "fg", "bg", "bold", "dim", "italic", "underline", "reverse" }

local function call(name, args)
  if isLoading() then error("cx.ui can't be used while init.lua is read; put it into a plugin", 3) end
  local ok, v = primitive(nil, name, args)
  if not ok then error(v, 3) end
  return v
end

-- MARK: Text

--- Content is text, a number, or a list of contents whose style they share:
--- { "3 files ", { "changed", fg = "red" }, bold = true }
local function flatten(content, style, out)
  if content == nil or content == false then return out end
  if type(content) == "table" then
    local mine = {}
    for _, k in ipairs(styles) do
      if content[k] ~= nil then mine[k] = content[k] else mine[k] = style[k] end
    end
    for i = 1, #content do flatten(content[i], mine, out) end
    return out
  end
  local span = { text = tostring(content) }
  for k, v in pairs(style) do span[k] = v end
  out[#out + 1] = span
  return out
end

local function styleOf(t)
  local s = {}
  for _, k in ipairs(styles) do s[k] = t and t[k] end
  return next(s) and s or { dim = false }
end

local function line(x, y, w, spans, fill) return { x = x, y = y, w = w, spans = spans, fill = fill } end

local function node(kind, t, o)
  if type(t) ~= "table" then t = { t } end
  if o then for k, v in pairs(o) do t[k] = v end end
  t.kind = kind
  return t
end

function ui.text(content, o) return node("text", content, o) end

--- What is nil or false among the children is left out, so that one can be
--- written as `busy and "Working…"`.
local function box(kind, t)
  local last, n = 0, 0
  for k in pairs(t) do if math.type(k) == "integer" and k > last then last = k end end
  for i = 1, last do
    local c = t[i]
    t[i] = nil
    if c then n = n + 1 t[n] = c end
  end
  t.kind = kind
  return t
end
function ui.row(t) return box("row", t) end
function ui.column(t) return box("column", t) end
function ui.rule(o) return node("rule", o or {}) end

local function linesOf(t, width)
  -- A node may be kept and changed, so only as long as one drawing takes.
  if t.laid and t.laidFor == width and t.laidIn == frame then return t.laid, t.widest end
  local v = call("ui-lines", { spans = flatten(t, {}, {}), width = t.wrap and width or nil })
  t.laid, t.laidFor, t.laidIn, t.widest = v.lines, width, frame, v.width
  return v.lines, v.width
end

-- MARK: Lists and pagers

local function clamp(v, low, high) return math.max(low, math.min(v, math.max(low, high))) end

local List, Pager = {}, {}
List.__index, Pager.__index = List, Pager

--- { items = {…}, row = function(item, i) return content end,
---   open = function(item, i) end, select = function(item, i) end,
---   heading = function(item) return whether it can't be selected end }
function ui.list(o)
  o = setmetatable(o or {}, List)
  o.kind, o.items, o.selected, o.offset, o.grow = "list", o.items or {}, o.selected or 1, 0, o.grow or 1
  return o
end

function List:current() return self.items[self.selected], self.selected end

--- The nearest that can be selected, looking on the way that was gone first.
function List:near(i, step)
  i = clamp(i, 1, #self.items)
  if not self.heading then return i end
  for _, d in ipairs { step, -step } do
    local at = i
    while self.items[at] and self.heading(self.items[at]) do at = at + d end
    if self.items[at] then return at end
  end
  return i
end

function List:choose(i)
  local was = self.selected
  self.selected = self:near(i, i < was and -1 or 1)
  if self.selected ~= was and self.select and self.items[self.selected] then self.select(self:current()) end
end

function List:scroll(n) self.offset = clamp(self.offset + n, 0, #self.items - (self.height_ or 1)) end

function List:key(k)
  local page = math.max(1, (self.height_ or 10) - 1)
  local to = ({ up = -1, k = -1, down = 1, j = 1, pageup = -page, pagedown = page, home = -#self.items, ["end"] = #self.items })[k]
  if to then self:choose(self.selected + to) return true end
  if k == "enter" and self.open and self.items[self.selected] then self.open(self:current()) return true end
end

function List:click(_, y)
  local i = self.offset + y + 1
  if i > #self.items or self.heading and self.heading(self.items[i]) then return end
  if i ~= self.selected then self:choose(i)
  elseif self.open and focused == self then self.open(self:current()) end
end

function List:draw(ops, x, y, w, h)
  self.height_ = h
  self.selected = self:near(self.selected, 1)
  if self.shown ~= self.selected or self.count ~= #self.items then
    self.offset = clamp(self.offset, self.selected - h, self.selected - 1)
    self.shown, self.count = self.selected, #self.items
    -- With the heading it is under.
    if h > 1 and self.offset == self.selected - 1 and self.offset > 0 and self.heading
      and self.heading(self.items[self.offset]) then self.offset = self.offset - 1 end
  end
  self.offset = clamp(self.offset, 0, #self.items - h)
  if #self.items == 0 and self.empty then ops[#ops + 1] = line(x, y, w, flatten(self.empty, { dim = true }, {})) end
  for i = self.offset + 1, math.min(#self.items, self.offset + h) do
    local content = self.row and self.row(self.items[i], i) or self.items[i]
    local spans, fill = flatten(content, {}, {}), nil
    if i == self.selected then
      fill = focused == self and { reverse = true } or { bg = "bright-black" }
      for _, s in ipairs(spans) do for k, v in pairs(fill) do s[k] = v end end
    end
    ops[#ops + 1] = line(x, y + i - self.offset - 1, w, spans, fill)
  end
end

--- Text to scroll through: { text = "…", row = function(line, i) return content end }
function ui.pager(o)
  o = setmetatable(o or {}, Pager)
  o.kind, o.offset, o.grow = "pager", 0, o.grow or 1
  return o
end

function Pager:show(text) self.text, self.offset = text, 0 end

function Pager:scroll(n) self.offset = clamp(self.offset + n, 0, #(self.lines_ or {}) - (self.height_ or 1)) end

function Pager:key(k)
  local page = math.max(1, (self.height_ or 10) - 1)
  local to = ({ up = -1, k = -1, down = 1, j = 1, pageup = -page, pagedown = page, space = page,
                home = -math.huge, ["end"] = math.huge })[k]
  if to then self:scroll(to) return true end
end

function Pager:click() end

function Pager:draw(ops, x, y, w, h)
  self.height_ = h
  local text = tostring(self.text or "")
  if self.cut ~= text then
    self.cut, self.lines_ = text, {}
    for l in (text:sub(-1) == "\n" and text or text .. "\n"):gmatch("([^\n]*)\n") do
      self.lines_[#self.lines_ + 1] = l:sub(-1) == "\r" and l:sub(1, -2) or l
    end
  end
  self.offset = clamp(self.offset, 0, #self.lines_ - h)
  for i = self.offset + 1, math.min(#self.lines_, self.offset + h) do
    local l = self.lines_[i]
    ops[#ops + 1] = line(x, y + i - self.offset - 1, w, flatten(self.row and self.row(l, i) or l, {}, {}))
  end
end

-- MARK: Layout

--- How long a node is by itself along a row or column; nil shares what is left.
local function own(n, across, width)
  local size = across and n.width or not across and n.height or nil
  if type(size) == "string" then
    local part = tonumber(size:match("^(%d+)%%$"))
    if not part then error("a size is a number of cells or a share like \"40%\", not \"" .. size .. "\"", 0) end
    return part, true
  end
  if size then return size end
  if n.grow then return nil end
  if n.kind == "rule" then return 1 end
  if n.kind == "text" then
    local lines, widest = linesOf(n, width)
    if across then return widest end
    return #lines
  end
  local along, total = (n.kind == "row") == across, 0
  for _, c in ipairs(n) do
    local s, share = own(c, across, width)
    if not s or share then return nil end
    total = along and total + s or math.max(total, s)
  end
  return total
end

local function asNode(c) return type(c) == "table" and c.kind and c or ui.text(c) end

local draw
local function split(n, ops, x, y, w, h)
  local across = n.kind == "row"
  local room, sizes, grows, left = across and w or h, {}, 0, across and w or h
  for i = 1, #n do
    n[i] = asNode(n[i])
    local s, share = own(n[i], across, across and room or w)
    if share then s = s * room // 100 end
    if s then sizes[i] = math.min(math.floor(s), left) left = left - sizes[i] else grows = grows + (n[i].grow or 1) end
  end
  local at = 0
  for i = 1, #n do
    if not sizes[i] then
      local g = n[i].grow or 1
      sizes[i] = math.floor(left * g / grows + 0.5)
      left, grows = left - sizes[i], grows - g
    end
    if across then draw(n[i], ops, x + at, y, sizes[i], h, true) else draw(n[i], ops, x, y + at, w, sizes[i], false) end
    at = at + sizes[i]
  end
end

function draw(n, ops, x, y, w, h, across)
  if w <= 0 or h <= 0 then return end
  if n.kind == "row" or n.kind == "column" then return split(n, ops, x, y, w, h) end
  if n.kind == "rule" then
    local s = styleOf(n)
    if s.dim == false then s = { dim = true } end
    s.text = across and "│" or ("─"):rep(w)
    for i = 0, across and h - 1 or 0 do ops[#ops + 1] = line(x, y + i, w, { s }) end
    return
  end
  if n.kind == "text" then
    if n.click then areas[#areas + 1] = { node = n, x = x, y = y, w = w, h = h } end
    local lines, fill = linesOf(n, w), n.fill and styleOf(n) or nil
    for i = 1, fill and h or math.min(h, #lines) do ops[#ops + 1] = line(x, y + i - 1, w, lines[i] or {}, fill) end
    return
  end
  if n.draw then
    areas[#areas + 1] = { node = n, x = x, y = y, w = w, h = h, widget = true }
    return n:draw(ops, x, y, w, h)
  end
  error("a view is made of cx.ui.text, row, column, rule, list and pager", 0)
end

local function show(o)
  areas, frame = {}, frame + 1
  local ops, root = {}, asNode(o.view())
  -- What has the keys has to be known before it is drawn.
  local first, there
  local function look(n)
    if type(n) ~= "table" then return end
    if n.draw and n.kind then first = first or n; there = there or n == focused return end
    if n.kind == "row" or n.kind == "column" then for _, c in ipairs(n) do look(c) end end
  end
  look(root)
  if not there then focused = first end
  draw(root, ops, 0, 0, cols, rows)
  call("ui-draw", { ops = ops })
end

-- MARK: Running

--- The list or pager that gets the keys; tab and clicks move it too.
function ui.focus(w) if w then focused = w end return focused end
function ui.size() return cols, rows end
function ui.quit(status) ending = status or 0 end

local function timer(seconds, again, f)
  if type(seconds) ~= "number" or not (seconds >= 0) or type(f) ~= "function" then error("give a number of seconds and a function", 3) end
  local t = { due = now + seconds, again = again and math.max(seconds, 0.02), f = f }
  timers[#timers + 1] = t
  return function() t.f = nil end
end
function ui.after(seconds, f) return timer(seconds, false, f) end
function ui.every(seconds, f) return timer(seconds, true, f) end

--- Runs a command while the screen goes on. A list is its words, taken as
--- they are; text is a line for the shell.
function ui.exec(command, o, done)
  if type(o) == "function" then o, done = {}, o end
  o = o or {}
  local words = type(command) == "table" and command or nil
  local id = call("ui-exec", { argv = words, line = not words and command or nil, cwd = o.cwd })
  waiting[id] = done or function() end
  return function()
    if not waiting[id] then return end
    waiting[id] = nil
    call("ui-cancel", { id = id })
  end
end

--- What is in a folder: a list of { name, kind = "folder"|"file"|"other", size, modified, link }.
--- Of a link, all but the name is of what it leads to.
function ui.files(path) return call("ui-files", { path = path }) end
--- The same of one file or folder; nil if there is none.
function ui.file(path) return call("ui-file", { path = path }) end

--- Where a program is that comes with Conterm X for machines without one of
--- their own, such as nvim on a Mac; nil if none does.
function ui.bundled(name) return call("ui-bundled", { name = name }) end

-- What is done to files goes on beside everything else, and never replaces one
-- that is there. In the end `done` is told of the steps, each { from, to }, and
-- of what went wrong after them.
local function work(what, o, done)
  o.what = what
  waiting[call("ui-work", o)] = done or function() end
end
--- Into a folder. A name that is taken there gets a number: report 2.pdf.
function ui.copy(paths, folder, done) work("copy", { paths = paths, to = folder }, done) end
function ui.move(paths, folder, done) work("move", { paths = paths, to = folder }, done) end
--- To another path, which has to be free.
function ui.rename(path, to, done) work("rename", { paths = { path }, to = to }, done) end
--- Makes a folder.
function ui.folder(path, done) work("folder", { to = path }, done) end
--- Into the Trash of the machine.
function ui.trash(paths, done) work("trash", { paths = paths }, done) end
--- Takes back what was moved, renamed or put into the Trash.
function ui.back(steps, done) work("back", { steps = steps }, done) end

--- What the plugin is started with when its pane comes back after a restart.
function ui.resume(...) call("ui-resume", { args = { ... } }) end

local function move(step)
  local widgets, at = {}, 1
  for _, a in ipairs(areas) do
    if a.widget then widgets[#widgets + 1] = a.node; if a.node == focused then at = #widgets end end
  end
  if #widgets > 0 then focused = widgets[(at - 1 + step) % #widgets + 1] end
end

local function handle(o, e)
  if e.type == "ask" then o.ask(e)
  elseif e.type == "key" then
    if o.key and o.key(e.key) then return end
    if focused and focused:key(e.key) then return end
    if e.key == "tab" then move(1) elseif e.key == "shift-tab" then move(-1) end
  elseif e.type == "paste" then
    if o.paste then o.paste(e.text) end
  elseif e.type == "click" or e.type == "wheel" then
    for i = #areas, 1, -1 do
      local a = areas[i]
      if e.x >= a.x and e.x < a.x + a.w and e.y >= a.y and e.y < a.y + a.h then
        if e.type == "wheel" then if a.widget then a.node:scroll(e.up and -3 or 3) end return end
        if a.widget then a.node:click(e.x - a.x, e.y - a.y) focused = a.node
        else a.node.click(e.button) end
        return
      end
    end
  elseif e.type == "done" then
    local f = waiting[e.id]
    waiting[e.id] = nil
    if f then f(e.status, e.output, e.cut) end
  elseif e.type == "worked" then
    local f = waiting[e.id]
    waiting[e.id] = nil
    if f then f(e.steps, e.problem) end
  elseif e.type == "interrupt" then ending = 130 end
end

local function loop(o)
  local fresh = true
  while not ending do
    if fresh and o.view then show(o) end
    local due
    for _, t in ipairs(timers) do if t.f then due = math.min(due or t.due, t.due) end end
    local v = call("ui-next", { timeout = due and math.max(0, due - now) })
    cols, rows, now = v.cols, v.rows, v.now
    fresh = #v.events > 0
    for _, e in ipairs(v.events) do
      if ending then break end
      handle(o, e)
    end
    local kept = {}
    -- A timer may set another, which waits for the next turn.
    local all = timers
    timers = {}
    for _, t in ipairs(all) do
      if t.f and t.due <= now and not ending then
        fresh = true
        t.f()
        if t.again then t.due = now + t.again else t.f = nil end
      end
      if t.f then kept[#kept + 1] = t end
    end
    for _, t in ipairs(timers) do kept[#kept + 1] = t end
    timers = kept
  end
end

waiting, timers = {}, {}

--- { view = function() return cx.ui.column { … } end, key = function(k) … end,
---   title = "…", paste = function(text) … end }
--- `key` gets a key first and keeps it by returning true. Ends with cx.ui.quit.
function ui.run(o)
  if type(o) ~= "table" or type(o.view) ~= "function" then
    error("write it as cx.ui.run { view = function() return cx.ui.text(\"Hello\") end }", 2)
  end
  if running then error("cx.ui is already running", 2) end
  local v = call("ui-start", { title = o.title })
  running, ending = true, nil
  -- Timers set before have waited for this.
  for _, t in ipairs(timers) do t.due = t.due - now + v.now end
  cols, rows, now = v.cols, v.rows, v.now
  local ok, e = pcall(loop, o)
  running = false
  call("ui-stop", {})
  waiting, timers = {}, {}
  if not ok then error(e, 0) end
  return ending
end

cx.ui = ui

-- MARK: Blocks

local function fields(t)
  local out = {}
  for i, f in ipairs(t or {}) do
    out[i] = type(f) == "table" and { name = f[1], kind = f[2], about = f[3], required = f.required, options = f.options, path = f.path, pane = f.pane, page = f.page } or {}
  end
  return out
end

--- What is given by name, in an order that is always the same.
local function named(t, more)
  local out = {}
  for name, d in pairs(t or {}) do
    if type(name) ~= "string" or type(d) ~= "table" then error("methods, events and streams are given by name, each as a table", 0) end
    local v = { name = name, about = d[1], gives = fields(d.gives) }
    if more then more(v, d) end
    out[#out + 1] = v
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

local block = {}
block.__index = block
--- Changes some of the state, and tells who watches.
function block:set(new)
  for k, v in pairs(call("block-state", { state = new })) do self.state[k] = v end
end
function block:clear(...)
  call("block-clear", { names = { ... } })
  for _, k in ipairs { ... } do self.state[k] = nil end
end
function block:tell(name, data) call("block-tell", { name = name, data = data }) end
--- Tells the user something, wherever they are. `asks`: they have to do something
--- about it. `pane`: the one to go to, when it isn't this block's.
function block:notify(title, text, o) call("block-notify", { title = title, text = text, asks = o and o.asks, pane = o and o.pane }) end
--- A program as the server wants it. A table without a command is the shell.
local function declared(program, level)
  if type(program) == "string" then program = { command = program } end
  if type(program) ~= "table" then error('say what runs in the terminal: terminal = "htop", or a function that returns that', level) end
  local command, env = program.command or program[1], {}
  if program.shell and command then error("a program in the terminal has a command or a shell, not both", level) end
  for k, v in pairs(program.env or {}) do env[k] = v end
  if program.shell then env.SHELL = program.shell end
  return { command = command, folder = program.folder, env = env }
end
--- Starts the program of its terminal, in place of the one that runs: what
--- `terminal` says, or another.
function block:start(program)
  program = program or self.program
  if type(program) == "function" then program = program(self) end
  if type(program) == "string" then program = { command = program } end
  call("block-start-program", declared(program, 3))
end
--- Types into its terminal.
function block:type(text, enter) call("block-type", { text = text, enter = enter == true }) end
--- Ends the program in its terminal.
function block:stop() call("block-stop", {}) end
--- Asks something of the page that the block shows, in the app that has it open:
--- read, act, picture, log, wait or run. `done` is told what it gave, or nil and
--- why it gave nothing. `args.timeout` is how many seconds it may take.
function block:page(what, args, done)
  if type(args) == "function" then args, done = nil, args end
  args = args or {}
  waiting["page " .. call("block-page", { what = what, args = args, within = args.timeout })] = done or function() end
end
--- Ends the block for good.
function block:finish() call("block-close", {}) end

-- What blocks of a type keep for good, whoever has them open: a journal, which is
-- only ever added to. It has a folder for files that belong to it.
local store = {}
store.__index = store
--- The names there are stores of.
function ui.stores() return call("block-stores", {}) end
--- The store of this name. Each type has its own.
function ui.store(name)
  local v = call("block-store", { name = name })
  return setmetatable({ name = name, folder = v.folder }, store)
end
--- What was added after the entry of this number, or all; and how many there are.
function store:read(after)
  local v = call("block-store-read", { name = self.name, after = after or 0 })
  return v.entries, v.last
end
--- Adds an entry and gives its number. `seen` is the last that was read: with
--- another one after it nothing is added, and there is no number. Whoever decides
--- by what is there reads that first, and decides again.
function store:add(entry, seen)
  local n = call("block-store-add", { name = self.name, entry = entry, seen = seen })
  return n or nil
end

--- Returned by a method whose answer comes later, by its third argument.
block.later = setmetatable({}, { __name = "later" })

--- There is nothing to do for the file once it has been read, so its block
--- needs no process of its own.
local function isDeclared(d)
  local kind = type(d.terminal)
  if kind ~= "string" and kind ~= "table" or #timers > 0 then return false end
  for _, k in ipairs { "state", "methods", "events" } do if next(d[k] or {}) ~= nil then return false end end
  return not (d.view or d.open or d.close or next(d.on or {}))
end

local function serve(d, kind)
  if type(d) ~= "table" then error("the file must return a table that says what the block is", 0) end
  if d.methods and d.methods.view then error("write view beside methods: view = function(self) return { title = … } end", 0) end
  if d.view then
    if type(d.view) ~= "function" then error("view must be a function", 0) end
    d.methods = d.methods or {}
    -- What it is said to take and give is the same for all.
    d.methods.view = { "view", effect = "look", run = d.view }
  end
  if d.on and not d.terminal then error("on is for what happens in the terminal, and there is none: add terminal = …", 0) end
  local hears = {}
  for name, f in pairs(d.on or {}) do
    if name ~= "ended" and name ~= "command" and name ~= "agent" then error("on has ended, command and agent, and no " .. tostring(name), 0) end
    if type(f) ~= "function" then error("on." .. name .. " must be a function", 0) end
    hears[#hears + 1] = name
  end
  local known, unknown = {}, {}
  for k in ("api about takes again unsaved kept state methods events streams view open close terminal on"):gmatch("%S+") do known[k] = true end
  for k in pairs(d) do if not known[k] then unknown[#unknown + 1] = tostring(k) end end
  table.sort(unknown)
  call("block-contract", {
    api = d.api, unknown = unknown, terminal = d.terminal ~= nil, hears = hears,
    declares = isDeclared(d) and declared(d.terminal, 0) or nil,
    type = kind, about = d.about, takes = fields(d.takes), again = d.again, unsaved = d.unsaved, kept = d.kept, state = fields(d.state), events = named(d.events),
    streams = named(d.streams, function(v, s) v.at = s.at end),
    methods = named(d.methods, function(v, m)
      if type(m.run) ~= "function" then error(v.name .. " has no run = function(self, args) … end", 0) end
      v.effect, v.takes, v.long, v.page = m.effect, fields(m.takes), m.long, m.page
    end),
  })
  local self = setmetatable({ state = {}, program = d.terminal }, block)

  local function ask(e)
    if e.open then
      self.id, self.args = e.open.id, e.open.args or {}
      -- Checked and kept already, so there is nobody to tell.
      self.state = e.open.state or {}
      if d.open then d.open(self, self.args, e.open.state ~= nil) end
      call("block-opened", { state = self.state })
      -- After a restart of the server its program may still be there.
      if d.terminal and not e.open.running then
        self.resume = e.open.resume
        self:start()
        self.resume = nil
      end
    elseif e.heard then
      local ok, why = pcall(d.on[e.heard], self, e.data or {})
      if not ok then print(tostring(why)) end
    elseif e.call then
      local answered = false
      local function done(result, why)
        if answered then return end
        answered = true
        call("block-answer", { call = e.call, method = e.method, result = result, error = why and tostring(why) })
      end
      local ok, v = pcall(d.methods[e.method].run, self, e.args or {}, done)
      if not ok then done(nil, v) elseif v ~= block.later then done(v) end
    elseif e.page then
      local f = waiting["page " .. e.page]
      waiting["page " .. e.page] = nil
      if f then f(not e.error and (e.data or {}) or nil, e.error) end
    elseif e.close then
      if d.close then d.close(self) end
      ending = 0
    end
  end

  local started = call("block-start", {})
  now, self.folder = started.now, started.folder
  -- Timers set while the file was read have waited for this.
  for _, t in ipairs(timers) do t.due = t.due + now end
  running, ending = true, nil
  loop { ask = ask }
  os.exit(ending)
end

return serve
"""#
