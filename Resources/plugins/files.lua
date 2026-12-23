-- A file browser: cx plugin run files [folder]
local ui = cx.ui
local folder, from = ".", os.getenv("CX_PLUGIN_PANE")
do
  local i = 1
  while arg[i] do
    if arg[i] == "--pane" then from = arg[i + 1] i = i + 2 else folder = arg[i] i = i + 1 end
  end
end

local hidden, note = false, nil
local files, preview

local function join(dir, name) return (dir == "/" and "" or dir) .. "/" .. name end

local function size(n)
  if n < 1000 then return n .. " B" end
  for _, unit in ipairs { "kB", "MB", "GB" } do
    n = n / 1000
    if n < 1000 then return string.format(n < 10 and "%.1f %s" or "%.0f %s", n, unit) end
  end
  return string.format("%.1f TB", n / 1000)
end

local function look(f)
  local path = join(folder, f.name)
  if f.kind == "folder" then
    local ok, inside = pcall(ui.files, path)
    if not ok then return preview:show(inside) end
    local names = {}
    for i, x in ipairs(inside) do
      if i > 200 then names[i] = "…" break end
      names[i] = x.name .. (x.kind == "folder" and "/" or "")
    end
    return preview:show(#names > 0 and table.concat(names, "\n") or "Empty")
  end
  -- Reading a pipe or a device could wait for ever.
  if f.kind ~= "file" then return preview:show("Not a file") end
  local h, e = io.open(path, "rb")
  if not h then return preview:show(e) end
  local text = h:read(65536) or ""
  h:close()
  preview:show(text:find("\0", 1, true) and "Not text" or text)
end

local function go(dir, name)
  local ok, all = pcall(ui.files, dir)
  if not ok then note = all return end
  folder, files.items, files.selected = dir, {}, 1
  for _, f in ipairs(all) do
    if hidden or f.name:sub(1, 1) ~= "." then
      files.items[#files.items + 1] = f
      if f.name == name then files.selected = #files.items end
    end
  end
  if from then ui.resume(folder, "--pane", from) else ui.resume(folder) end
  if files:current() then look(files:current()) else preview:show("") end
end

local function up()
  if folder ~= "/" then go(folder:match("^(.+)/[^/]*$") or "/", folder:match("[^/]*$")) end
end

files = ui.list {
  width = "40%",
  empty = "Nothing here",
  row = function(f)
    if f.kind == "folder" then return { f.name .. "/", fg = "blue", bold = true } end
    return { f.name, f.kind == "file" and { "  " .. size(f.size), dim = true } }
  end,
  select = look,
  open = function(f) if f.kind == "folder" then go(join(folder, f.name)) else ui.focus(preview) end end,
}
preview = ui.pager {}

-- The pane this was opened beside, or the only other one of the session.
local function neighbour()
  local me = os.getenv("CX_PANE")
  for _, s in ipairs(cx.sessions()) do
    local others, mine = {}, false
    for _, p in ipairs(s.panes) do
      if p == me then mine = true else others[#others + 1] = p end
      if p == from and from ~= me then return p end
    end
    if mine and #others == 1 then return others[1] end
  end
end

local function type_()
  local f = files:current()
  if not f then return end
  local path = join(folder, f.name)
  -- A shell would act on these as keys, even between quotes.
  if path:find("%c") then note = "The name has control characters in it" return end
  local ok, pane = pcall(neighbour)
  if not ok or not pane then note = "No one pane beside this to type into" return end
  local typed, e = pcall(cx.send, pane, "'" .. path:gsub("'", "'\\''") .. "' ")
  note = typed and "Typed " .. f.name or e
end

local status, where = cx.exec("pwd", { cwd = folder })
if status ~= 0 then io.stderr:write(where, "\n") os.exit(1) end
go(where)

status = ui.run {
  title = "Files",
  view = function()
    return ui.column {
      ui.text({ folder, bold = true }, { height = 1 }),
      ui.rule(),
      ui.row { files, ui.rule(), preview, grow = 1 },
      ui.text(note or "enter open  ← up  t type the path  o open in the app  . hidden  q quit", { dim = true, height = 1 }),
    }
  end,
  key = function(k)
    note = nil
    local f = files:current()
    if k == "q" then ui.quit()
    elseif k == "left" or k == "h" or k == "backspace" then
      if ui.focus() == preview then ui.focus(files) else up() end
    elseif k == "right" or k == "l" then
      if f and ui.focus() == files then files.open(f) end
    elseif k == "." then hidden = not hidden go(folder, f and f.name)
    elseif k == "r" then go(folder, f and f.name)
    elseif k == "t" then type_()
    elseif k == "o" and f then
      local ok, e = pcall(cx.open, join(folder, f.name))
      note = ok and "Opened " .. f.name or e
    else return false end
    return true
  end,
}
os.exit(status)
