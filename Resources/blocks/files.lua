-- The files of a folder, and what one does with them. It uses nothing that
-- isn't there for every block, so it can be taken as an example: see "Blocks"
-- in PLUGINS.md.
local ui = cx.ui
-- How many rows are shown, and of a text how much.
local most, lines, bytes = 2000, 400, 64 * 1024

local function size(n)
  for _, unit in ipairs { "bytes", "KB", "MB", "GB" } do
    if n < 1000 or unit == "GB" then return (unit == "bytes" and "%d %s" or "%.1f %s"):format(n, unit) end
    n = n / 1000
  end
end

local kinds = {
  image = "png jpg jpeg gif heic webp svg tiff icns", archive = "zip gz tgz xz bz2 7z tar dmg pkg",
  code = "swift lua c h cpp m go rs py rb js ts tsx jsx json yml yaml toml sh zsh html css sql java kt",
}
-- What an editor of text has nothing to show of, besides pictures and archives.
local closed = {}
for e in ("pdf doc docx xls xlsx ppt pptx pages numbers key odt ods rtf epub mp3 m4a wav aiff flac aac mp4 m4v mov mkv avi webm "
  .. "ttf otf woff woff2 sqlite db o a so dylib exe bin wasm class jar pyc psd ai sketch fig blend"):gmatch("%S+") do closed[e] = true end
local icons = {}
for icon, all in pairs(kinds) do for e in all:gmatch("%S+") do icons[e] = icon end end
local function extension(name) return (name:match("^.+%.([^.]+)$") or ""):lower() end

--- A path without "..", from the folder it is seen from.
local function full(path, from)
  -- A name can begin with "~" too.
  if path == "~" or path:sub(1, 2) == "~/" then path = (os.getenv("HOME") or "") .. path:sub(2) end
  if path:sub(1, 1) ~= "/" then path = from .. "/" .. path end
  local parts = {}
  for p in path:gmatch("[^/]+") do
    if p == ".." then parts[#parts] = nil elseif p ~= "." then parts[#parts + 1] = p end
  end
  return "/" .. table.concat(parts, "/")
end
local function under(folder, name) return (folder == "/" and "" or folder) .. "/" .. name end
local function name_of(path) return path:match("[^/]+$") or "/" end
local function folder_of(path) return path:match("^(.+)/[^/]*$") or "/" end
local function is_gone(path)
  -- To its own name nothing is moved.
  local ok, _, code = os.rename(path, path)
  return not ok and code == 2
end
local function all_full(self, paths)
  if #paths == 0 then error("name at least one file", 0) end
  local out = {}
  for i, p in ipairs(paths) do
    if type(p) ~= "string" or p == "" then error("each of paths must be the path of a file", 0) end
    out[i] = full(p, self.state.folder)
  end
  return out
end
--- What a file can be called.
local function checked(name)
  if name:match("^%s*$") then error("a name can't be empty", 0) end
  if name == "." or name == ".." or name:find("[/%z]") then error("“" .. name .. "” can't be a name", 0) end
  return name
end
-- Without who says so. What it is about can have a colon too.
local function reason(e) return (tostring(e):gsub("^cx[%w_.]*: ", ""):gsub("^%S+:%d+: ", "")) end

--- What is shown of the folder, or why nothing can be.
local function read(self)
  local ok, all = pcall(ui.files, self.state.folder)
  if not ok then return nil, reason(all) end
  local out = {}
  for _, f in ipairs(all) do
    if self.state.hidden or f.name:sub(1, 1) ~= "." then out[#out + 1] = f end
  end
  return out, #all > 0 and "Only hidden files" or "Empty folder"
end

local function print_of(files)
  if not files then return "" end
  local out = {}
  for i, f in ipairs(files) do out[i] = f.name .. "\0" .. f.kind .. f.size .. " " .. f.modified end
  return table.concat(out, "\0")
end

local seen
local function look(self)
  local now = print_of((read(self)))
  if seen and seen ~= now then self:set { version = self.state.version + 1 } end
  seen = now
end

--- What a folder has, by name.
local function names_in(folder)
  local ok, all = pcall(ui.files, folder)
  local out = {}
  for _, f in ipairs(ok and all or {}) do out[f.name] = f end
  return out
end
--- Shows a folder, with these selected in it.
local function show(self, folder, names)
  local new = { folder = folder, selected = names }
  -- Nobody could see what was asked for.
  for _, n in ipairs(names) do if n:sub(1, 1) == "." then new.hidden = true end end
  if folder ~= self.state.folder or new.hidden and not self.state.hidden then seen = nil end
  self:set(new)
  look(self)
end

-- MARK: Doing something

-- What can be taken back, the latest last: { what, steps, copied }.
local undo = {}
local function told(self)
  if #undo > 0 then self:set { undo = undo[#undo].what } else self:clear("undo") end
end
local function counted(n) return n == 1 and "1 item" or n .. " items" end

-- Whether `doing` is what went wrong, which is read once.
local failed = false
local function calm(self) if failed then failed = false self:clear("doing") end end

--- What becomes of work on files: it is kept for Undo, and answered with. Work
--- that takes long is answered before it has ended, and says in the block how
--- it goes. `left` gives what a failed Undo has still to do.
local function finish(self, done, saying, what, copied, left)
  local over = false
  calm(self)
  local stop = {
    ui.after(0.5, function() self:set { doing = saying } end),
    ui.after(10, function() over = true done {} end),
  }
  return function(steps, problem)
    for _, f in ipairs(stop) do f() end
    self:clear("doing")
    if #steps > 0 and what then undo[#undo + 1] = { what = what, steps = steps, copied = copied } end
    if problem and left then undo[#undo + 1] = left(#steps) end
    if #undo > 50 then table.remove(undo, 1) end
    told(self)
    look(self)
    if over then
      if problem then failed = true self:set { doing = problem } end
    elseif problem then done(nil, problem)
    else
      local paths = {}
      for i, s in ipairs(steps) do paths[i] = s.to end
      -- The row to go to, if it is one of these.
      local row = paths[1] and folder_of(paths[1]) == self.state.folder and name_of(paths[1]) or nil
      if row then self:set { selected = { row } } end
      done { paths = paths, row = row }
    end
  end
end
--- Says which file a problem is about where that isn't one of the list's: the
--- name alone could be read as one that is there.
local function telling(self, paths, done)
  return function(gave, why)
    for _, p in ipairs(why and paths or {}) do
      local name = name_of(p)
      if folder_of(p) ~= self.state.folder and why:sub(1, #name + 2) == name .. ": " then why = p .. why:sub(#name + 1) break end
    end
    done(gave, why)
  end
end
--- Whether these were brought from another machine, each lot in a folder of its
--- own. To move them from there is all that is left of a copy.
local function brought(paths)
  for _, p in ipairs(paths) do if not p:find("/%.cache/conterm%-x/uploads/[^/]+/[^/]+$") then return false end end
  return true
end
local gives = {
  { "paths", "list", "Where they are now; missing while it still goes on" },
  { "row", "text", "The first of them in the list" },
}

--- Opens a block beside this one. If another machine keeps the session, this
--- one has no place for it, and who called puts it there.
local function beside(self, kind, args, down)
  local placed = false
  for _, b in ipairs(cx.block.list()) do if b.id == self.id then placed = b.session ~= nil end end
  return cx.block.open(kind, args, { cwd = self.state.folder, beside = placed and self.id or nil, down = placed and down })
end

-- The Neovim this one has opened last.
local mine
-- Whether the user has one, so that opening a text means to edit it: nil until the
-- shell has said so, which may take it a moment. The one that comes with Conterm X
-- opens only when it is asked for.
local has_editor
local function look_for_editor(self)
  ui.exec({ os.getenv("SHELL") or "/bin/sh", "-lc", "command -v nvim" }, {}, function(status)
    local was = has_editor
    has_editor = status == 0
    if has_editor ~= was then self:set { version = self.state.version + 1 } end
  end)
end
--- Where a pane is in a tab: what part of its width and height it has.
local function share(tree, id, wide, high)
  if not tree then return end
  if tree.pane then if tree.pane == id then return wide, high end return end
  local f = tree.fraction
  if tree.split == "horizontal" then
    local w, h = share(tree.first, id, wide * f, high)
    if w then return w, h end
    return share(tree.second, id, wide * (1 - f), high)
  end
  local w, h = share(tree.first, id, wide, high * f)
  if w then return w, h end
  return share(tree.second, id, wide, high * (1 - f))
end

--- One that can be asked to open a file: that, or another in the same tab. Or
--- where a new one has room: beside the list, or if that is narrow below it.
local function editor(self)
  local all, session = {}, nil
  for _, b in ipairs(cx.block.list()) do
    if b.id == self.id then session = b.session end
    if b.type == "nvim" and b.state.running then all[b.id] = true end
  end
  if mine and all[mine] then return mine end
  if not session then return end
  for _, tab in ipairs(cx.layout(session)) do
    local wide, high = share(tab.tree, self.id, 1, 1)
    if wide then
      for id in pairs(all) do if share(tab.tree, id, 1, 1) then return id end end
      return nil, wide < 0.7 and wide * 1.5 < high * 2
    end
  end
end

local function edit(self, path, done)
  local there, down = editor(self)
  if there then
    ui.exec({ "cx", "block", "call", there, "open", "file=" .. path }, function(status, said)
      if status == 0 then done { pane = there } else done(nil, (said:gsub("^cx: ", ""))) end
    end)
    return
  end
  local new = beside(self, "nvim", { file = path }, down)
  mine = new
  -- What is worked in gets the larger part. Without an app there are no sizes.
  pcall(cx.resize, self.id, down and "up" or "left", 18)
  -- It ends at once where there is no Neovim, which is better said here than
  -- by a shell in a new pane.
  local tries, stop = 0, nil
  stop = ui.every(0.1, function()
    tries = tries + 1
    local state
    for _, b in ipairs(cx.block.list()) do if b.id == new then state = b.state end end
    -- For a moment none runs, when the user has none and another is started.
    if state and not state.server and tries < 30 then return end
    stop()
    local none = "there is no nvim on this machine, or not where your shell looks"
    -- The pane says how to get one, and waits for it.
    if state and state.server == "" then has_editor = false return done(nil, none) end
    if state and (state.server or state.running) then
      if state.program and state.program ~= ui.bundled("nvim") then has_editor = true end
      return done { pane = new }
    end
    if state then cx.block.close(new) end
    has_editor = false
    self:set { version = self.state.version + 1 }
    done(nil, none)
  end)
end

-- MARK: Showing it

--- Text that any screen can show, or nil for what is no text.
local function text(path)
  local f, why = io.open(path, "rb")
  if not f then error(reason(why), 0) end
  local s = f:read(bytes) or ""
  local rest = f:read(1) ~= nil
  f:close()
  if s:find("\0", 1, true) then return end
  local whole, bad = utf8.len(s)
  -- It may end in the middle of a character.
  if rest and bad and bad > #s - 4 then s = s:sub(1, bad - 1) whole = true end
  if not whole then s = s:gsub("[\128-\255]", "?") end
  s = s:gsub("\r\n", "\n"):gsub("[\1-\8\11-\31\127]", "")
  local at, n = 0, 0
  while n < lines do
    local e = s:find("\n", at + 1, true)
    if not e then return s, rest and "the beginning" or nil end
    at, n = e, n + 1
  end
  if at >= #s and not rest then return s end
  return s:sub(1, at - 1), ("the first %d lines"):format(lines)
end

--- One of the files, for beside the list.
local function closer(self, name)
  local f
  for _, one in ipairs((read(self)) or {}) do if one.name == name then f = one end end
  if not f then error("there is no " .. name .. " any more", 0) end
  local path, ext = under(self.state.folder, name), extension(name)
  local out = { title = name, icon = icons[ext] or "file", detail = size(f.size) .. " · " .. os.date("%d %b %Y %H:%M", f.modified):gsub("^0", "") }
  local version = f.modified .. " " .. f.size
  if f.size == 0 then out.note = "Empty file" return out end
  if icons[ext] == "image" then
    out.parts = { { kind = "image", file = path, version = version, height = 2000, about = "The picture " .. name } }
    return out
  end
  local ok, all, cut = pcall(text, path)
  if not ok then out.note = tostring(all) return out end
  if all then
    out.parts = { { kind = (ext == "md" or ext == "markdown") and "prose" or "text", text = all } }
    if cut then out.detail = out.detail .. " · " .. cut end
  else
    out.parts = { { kind = "file", file = path, version = version, about = name } }
    out.note = "This is no text"
  end
  return out
end

local function row(self, f)
  local path = under(self.state.folder, f.name)
  local r = { id = f.name, title = f.name, actions = {
    { title = "Rename…", icon = "rename", key = "f2", into = "name", call = { method = "rename", args = { path = path, name = f.name } } },
    { title = "Move to Trash", icon = "remove", key = "cmd+backspace", many = "paths", call = { method = "trash", args = { paths = { path } } } },
  } }
  if f.kind == "folder" then
    r.icon, r.path, r.call = "folder", path, { method = "go", args = { path = path } }
    r.drop = { call = { method = "take", args = { to = path } }, into = "paths", move = "move" }
  elseif f.kind == "file" then
    r.icon = icons[extension(f.name)] or "file"
    r.detail, r.file, r.view = size(f.size), path, true
    if r.icon ~= "image" and r.icon ~= "archive" and not closed[extension(f.name)] then
      local call = { method = "edit", args = { path = path } }
      table.insert(r.actions, 1, { title = "Open in Neovim", icon = "edit", key = "cmd+e", call = call })
      -- Without one the block shows the text itself.
      if has_editor ~= false then r.instead = call end
    end
  else r.icon, r.path, r.detail = "settings", path, "not a file" end
  return r
end
--- About how many bytes that is on its way: five times the path, whose slashes
--- count double.
local function weight(folder, name)
  local _, slashes = folder:gsub("/", "")
  return 620 + 5 * (#folder + slashes) + 9 * #name
end

--- The way to a folder, from the home folder or from the outermost.
local function trail(folder)
  local home = os.getenv("HOME")
  local at, rest = "/", folder:sub(2)
  if home and (folder == home or folder:sub(1, #home + 1) == home .. "/") then at, rest = home, folder:sub(#home + 2) end
  local out = { { title = at == home and "~" or "/", call = { method = "go", args = { path = at } } } }
  local typed = at == home and "~" or ""
  for part in rest:gmatch("[^/]+") do
    at, typed = under(at, part), typed .. "/" .. part
    out[#out + 1] = { title = part, call = { method = "go", args = { path = at } } }
  end
  return out, typed == "" and "/" or typed
end

return {
  api = 7,
  about = "The files of a folder.",
  takes = { { "path", "text", "The folder, or a file to select in its folder; where it is opened unless given", path = true } },
  again = "go",
  state = {
    { "folder", "text", "The folder it shows", required = true },
    { "hidden", "flag", "Whether hidden files are shown", required = true },
    { "selected", "list", "The names of what is selected in it" },
    { "version", "integer", "Another when what is in the folder has changed", required = true },
    { "doing", "text", "What it is at, or what went wrong with that" },
    { "undo", "text", "What undo would take back" },
  },
  open = function(self, args, again)
    if not again then
      local to, names = full(args.path or ".", self.folder), {}
      local ok, why = pcall(ui.files, to)
      if not ok then
        local f = names_in(folder_of(to))[name_of(to)]
        if f and f.kind ~= "folder" then to, names = folder_of(to), { f.name }
        -- A folder that can't be read is shown, and says why.
        elseif not f and args.path then error(to .. ": " .. reason(why), 0) end
      end
      self:set { folder = to, hidden = names[1] ~= nil and names[1]:sub(1, 1) == ".", selected = names, version = 0 }
    end
    -- What it knew of that went with the program it was in.
    self:clear("doing", "undo")
    look(self)
    look_for_editor(self)
    ui.every(2, function() look(self) end)
  end,
  methods = {
    go = { "Shows another folder, or the one a file is in with that selected",
      takes = { { "path", "text", "A full path, or one from the folder shown; without one it stays" } },
      gives = { { "folder", "text", "The folder it shows now", required = true }, { "row", "text", "What is selected in it" } },
      run = function(self, args)
        local from = self.state.folder
        if not args.path then return { folder = from } end
        local to, name = full(args.path, from), nil
        local ok, why = pcall(ui.files, to)
        if not ok then
          local f = names_in(folder_of(to))[name_of(to)]
          if not f or f.kind == "folder" then error(to .. ": " .. reason(why), 0) end
          to, name = folder_of(to), f.name
        else
          -- Out of a folder, one is still at it.
          local inside = to == "/" and "/" or to .. "/"
          if from:sub(1, #inside) == inside then name = from:sub(#inside + 1):match("^[^/]+") end
        end
        calm(self)
        show(self, to, { name })
        return { folder = to, row = name }
      end },
    select = { "Selects files, as a click does; in another folder it goes there. With an empty list it selects nothing",
      takes = { { "paths", "list", "Which ones, all of one folder", required = true, path = true } },
      gives = { { "row", "text", "The first of them" } },
      run = function(self, args)
        if #args.paths == 0 then self:set { selected = {} } return {} end
        local names, folder, there = {}, nil, nil
        for i, p in ipairs(all_full(self, args.paths)) do
          if not folder then folder = folder_of(p) there = names_in(folder)
          elseif folder ~= folder_of(p) then error("they are not all in one folder", 0) end
          names[i] = name_of(p)
          if not there[names[i]] then error("there is no " .. p, 0) end
        end
        show(self, folder, names)
        return { row = names[1] }
      end },
    selected = { "What is selected in it", effect = "look", gives = { { "paths", "list", "The full paths", required = true } },
      run = function(self)
        local there, out = names_in(self.state.folder), {}
        for _, n in ipairs(self.state.selected or {}) do if there[n] then out[#out + 1] = under(self.state.folder, n) end end
        return { paths = out }
      end },
    hidden = { "Shows or hides hidden files", takes = { { "on", "flag", "Whether to show them", required = true } },
      run = function(self, args) seen = nil calm(self) self:set { hidden = args.on } look(self) end },
    list = { "What is in the folder", effect = "look",
      gives = { { "files", "list", "Each with name, path, kind (folder, file or other), size in bytes, and when it was modified in seconds since 1970", required = true } },
      run = function(self)
        local files, why = read(self)
        if not files then error(why, 0) end
        for _, f in ipairs(files) do f.path = under(self.state.folder, f.name) end
        return { files = files }
      end },
    terminal = { "Opens a terminal in the folder, beside this", gives = { { "pane", "text", "Its pane", required = true } },
      run = function(self) return { pane = beside(self, "terminal", {}) } end },
    edit = { "Opens a file in Neovim, beside this or where one is open in the tab",
      takes = { { "path", "text", "The file; the one that is selected unless given", path = true } },
      gives = { { "pane", "text", "Neovim's pane", required = true } },
      run = function(self, args, done)
        local name = args.path or #(self.state.selected or {}) == 1 and self.state.selected[1]
        if not name then error("name a file, or select one", 0) end
        edit(self, full(name, self.state.folder), done)
        return self.later
      end },
    make = { "Makes a folder",
      takes = { { "name", "text", "What it is called", required = true }, { "to", "text", "The folder it is in; the one shown unless given", path = true } },
      gives = gives,
      run = function(self, args, done)
        ui.folder(under(full(args.to or ".", self.state.folder), checked(args.name)), finish(self, done, "Making a folder", "New Folder", true))
        return self.later
      end },
    rename = { "Gives a file or folder another name",
      takes = { { "path", "text", "Which one", required = true, path = true }, { "name", "text", "What it is called from now on", required = true } },
      gives = gives,
      run = function(self, args, done)
        local path = full(args.path, self.state.folder)
        done = telling(self, { path }, done)
        ui.rename(path, under(folder_of(path), checked(args.name)), finish(self, done, "Renaming", "Rename"))
        return self.later
      end },
    take = { "Copies files and folders into a folder, or moves them. A name that is taken there gets a number",
      takes = { { "paths", "list", "Which ones", required = true, path = true }, { "to", "text", "The folder; the one shown unless given", path = true },
                { "move", "flag", "Whether to move them" } },
      gives = gives,
      run = function(self, args, done)
        local paths, to = all_full(self, args.paths), full(args.to or ".", self.state.folder)
        local what = counted(#paths)
        done = telling(self, paths, done)
        if args.move and brought(paths) then
          local over = finish(self, done, "Copying " .. what, "Copy of " .. what, true)
          ui.move(paths, to, function(...)
            -- Empty by now, unless something of it is left.
            for _, p in ipairs(paths) do os.remove(folder_of(p)) end
            over(...)
          end)
        elseif args.move then ui.move(paths, to, finish(self, done, "Moving " .. what, "Move of " .. what))
        else ui.copy(paths, to, finish(self, done, "Copying " .. what, "Copy of " .. what, true)) end
        return self.later
      end },
    trash = { "Moves files and folders to the Trash of this machine", effect = "end", takes = { { "paths", "list", "Which ones", required = true, path = true } },
      run = function(self, args, done)
        local paths = all_full(self, args.paths)
        done = telling(self, paths, done)
        ui.trash(paths, finish(self, function(ok, why) done(ok and {}, why) end, "Moving to the Trash", "Move to Trash"))
        return self.later
      end },
    undo = { "Takes back what was done last: a new folder, another name, a copy, a move, or a move to the Trash", gives = gives,
      run = function(self, _, done)
        local last = table.remove(undo)
        if not last then error("there is nothing to undo", 0) end
        -- What it stopped at can be tried again once that is out of the way,
        -- but not when there is nothing left to take back.
        local over = finish(self, done, "Undoing", nil, nil, function(n)
          local steps = {}
          for i, s in ipairs(last.steps) do
            if (last.copied and i > n or not last.copied and i <= #last.steps - n) and not is_gone(s.to) then steps[#steps + 1] = s end
          end
          return #steps > 0 and { what = last.what, steps = steps, copied = last.copied } or nil
        end)
        if last.copied then
          local paths = {}
          for i, s in ipairs(last.steps) do paths[i] = s.to end
          -- Something may have been put in there since.
          ui.trash(paths, over)
        else ui.back(last.steps, over) end
        return self.later
      end },
  },
  view = function(self, args)
    if args.of then return closer(self, args.of) end
    local here, files, why = self.state.folder, read(self)
    local rows, room = {}, 2 * 1024 * 1024
    for i, f in ipairs(files or {}) do
      room = room - weight(here, f.name)
      if i > most or room < 0 then break end
      rows[i] = row(self, f)
    end
    local count = files and #files or 0
    local actions = {
      { title = "Home", icon = "home", call = { method = "go", args = { path = "~" } } },
      { title = "Terminal Here", icon = "terminal", call = { method = "terminal" } },
      { title = "New Folder", icon = "new-folder", key = "cmd+shift+n", into = "name", call = { method = "make", args = { name = "New Folder", to = here } } },
      { title = "Hidden Files", icon = "show", on = self.state.hidden, call = { method = "hidden", args = { on = not self.state.hidden } } },
    }
    if self.state.undo then
      table.insert(actions, 1, { title = "Undo " .. self.state.undo, icon = "undo", key = "cmd+z", call = { method = "undo" } })
    end
    local way, typed = trail(here)
    return {
      title = name_of(here),
      icon = "folder",
      place = { trail = way, typed = typed, call = { method = "go" }, into = "path" },
      choose = { call = { method = "select" }, into = "paths", at = "selected" },
      detail = self.state.doing or #rows > 0 and (count > #rows and ("the first %d of %d"):format(#rows, count) or counted(count)) or nil,
      back = here ~= "/" and { method = "go", args = { path = ".." } } or nil,
      rows = #rows > 0 and rows or nil,
      note = #rows == 0 and why or nil,
      drop = files and { call = { method = "take", args = { to = here } }, into = "paths", move = "move" } or nil,
      actions = actions,
    }
  end,
}
