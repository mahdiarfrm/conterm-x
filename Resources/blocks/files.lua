-- The files of a folder. It uses nothing that isn't there for every block, so
-- it can be taken as an example: see "Blocks" in PLUGINS.md.
local ui = cx.ui
local most = 2000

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

--- What is shown of the folder, or why nothing can be.
local function read(self)
  local ok, all = pcall(ui.files, self.state.folder)
  if not ok then return nil, (tostring(all):gsub("^.*: ", "")) end
  local out = {}
  for _, f in ipairs(all) do
    if self.state.hidden or f.name:sub(1, 1) ~= "." then out[#out + 1] = f end
  end
  return out, #all > 0 and "Only hidden files" or "Empty folder"
end

local function print_of(files)
  if not files then return "" end
  local out = {}
  for i, f in ipairs(files) do out[i] = f.name .. "\0" .. f.kind .. f.size end
  return table.concat(out, "\0")
end

local seen
local function look(self)
  local now = print_of((read(self)))
  if seen and seen ~= now then self:set { version = self.state.version + 1 } end
  seen = now
end

return {
  about = "The files of a folder.",
  takes = { { "path", "text", "The folder; where it is opened unless given" } },
  state = {
    { "folder", "text", "The folder it shows", required = true },
    { "hidden", "flag", "Whether hidden files are shown", required = true },
    { "version", "integer", "Another when what is in the folder has changed", required = true },
  },
  open = function(self, args, again)
    if not again then self:set { folder = full(args.path or ".", self.folder), hidden = false, version = 0 } end
    look(self)
    ui.every(2, function() look(self) end)
  end,
  methods = {
    go = { "Shows another folder", takes = { { "path", "text", "A full path, or one from the folder shown", required = true } },
      gives = { { "folder", "text", "The folder it shows now", required = true } },
      run = function(self, args)
        local to = full(args.path, self.state.folder)
        local ok, why = pcall(ui.files, to)
        if not ok then error((tostring(why):gsub("^.*: ", "")), 0) end
        seen = nil
        self:set { folder = to }
        look(self)
        return { folder = to }
      end },
    hidden = { "Shows or hides hidden files", takes = { { "on", "flag", "Whether to show them", required = true } },
      run = function(self, args) seen = nil self:set { hidden = args.on } look(self) end },
    list = { "What is in the folder", effect = "look",
      gives = { { "files", "list", "Each with name, kind (folder, file or other) and size in bytes", required = true } },
      run = function(self)
        local files, why = read(self)
        if not files then error(why, 0) end
        return { files = files }
      end },
    terminal = { "Opens a terminal in the folder, beside this", run = function(self) cx.split(self.id, { cwd = self.state.folder }) end },
  },
  view = function(self)
    local here, files, why = self.state.folder, read(self)
    local rows = {}
    for i, f in ipairs(files or {}) do
      if i > most then break end
      local path = under(here, f.name)
      rows[i] = f.kind == "folder" and { id = f.name, title = f.name, icon = "folder", call = { method = "go", args = { path = path } } }
        or f.kind == "file" and { id = f.name, title = f.name, detail = size(f.size), file = path,
                                  icon = icons[(f.name:match("%.([^.]+)$") or ""):lower()] or "file" }
        or { id = f.name, title = f.name, detail = "not a file", icon = "settings" }
    end
    local count = files and #files or 0
    return {
      title = here == "/" and "/" or here:match("[^/]+$"),
      icon = "folder",
      detail = #rows > 0 and (count > most and ("the first %d of %d"):format(most, count) or count == 1 and "1 item" or count .. " items") or nil,
      back = here ~= "/" and { method = "go", args = { path = ".." } } or nil,
      rows = #rows > 0 and rows or nil,
      note = #rows == 0 and why or nil,
      actions = {
        { title = "Home", icon = "home", call = { method = "go", args = { path = "~" } } },
        { title = "Terminal Here", icon = "terminal", call = { method = "terminal" } },
        { title = "Hidden Files", icon = "show", on = self.state.hidden, call = { method = "hidden", args = { on = not self.state.hidden } } },
      },
    }
  end,
}
