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
local function refresh()
  local v = ask("view")
  if not v then return end
  if not view or view.title ~= v.title then list.selected = 1 end
  view = v
  list.items = v.rows or {}
  if v.text and v.text ~= shown then shown = v.text pager:show(v.text) end
end
local function act(call) sure = nil if ask(call.method, call.args) then refresh() end end

list.row = function(r)
  return { " ", { r.title, bold = r.icon == "folder" }, r.detail and { "  ", r.detail, dim = true } }
end
list.open = function(r)
  if r.call then act(r.call) elseif r.file then
    local ok, e = pcall(far.open, r.file)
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
      view.rows and list or view.text and pager or ui.text({ " ", view.note or "", dim = true }, { grow = 1 }),
      why and ui.text({ " ", why, fg = "red" }, { height = 1 }),
      #keys > 0 and ui.row(keys),
    }
  end,
  key = function(k)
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
    print(path)
}
