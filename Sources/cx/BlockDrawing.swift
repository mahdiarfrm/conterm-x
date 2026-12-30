import CxCore
import Foundation

/// A block drawn as text, which is what `cx attach` shows of one: anywhere a
/// terminal is, whatever the app knows.
private let blockDrawing = #"""
local ui, id, host = cx.ui, ...
local far = host and cx.host(host) or cx
local view, why, sure = nil, nil, nil
local list, pager = ui.list {}, ui.pager {}
-- What there is to see of one row, and which.
local closer, of
local near, reader = ui.list {}, ui.pager {}

local function ask(method, args)
  local ok, v = pcall(far.block.call, id, method, args or {}, { timeout = 10 })
  if ok then why = nil return v end
  why = tostring(v):gsub("^.*cx%.block: ", "")
  if why:find("no such block", 1, true) then ui.quit(0) end
end
local shown
-- What is being typed: { text, call, into }, and `field`, its place among the
-- parts, or else `title`, the action that asked for it.
local typing

local function base64(s)
  local set, out = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", {}
  for i = 1, #s, 3 do
    local a, b, c = s:byte(i, i + 2)
    local n = a << 16 | (b or 0) << 8 | (c or 0)
    for k = 0, 3 do
      local at = (n >> (18 - 6 * k) & 63) + 1
      out[#out + 1] = (k == 2 and not b or k == 3 and not c) and "=" or set:sub(at, at)
    end
  end
  return table.concat(out)
end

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

--- The changes of a file, a row for each line. Something can be said about one
--- by choosing it, if the block takes that.
local function changed(p, out)
  local notes, old, new, a, b, shown = {}, 0, 0, 0, 0, 0
  for _, n in ipairs(p.notes or {}) do
    local at = n.line and (n.was and "-" or "+") .. n.line or ""
    notes[at] = notes[at] or {}
    table.insert(notes[at], n)
  end
  local function noted(at)
    for _, n in ipairs(notes[at] or {}) do
      for i, l in ipairs(wrapped(n.text, true)) do out[#out + 1] = { say = { "     ▏ ", { l, bold = true }, i == 1 and n.detail and { "  " .. n.detail, dim = true } } } end
    end
    notes[at] = nil
  end
  noted("")
  local function line(sign, number, text, color)
    local r = { drawn = { { ("%4d "):format(number), dim = true }, { sign .. " " .. text:gsub("\t", "    "), fg = color } } }
    if p.call then
      local args = { [p.at] = number }
      if sign == "-" and p.was then args[p.was] = true end
      for name, v in pairs(p.call.args or {}) do args[name] = v end
      r.comment = { title = "About line " .. number, text = "", call = { method = p.call.method, args = args }, into = p.into }
    end
    out[#out + 1] = r
  end
  for l in (p.text .. "\n"):gmatch("([^\n]*)\n") do
    local sign, rest = l:sub(1, 1), l:sub(2)
    if a > 0 or b > 0 then
      if sign == "+" then line("+", new, rest, "green") noted("+" .. new) new, b = new + 1, b - 1
      elseif sign == "-" then line("-", old, rest, "red") noted("-" .. old) old, a = old + 1, a - 1
      elseif sign ~= "\\" then line(" ", new, rest) noted("+" .. new) old, new, a, b = old + 1, new + 1, a - 1, b - 1 end
      shown = new - 1
    else
      local o, on, n, nn, within = l:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@ ?(.*)")
      if o then
        old, new, a, b = tonumber(o), tonumber(n), tonumber(on) or 1, tonumber(nn) or 1
        if a == 0 then old = old + 1 end
        if b == 0 then new = new + 1 end
        if new - 1 > shown then out[#out + 1] = { say = { { ("     ⋯ %d lines  %s"):format(new - 1 - shown, within), dim = true } } } end
      end
    end
  end
  -- Of lines that aren't shown here.
  for at in pairs(notes) do
    out[#out + 1] = { say = { { "     line " .. at:sub(2), dim = true } } }
    noted(at)
  end
end

--- Rows with the headings of their groups, and what they have to say below them.
local function grouped(all)
  local out, group = {}, nil
  for _, r in ipairs(all) do
    if r.group and r.group ~= group then
      if #out > 0 then out[#out + 1] = { say = "" } end
      out[#out + 1] = { say = { { r.group, bold = true, dim = true } } }
    end
    group = r.group
    out[#out + 1] = r
    for i, l in ipairs(r.text and wrapped(r.text, true) or {}) do
      if i > 3 then break end
      out[#out + 1] = { say = { "   ", { l, dim = true } } }
    end
  end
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
      for _, r in ipairs(grouped(p.rows)) do out[#out + 1] = r end
    elseif p.kind == "changes" then changed(p, out)
    elseif p.kind == "image" or p.kind == "file" then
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
local read
local function look(r)
  local v = ask("view", { of = r.id })
  if not v then closer, read = nil, nil return end
  closer, of = v, r
  near.items = v.parts and rows(v.parts) or grouped(v.rows or {})
  if v.text and v.text ~= read then reader:show(v.text) end
  read = v.text
end
-- What the block has as selected, as far as is known here, and what stops the
-- timer that is about to tell it something else.
local told, telling
local function tell()
  if telling then telling() end
  telling = ui.after(0.12, function()
    telling = nil
    local r = list:current()
    if not (r and r.id and view.choose) then return end
    local call, args = view.choose.call, { [view.choose.into] = { r.id } }
    for name, v in pairs(call.args or {}) do args[name] = v end
    told = { [r.id] = true }
    ask(call.method, args)
  end)
end
--- Goes to what the block says is selected, when that is news.
local function follow()
  if not view.choose or telling then return end
  local ok, all = pcall(far.block.list)
  for _, b in ipairs(ok and all or {}) do
    if b.id == id then
      local now, isNews, isHere = {}, told == nil, false
      for _, one in ipairs(b.state[view.choose.at] or {}) do now[one], isNews = true, isNews or not told[one] end
      told = now
      local r = list:current()
      isHere = r and now[r.id]
      for i, r in ipairs(isNews and not isHere and list.items or {}) do if now[r.id] then list.selected = i break end end
    end
  end
end
-- To select once it is there.
local coming
local function refresh()
  local v = ask("view")
  if not v then return end
  local isSame = view and view.title == v.title
  if not isSame then list.selected, closer = 1, nil end
  view = v
  -- Rows come and go above the selected one, which stays the one it is: what is
  -- pressed next is meant for it.
  local on = isSame and list:current()
  list.items = v.parts and rows(v.parts) or grouped(v.rows or {})
  for i, r in ipairs(on and on.id and list.items or {}) do if r.id == on.id then list.selected = i break end end
  local new
  for i, r in ipairs(coming and list.items or {}) do
    if r.id == coming then list.selected, coming, new = i, nil, r break end
  end
  if new and v.choose then tell() else follow() end
  if closer then
    -- Of the row as it is now, or of the one that took its place.
    local now = new
    for _, r in ipairs(list.items) do if r.id == of.id then now = r end end
    if now and now.view then look(now) else closer = nil end
  end
  if v.text and v.text ~= shown then shown = v.text pager:show(v.text) end
end
local function act(call)
  sure = nil
  local gave = ask(call.method, call.args)
  if not gave then return end
  if type(gave) == "table" then
    coming = gave.row
    -- Without an app there is nobody to go there.
    if gave.pane then pcall(far.focus, gave.pane) end
    -- The clipboard is that of the terminal this is drawn in, wherever it is.
    if gave.copy then io.write("\27]52;c;" .. base64(gave.copy) .. "\7") io.flush() end
  end
  refresh()
end

list.heading = function(r) return r.say ~= nil end
list.row = function(r)
  if r.say then return { " ", r.say } end
  if r.drawn then return r.drawn end
  if r.field then
    if typing and typing.field == r.field then return { " ", { r.title, bold = true }, "  ", typing.text, "▏" } end
    return { " ", { r.title, bold = true }, "  ", { r.typed or "press enter to type", dim = true } }
  end
  return { " ", { r.title, bold = r.icon == "folder" }, r.detail and { "  ", r.detail, dim = true } }
end
-- Set below, where actions are.
local press
list.open = function(r)
  for _, a in ipairs(r.actions or {}) do if a.key == "enter" then press(a) return end end
  if r.drawn then typing = r.comment return end
  if r.field then typing = { field = r.field, text = r.typed or "", call = r.call, into = r.into } return end
  if r.call or r.instead then act(r.call or r.instead) elseif r.file or r.pane then
    local ok, e = pcall(r.pane and far.focus or far.open, r.pane or r.file)
    why = not ok and tostring(e) or nil
  end
end

near.heading, near.row, near.open = list.heading, list.row, list.open
list.select = function() if view.choose then tell() end end

--- The way to what is shown, with its end when all of it doesn't fit.
local function way(place, detail)
  local room, out = (ui.size() or 80) - 3 - (detail and utf8.len(detail) + 2 or 0), {}
  for i = #place.trail, 1, -1 do
    local title = place.trail[i].title
    room = room - (utf8.len(title) or #title) - 3
    if room < 2 and #out > 0 then table.insert(out, 1, { "… › ", dim = true }) break end
    table.insert(out, 1, #out == 0 and { title, bold = true } or { title, " › ", dim = true })
  end
  return out
end
local function go()
  local p = view and view.place
  if p and p.call then typing = { title = "Go to", text = p.typed or "", call = p.call, into = p.into } return true end
end

function press(a)
  if a.confirm and sure ~= a.title then sure = a.title return end
  if a.into then
    sure = nil
    typing = { title = a.title, text = tostring((a.call.args or {})[a.into] or ""), call = a.call, into = a.into }
  else act(a.call) end
end

--- What the field at the end of the list is for.
local function write()
  local f = view and view.field
  if f then sure, typing = nil, { title = f.title, text = "", call = f.call, into = f.into } return true end
end

-- The number of each action, which stays its own while others come and go:
-- who presses one twice must not do something else the second time. And which
-- are of the selected row.
local was = {}
local function numbered()
  local by, new, its = {}, {}, {}
  local function add(a)
    local key = a.call.method .. " " .. (a.icon or a.title)
    local n = was[key]
    if n and not by[n] then by[n] = a else new[#new + 1] = { key, a } end
  end
  for _, a in ipairs(view and view.actions or {}) do add(a) end
  if view then for _, a in ipairs((closer and of or list:current() or {}).actions or {}) do its[a] = true add(a) end end
  for _, one in ipairs(new) do
    local n = 1
    while by[n] do n = n + 1 end
    by[n], was[one[1]] = one[2], n
  end
  return by, its
end

refresh()
ui.every(1, refresh)
local status = ui.run {
  title = "block",
  view = function()
    if not view then return ui.text({ why or "", dim = true }) end
    -- Those of the selected row on a line of their own, for all have to fit.
    local lines, by, its = { {}, {} }, numbered()
    for i = 1, 9 do
      local a = by[i]
      if a then
        local keys = lines[its[a] and 2 or 1]
        keys[#keys + 1] = ui.text({ { i .. " ", bold = true }, { a.title, dim = not a.on }, "   " }, { click = function() press(a) end })
        if sure == a.title then lines = { { ui.text({ { i .. " again: ", bold = true }, a.confirm }) }, {} } break end
      end
    end
    if view.place and view.place.call and not sure then
      lines[1][#lines[1] + 1] = ui.text({ { "g ", bold = true }, { "Go to…", dim = true } }, { click = go })
    end
    if view.field and not sure then
      lines[1][#lines[1] + 1] = ui.text({ { "a ", bold = true }, { view.field.title, dim = true } }, { click = write })
    end
    if typing and typing.title then lines = { { ui.text({ " ", { typing.title, bold = true }, "  ", (typing.text:gsub("\n", " ↵ ")), "▏" }) }, {} } end
    for _, keys in ipairs(lines) do keys.height = 1 end
    local v = closer or view
    return ui.column {
      -- No nil among them, which would be the end of the list.
      ui.text({ " ", closer and { view.title, " › ", dim = true } or "",
                v.place and #v.place.trail > 0 and way(v.place, v.detail) or { v.title, bold = true }, v.detail and { "  ", v.detail, dim = true } }),
      ui.rule(),
      (v.parts or v.rows) and (closer and near or list) or v.text and (closer and reader or pager) or ui.text({ " ", v.note or "", dim = true }, { grow = 1 }),
      why and ui.text({ " ", why, fg = "red" }, { height = 1 }),
      #lines[1] > 0 and ui.row(lines[1]),
      #lines[2] > 0 and ui.row(lines[2]),
    }
  end,
  paste = function(text) if typing then typing.text = typing.text .. text:gsub("[\r\n]+", " ") end end,
  key = function(k)
    if typing then
      if k == "esc" then typing = nil
      elseif k == "enter" then
        local t, args = typing, {}
        typing = nil
        for name, v in pairs(t.call.args or {}) do args[name] = v end
        args[t.into] = t.text
        act({ method = t.call.method, args = args })
      elseif k == "backspace" then typing.text = typing.text:sub(1, (utf8.offset(typing.text, -1) or 1) - 1)
      elseif k == "space" then typing.text = typing.text .. " "
      elseif utf8.len(k) == 1 then typing.text = typing.text .. k end
      return true
    end
    if closer and (k == "space" or k == "esc" or k == "backspace" or k == "left") then closer = nil return true end
    -- What is only read can't be selected, and must be seen to its end too.
    local step = ({ up = -1, k = -1, down = 1, j = 1, pageup = -10, pagedown = 10, space = 10 })[k]
    local v, its = closer or view, closer and near or list
    if step and v and v.parts then
      local found
      for _, r in ipairs(its.items) do found = found or not r.say end
      if not found then its:scroll(step) return true end
    end
    local now = list:current()
    if k == "space" and now and now.view then look(now) return true end
    local n = math.tointeger(tonumber(k))
    local a = n and view and numbered()[n]
    if a then press(a) return true end
    sure = nil
    if k == "g" and go() or k == "a" and write() then return true end
    if k == "right" and not closer and now and now.call then act(now.call) return true end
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
