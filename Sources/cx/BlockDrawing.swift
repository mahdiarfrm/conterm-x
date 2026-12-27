import CxCore
import Foundation

/// A block drawn as text, which is what `cx attach` shows of one: anywhere a
/// terminal is, whatever the app knows.
private let blockDrawing = #"""
local ui, id, host = cx.ui, ...
local far = host and cx.host(host) or cx
local view, why, sure = nil, nil, nil
local list, pager = ui.list {}, ui.pager {}

local function ask(method, args)
  local ok, v = pcall(far.block.call, id, method, args or {}, { timeout = 10 })
  if ok then why = nil return v end
  why = tostring(v):gsub("^.*cx%.block: ", "")
  if why:find("no such block", 1, true) then ui.quit(0) end
end
local shown
-- What is being typed into which field, by its place among the parts.
local typing, typed = nil, ""

--- Text in lines that fit, without the marks of Markdown for prose.
local function wrapped(s, prose)
  local out, wide = {}, math.max(20, (ui.size() or 80) - 3)
  for l in (s .. "\n"):gmatch("(.-)\n") do
    if prose then l = l:gsub("%*%*(.-)%*%*", "%1"):gsub("`(.-)`", "%1"):gsub("%[(.-)%]%((.-)%)", "%1 (%2)") end
    while prose and utf8.len(l) and utf8.len(l) > wide do
      local cut = l:sub(1, utf8.offset(l, wide + 1) - 1)
      local at = cut:match("^.*()%s") or #cut + 1
      out[#out + 1] = l:sub(1, at - 1)
      l = l:sub(at):gsub("^%s+", "")
    end
    out[#out + 1] = l
  end
  while out[#out] == "" do out[#out] = nil end
  return out
end

--- The parts as rows of one list; those with `say` are only read.
local function rows(parts)
  local out = {}
  local function say(c) out[#out + 1] = { say = c } end
  for i, p in ipairs(parts) do
    if i > 1 then say("") end
    if p.title and p.kind ~= "field" and p.kind ~= "meter" then say({ { p.title, bold = true }, p.detail and { "  ", p.detail, dim = true } }) end
    if p.kind == "text" or p.kind == "prose" then
      for _, l in ipairs(wrapped(p.text, p.kind == "prose")) do
        local head = p.kind == "prose" and l:match("^#+%s+(.*)")
        say(head and { head, bold = true } or l)
      end
    elseif p.kind == "rows" then
      for _, r in ipairs(p.rows) do out[#out + 1] = r end
    elseif p.kind == "image" then
      out[#out + 1] = { title = "[" .. p.about .. "]", detail = p.file, file = p.file }
    elseif p.kind == "page" then
      out[#out + 1] = { title = "[" .. p.about .. "]", detail = p.url or "to be seen in the app", file = p.url }
    elseif p.kind == "meter" then
      local n = math.floor(p.value * 20 + 0.5)
      say({ p.title and { p.title, "  " }, ("━"):rep(n), { ("━"):rep(20 - n), dim = true }, ("  %d %%"):format(math.floor(p.value * 100 + 0.5)),
            p.detail and { "  ", p.detail, dim = true } })
    elseif p.kind == "field" then
      out[#out + 1] = { field = i, title = p.title or p.into, typed = p.typed, call = p.call, into = p.into }
    end
  end
  return out
end
local function refresh()
  local v = ask("view")
  if not v then return end
  if not view or view.title ~= v.title then list.selected = 1 end
  view = v
  list.items = v.parts and rows(v.parts) or v.rows or {}
  if v.text and v.text ~= shown then shown = v.text pager:show(v.text) end
end
local function act(call) sure = nil if ask(call.method, call.args) then refresh() end end

list.heading = function(r) return r.say ~= nil end
list.row = function(r)
  if r.say then return { " ", r.say } end
  if r.field then
    if typing == r.field then return { " ", { r.title, bold = true }, "  ", typed, "▏" } end
    return { " ", { r.title, bold = true }, "  ", { r.typed or "press enter to type", dim = true } }
  end
  return { " ", { r.title, bold = r.icon == "folder" }, r.detail and { "  ", r.detail, dim = true } }
end
list.open = function(r)
  if r.field then typing, typed = r.field, r.typed or "" return end
  if r.call then act(r.call) elseif r.file or r.pane then
    local ok, e = pcall(r.pane and far.focus or far.open, r.pane or r.file)
    why = not ok and tostring(e) or nil
  end
end

local function press(a)
  if a.confirm and sure ~= a.title then sure = a.title return end
  act(a.call)
end

refresh()
ui.every(1, refresh)
local status = ui.run {
  title = "block",
  view = function()
    if not view then return ui.text({ why or "", dim = true }) end
    local keys = {}
    for i, a in ipairs(view.actions or {}) do
      if i < 10 then
        keys[#keys + 1] = ui.text({ { i .. " ", bold = true }, { a.title, dim = not a.on }, "   " }, { click = function() press(a) end })
        if sure == a.title then keys = { ui.text({ { i .. " again: ", bold = true }, a.confirm }) } break end
      end
    end
    keys.height = 1
    return ui.column {
      ui.text({ " ", { view.title, bold = true }, view.detail and { "  ", view.detail, dim = true } }),
      ui.rule(),
      (view.parts or view.rows) and list or view.text and pager or ui.text({ " ", view.note or "", dim = true }, { grow = 1 }),
      why and ui.text({ " ", why, fg = "red" }, { height = 1 }),
      #keys > 0 and ui.row(keys),
    }
  end,
  paste = function(text) if typing then typed = typed .. text:gsub("[\r\n]+", " ") end end,
  key = function(k)
    if typing then
      if k == "esc" then typing = nil
      elseif k == "enter" then
        local r
        for _, at in ipairs(list.items) do if at.field == typing then r = at end end
        typing = nil
        if r then
          local args = {}
          for name, v in pairs(r.call.args or {}) do args[name] = v end
          args[r.into] = typed
          act({ method = r.call.method, args = args })
        end
      elseif k == "backspace" then typed = typed:sub(1, (utf8.offset(typed, -1) or 1) - 1)
      elseif k == "space" then typed = typed .. " "
      elseif utf8.len(k) == 1 then typed = typed .. k end
      return true
    end
    -- What is only read can't be selected, and must be seen to its end too.
    local step = ({ up = -1, k = -1, down = 1, j = 1, pageup = -10, pagedown = 10, space = 10 })[k]
    if step and view and view.parts then
      local found
      for _, r in ipairs(list.items) do found = found or not r.say end
      if not found then list:scroll(step) return true end
    end
    local n = tonumber(k)
    local a = n and view and (view.actions or {})[n]
    if a then press(a) return true end
    sure = nil
    if view and view.back and (k == "backspace" or k == "left") then act(view.back) return true end
  end,
}
return status == 130 and 0 or status
"""#

func drawBlock(_ id: String) -> Never {
    do { exit(try LuaEngine().run(code: blockDrawing, arguments: [id] + (host.map { [$0] } ?? []))) } catch { fail("\((error as? LuaFailure)?.text ?? "\(error)")") }
}

/// `cx block new`: a file that works, to be changed into something else.
private let starter = #"""
-- A block: see PLUGINS.md. Try it with
--   cx block open NAME --beside "$CX_PANE"
return {
  about = "A list of things to do.",
  state = { { "items", "list", "What there is to do", required = true } },
  open = function(self, args, again)
    if not again then self:set { items = { "Read this file", "Change it" } } end
  end,
  methods = {
    add = { "Adds something to do", takes = { { "what", "text", "What to do", required = true } },
      run = function(self, args)
        local items = self.state.items
        items[#items + 1] = args.what
        self:set { items = items }
      end },
    done = { "Takes something off the list", takes = { { "number", "integer", "Which one, from 1", required = true } },
      run = function(self, args)
        local items = self.state.items
        table.remove(items, args.number)
        self:set { items = items }
      end },
  },
  -- How it looks, for the apps and the terminal to draw. It is asked for again
  -- whenever the state changes.
  view = function(self)
    local rows = {}
    for i, what in ipairs(self.state.items) do
      rows[i] = { id = i .. " " .. what, title = what, icon = "check", call = { method = "done", args = { number = i } } }
    end
    return { title = "To do", detail = #rows .. " left", rows = rows, note = "Nothing left to do" }
  end,
}
"""#

func newBlock(_ name: String) throws {
    guard BlockContract.isName(name), name != "terminal" else { fail("a name has a-z, 0-9, - and _, and begins with a letter", 64) }
    let dir = (CxConfig.path as NSString).deletingLastPathComponent + "/blocks", path = "\(dir)/\(name).lua"
    guard access(path, F_OK) != 0 else { fail("\(path) is there already") }
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try (starter.replacingOccurrences(of: "NAME", with: name) + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    if json { try printJSON(["path": path]) } else { print(path) }
}
