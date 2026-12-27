-- The end of a file that grows, such as the log of a server. It uses nothing
-- that isn't there for every block: see "Blocks" in PLUGINS.md.
local ui = cx.ui
-- How many lines are kept and shown, and how much is read at once.
local most, shown, chunk = 5000, 500, 1 << 20

local lines, at, head, rest, there = {}, 0, nil, "", false

--- Text that any screen can show: no colours, and no bytes that aren't UTF-8.
local function clean(l)
  l = l:gsub("\27%[[%d;?]*%a", ""):gsub("\r$", ""):gsub("[%z\1-\8\11-\31]", "")
  return utf8.len(l) and l or l:gsub("[\128-\255]", "?")
end

local function full(path, from)
  if path:sub(1, 1) == "~" then return (os.getenv("HOME") or "") .. path:sub(2) end
  return path:sub(1, 1) == "/" and path or from .. "/" .. path
end

--- What is new in the file since the last look, as lines.
local function read(path)
  local f = io.open(path, "rb")
  if not f then there = false return {} end
  local new, size, start = {}, f:seek("end") or 0, nil
  f:seek("set", 0)
  start = f:read(64) or ""
  -- Another file by the same name, or the same one begun anew.
  if size < at or head and start:sub(1, #head) ~= head then lines, at, rest = {}, 0, "" end
  head, there = start, true
  local isCut = size - at > chunk
  if isCut then at, rest = size - chunk, "" end
  if size > at then
    f:seek("set", at)
    local text = rest .. (f:read(size - at) or "")
    at = size
    if isCut then text = text:gsub("^[^\n]*\n", "", 1) end
    for l in text:gmatch("([^\n]*)\n") do new[#new + 1] = clean(l) end
    rest = text:match("[^\n]*$")
  end
  f:close()
  return new
end

local function update(self, quietly)
  if self.state.paused then return end
  local was = there
  local new = read(self.state.file)
  for _, l in ipairs(new) do lines[#lines + 1] = l end
  if #lines > most then lines = table.move(lines, #lines - most + 1, #lines, 1, {}) end
  if #new > 0 or was ~= there then self:set { version = self.state.version + 1 } end
  local mark = self.args.mark
  if quietly or not mark or mark == "" then return end
  for _, l in ipairs(new) do if l:find(mark, 1, true) then self:tell("marked", { line = l }) end end
end

--- The last lines that have a text in them, whatever its case.
local function matching(text, count)
  local out, want = {}, text and text ~= "" and text:lower() or nil
  for i = #lines, 1, -1 do
    if #out >= count then break end
    if not want or lines[i]:lower():find(want, 1, true) then out[#out + 1] = lines[i] end
  end
  return out
end

return {
  api = 1,
  about = "Follows a file that grows, such as a log.",
  takes = {
    { "file", "text", "The file, which may not be there yet", required = true },
    { "mark", "text", "A text to tell of, as the event marked, whenever a new line has it" },
  },
  state = {
    { "file", "text", "The file it follows", required = true },
    { "filter", "text", "Only lines with this are shown", required = true },
    { "paused", "flag", "Whether it stands still", required = true },
    { "version", "integer", "Another when there are new lines", required = true },
  },
  events = { marked = { "A new line has the text it was told to look for", gives = { { "line", "text", "The line", required = true } } } },
  open = function(self, args, again)
    if not again then self:set { file = full(args.file, self.folder), filter = "", paused = false, version = 0 } end
    update(self, true)
    ui.every(1, function() update(self) end)
  end,
  methods = {
    filter = { "Shows only lines that have a text; an empty one shows all", takes = { { "text", "text", "The text", required = true } },
      run = function(self, args) self:set { filter = args.text } end },
    pause = { "Stands still, or goes on", takes = { { "on", "flag", "Whether to stand still", required = true } },
      run = function(self, args) self:set { paused = args.on } update(self) end },
    lines = { "The last lines, oldest first", effect = "look",
      takes = { { "count", "integer", "How many at most; 100 unless given" }, { "with", "text", "Only those that have this in them" } },
      gives = { { "lines", "list", "The lines", required = true } },
      run = function(_, args)
        local found, out = matching(args.with, math.max(0, math.min(args.count or 100, most))), {}
        for i = #found, 1, -1 do out[#out + 1] = found[i] end
        return { lines = out }
      end },
  },
  view = function(self)
    local s = self.state
    local found = matching(s.filter, shown)
    local none = not there and "The file isn't there yet" or s.filter ~= "" and "No line has “" .. s.filter .. "”" or "Nothing in it yet"
    return {
      title = s.file:match("[^/]+$") or s.file, icon = "file",
      detail = s.paused and "paused" or #found >= shown and "the last " .. shown .. " lines" or #found == 1 and "1 line" or #found .. " lines",
      parts = {
        { kind = "field", title = "Only lines with", typed = s.filter, into = "text", call = { method = "filter" } },
        { kind = "text", title = "Newest first", text = #found > 0 and table.concat(found, "\n") or none },
      },
      actions = { { title = "Pause", icon = "pause", on = s.paused, call = { method = "pause", args = { on = not s.paused } } } },
    }
  end,
}
