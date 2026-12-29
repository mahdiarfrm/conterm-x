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
local icons = {}
for icon, all in pairs(kinds) do for e in all:gmatch("%S+") do icons[e] = icon end end
local function extension(name) return (name:match("^.+%.([^.]+)$") or ""):lower() end

--- A path without "..", from the folder it is seen from.
local function full(path, from)
  if path:sub(1, 1) == "~" then path = (os.getenv("HOME") or "") .. path:sub(2) end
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
local function reason(e) return (tostring(e):gsub("^.*: ", "")) end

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
local function is_gone(path)
  -- To its own name nothing is moved.
  local ok, _, code = os.rename(path, path)
  return not ok and code == 2
end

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
      done { paths = paths, row = row }
    end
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
    if state and not state.server and state.running and tries < 30 then return end
    stop()
    if state and (state.server or state.running) then return done { pane = new } end
    if state then cx.block.close(new) end
    done(nil, "there is no nvim on this machine, or not where your shell looks")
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
  local r = { id = f.name, title = f.name, path = path, actions = {
    { title = "Rename…", icon = "edit", key = "f2", into = "name", call = { method = "rename", args = { path = path, name = f.name } } },
    { title = "Move to Trash", icon = "remove", key = "cmd+backspace", many = "paths", call = { method = "trash", args = { paths = { path } } } },
  } }
  if f.kind == "folder" then
    r.icon, r.call = "folder", { method = "go", args = { path = path } }
    r.drop = { call = { method = "take", args = { to = path } }, into = "paths", move = "move" }
  elseif f.kind == "file" then
    r.icon = icons[extension(f.name)] or "file"
    r.detail, r.file, r.view = size(f.size), path, true
    if r.icon ~= "image" and r.icon ~= "archive" then
      table.insert(r.actions, 1, { title = "Open in Neovim", icon = "code", key = "cmd+e", call = { method = "edit", args = { path = path } } })
    end
  else r.icon, r.detail = "settings", "not a file" end
  return r
end

return {
  api = 3,
  about = "The files of a folder.",
  takes = { { "path", "text", "The folder; where it is opened unless given" } },
  state = {
    { "folder", "text", "The folder it shows", required = true },
    { "hidden", "flag", "Whether hidden files are shown", required = true },
    { "version", "integer", "Another when what is in the folder has changed", required = true },
    { "doing", "text", "What it is at, or what went wrong with that" },
    { "undo", "text", "What undo would take back" },
  },
  open = function(self, args, again)
    if not again then self:set { folder = full(args.path or ".", self.folder), hidden = false, version = 0 } end
    -- What it knew of that went with the program it was in.
    self:clear("doing", "undo")
    look(self)
    ui.every(2, function() look(self) end)
  end,
  methods = {
    go = { "Shows another folder", takes = { { "path", "text", "A full path, or one from the folder shown", required = true } },
      gives = { { "folder", "text", "The folder it shows now", required = true } },
      run = function(self, args)
        local to = full(args.path, self.state.folder)
        local ok, why = pcall(ui.files, to)
        if not ok then error(reason(why), 0) end
        seen = nil
        calm(self)
        self:set { folder = to }
        look(self)
        return { folder = to }
      end },
    hidden = { "Shows or hides hidden files", takes = { { "on", "flag", "Whether to show them", required = true } },
      run = function(self, args) seen = nil calm(self) self:set { hidden = args.on } look(self) end },
    list = { "What is in the folder", effect = "look",
      gives = { { "files", "list", "Each with name, kind (folder, file or other), size in bytes, and when it was modified in seconds since 1970", required = true } },
      run = function(self)
        local files, why = read(self)
        if not files then error(why, 0) end
        return { files = files }
      end },
    terminal = { "Opens a terminal in the folder, beside this", gives = { { "pane", "text", "Its pane", required = true } },
      run = function(self) return { pane = beside(self, "terminal", {}) } end },
    edit = { "Opens a file in Neovim, beside this or where one is open in the tab", takes = { { "path", "text", "The file", required = true } },
      gives = { { "pane", "text", "Neovim's pane", required = true } },
      run = function(self, args, done) edit(self, full(args.path, self.state.folder), done) return self.later end },
    make = { "Makes a folder",
      takes = { { "name", "text", "What it is called", required = true }, { "to", "text", "The folder it is in; the one shown unless given" } },
      gives = gives,
      run = function(self, args, done)
        ui.folder(under(full(args.to or ".", self.state.folder), checked(args.name)), finish(self, done, "Making a folder", "New Folder", true))
        return self.later
      end },
    rename = { "Gives a file or folder another name",
      takes = { { "path", "text", "Which one", required = true }, { "name", "text", "What it is called from now on", required = true } },
      gives = gives,
      run = function(self, args, done)
        local path = full(args.path, self.state.folder)
        ui.rename(path, under(folder_of(path), checked(args.name)), finish(self, done, "Renaming", "Rename"))
        return self.later
      end },
    take = { "Copies files and folders into a folder, or moves them. A name that is taken there gets a number",
      takes = { { "paths", "list", "Which ones", required = true }, { "to", "text", "The folder; the one shown unless given" },
                { "move", "flag", "Whether to move them" } },
      gives = gives,
      run = function(self, args, done)
        local paths, to = all_full(self, args.paths), full(args.to or ".", self.state.folder)
        local what = counted(#paths)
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
    trash = { "Moves files and folders to the Trash of this machine", effect = "end", takes = { { "paths", "list", "Which ones", required = true } },
      run = function(self, args, done)
        local paths = all_full(self, args.paths)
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
    local rows = {}
    for i, f in ipairs(files or {}) do
      if i > most then break end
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
    return {
      title = name_of(here),
      icon = "folder",
      detail = self.state.doing or #rows > 0 and (count > most and ("the first %d of %d"):format(most, count) or counted(count)) or nil,
      back = here ~= "/" and { method = "go", args = { path = ".." } } or nil,
      rows = #rows > 0 and rows or nil,
      note = #rows == 0 and why or nil,
      drop = files and { call = { method = "take", args = { to = here } }, into = "paths", move = "move" } or nil,
      actions = actions,
    }
  end,
}
