-- Neovim on its screen, with what it has open as its state. It uses nothing
-- that isn't there for every block: see "Blocks" in PLUGINS.md.
local ui = cx.ui

-- Runs inside Neovim. It tells the block of what changes, when it has settled,
-- and answers what the block asks through Neovim's own socket.
local inside = [==[
local last, timer
-- A plugin's own text that is written like a file, such as a folder to be edited,
-- is lost like one.
local function isChanged(b) return vim.bo[b].modified and (vim.bo[b].buftype == "" or vim.bo[b].buftype == "acwrite") end
-- When each file was last read or written here, as its folder has it.
local known = {}
local function now()
  local changed = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if isChanged(b) then
      local name = vim.api.nvim_buf_get_name(b)
      local tail = vim.fn.fnamemodify(name, ":t")
      changed[#changed + 1] = tail ~= "" and tail or name
    end
  end
  local at = vim.api.nvim_win_get_cursor(0)
  local isFile = vim.bo.buftype == ""
  return { server = vim.v.servername, program = vim.v.progpath, file = isFile and vim.api.nvim_buf_get_name(0) or "",
           line = at[1], column = vim.fn.charcol("."), modified = isFile and vim.bo.modified, unsaved = #changed,
           new = isFile and not known[vim.api.nvim_get_current_buf()],
           -- None would be written as an object.
           changed = changed[1] and changed,
           mode = vim.api.nvim_get_mode().mode }
end
-- Neovim 0.9 has these by other names. It isn't drawn by an app, but has to say
-- what it is for that.
local uv, run = vim.uv or vim.loop, vim.system or vim.fn.jobstart
local function call(method, name, value)
  pcall(run, { "cx", "block", "call", vim.env.CX_PANE, method, name .. "=" .. value })
end
local function report()
  local text = vim.json.encode(now())
  if text ~= last then last = text call("report", "now", text) end
end
-- Where it listens can be told before the user's configuration is read, which
-- may take a while; an app that draws it can then begin at once.
call("report", "now", vim.json.encode { server = vim.v.servername, program = vim.v.progpath })
local function soon()
  if timer then timer:stop() else timer = uv.new_timer() end
  timer:start(120, 0, vim.schedule_wrap(report))
end
-- Names its tab after the file. What the user's own configuration says of the
-- title comes later and stays. A dot is for what isn't saved.
vim.o.title = true
vim.o.titlestring = "%{(expand('%:t') == '' ? 'Neovim' : expand('%:t')) . (&modified && &buftype == '' ? ' •' : '')}"
local group = vim.api.nvim_create_augroup("conterm-x", {})
for _, event in ipairs { "VimEnter", "BufEnter", "BufFilePost", "BufDelete", "CursorMoved", "CursorMovedI", "ModeChanged" } do
  vim.api.nvim_create_autocmd(event, { group = group, callback = soon })
end
-- Neovim 0.13 tells of it as of any option, those before with an event of its own.
-- At once: who closes the pane must know of it while somebody goes on typing.
local atOnce = vim.schedule_wrap(report)
pcall(vim.api.nvim_create_autocmd, "BufModifiedSet", { group = group, callback = atOnce })
vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "modified", callback = atOnce })
vim.api.nvim_create_autocmd("BufWritePost", { group = group, callback = function(e)
  soon()
  call("wrote", "file", vim.api.nvim_buf_get_name(e.buf))
end })

-- What another program writes to a file, an agent for example, is seen at once.
-- Neovim itself would look only when its window gets the keyboard. Where there
-- are changes of the user's own, they stay and Neovim asks as it always does.
local function stamp(b)
  local s = uv.fs_stat(vim.api.nvim_buf_get_name(b))
  return s and s.mtime.sec .. "." .. s.mtime.nsec
end
vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost" }, { group = group, callback = function(e) known[e.buf] = stamp(e.buf) soon() end })
local function follow()
  if not vim.o.autoread or vim.api.nvim_get_mode().mode ~= "n" then return end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if known[b] and vim.api.nvim_buf_is_loaded(b) and vim.bo[b].buftype == "" and not vim.bo[b].modified then
      local at = stamp(b) or known[b]
      if known[b] ~= at then pcall(vim.cmd.checktime, b) end
      known[b] = at
    end
  end
end
uv.new_timer():start(1000, 1000, vim.schedule_wrap(follow))

local can = {}
function can.open(file, line, column)
  if file ~= "" then vim.cmd.edit(vim.fn.fnameescape(file)) end
  if line > 0 then
    line = math.min(line, vim.api.nvim_buf_line_count(0))
    vim.fn.setcursorcharpos(line, math.max(column, 1))
    vim.cmd("normal! zvzz")
  end
end
function can.save(all) vim.cmd(all == 1 and "wall" or "write") end
function can.command(line) return vim.api.nvim_exec2(line, { output = true }).output end
-- One that is open, or the one in front.
local function opened(file)
  if file == "" then return 0 end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.api.nvim_buf_get_name(b) == file then return b end
  end
  local real = uv.fs_realpath(file)
  for _, b in ipairs(real and vim.api.nvim_list_bufs() or {}) do
    if vim.api.nvim_buf_is_loaded(b) and uv.fs_realpath(vim.api.nvim_buf_get_name(b)) == real then return b end
  end
  error(file .. " isn't open", 0)
end
function can.lines(from, to, file)
  return table.concat(vim.api.nvim_buf_get_lines(opened(file), math.max(from, 1) - 1, to, false), "\n")
end
function can.replace(from, to, text, file)
  local b = opened(file)
  local all = vim.api.nvim_buf_line_count(b)
  if from < 1 or from > all + 1 or to < from - 1 or to > all then error("the file has the lines 1 to " .. all, 0) end
  vim.api.nvim_buf_set_lines(b, from - 1, to, true, text == "" and {} or vim.split((text:gsub("\n$", "")), "\n", { plain = true }))
  if b == 0 or b == vim.api.nvim_get_current_buf() then vim.fn.setcursorcharpos(math.min(from, vim.api.nvim_buf_line_count(0)), 1) end
end
function can.selected()
  local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
  local from, to, text = vim.fn.getpos("v"), vim.fn.getpos("."), ""
  if not ("vV\22"):find(mode, 1, true) then from = to
  elseif vim.fn.exists("*getregion") == 0 then error("this needs Neovim 0.10", 0)
  else text = table.concat(vim.fn.getregion(from, to, { type = mode }), "\n") end
  -- The end is marked, as a last empty line is lost on the way.
  return ("%d %d\n%s\n%s."):format(math.min(from[2], to[2]), math.max(from[2], to[2]), vim.api.nvim_buf_get_name(0), text)
end
function can.files()
  local out = {}
  for _, b in ipairs(vim.fn.getbufinfo { buflisted = 1 }) do
    if b.name ~= "" and vim.bo[b.bufnr].buftype == "" then out[#out + 1] = b.changed .. (#b.windows > 0 and 1 or 0) .. b.name end
  end
  return table.concat(out, "\n")
end
function can.quit(how)
  if how == 1 then vim.cmd("wall") end
  local left = how ~= 2 and now().changed
  if left then error("there are changes that aren't saved: " .. table.concat(left, ", "), 0) end
  -- Once this has been answered.
  vim.defer_fn(function() vim.cmd("qall!") end, 30)
end
function _G.ContermX(what, ...)
  local ok, said = pcall(can[what], ...)
  soon()
  vim.cmd.redraw()
  -- With what isn't saved now, or who closes it at once would not be told.
  local changed = ""
  for _, name in ipairs(now().changed or {}) do changed = changed .. name .. "\31" end
  return (ok and "ok\n" or "no\n") .. changed .. "\n" .. tostring(said or "")
end
]==]

local function quoted(text) return "'" .. text:gsub("'", "'\\''") .. "'" end
local function full(self, path)
  if path:sub(1, 1) == "~" then return (os.getenv("HOME") or "") .. path:sub(2) end
  return path:sub(1, 1) == "/" and path or self.folder .. "/" .. path
end

-- Whether there is no Neovim, and whether the one that runs came with Conterm X.
local missing, ours = false, false
-- Runs in its place then, until Return is pressed. In sh, as the user's own
-- shell may read a line in another way.
local advice = [[sh -c 'if command -v brew >/dev/null; then how="Install it with: brew install neovim"; else how="Install it with the package manager of this machine."; fi
printf "\033[H\033[2J\033[3J\n  Neovim is not installed here, or not where your shell looks.\n\n  %s\n\n  Then press Return." "$how"; read -r _']]

--- The line that starts it with what is to be opened. After a restart of the
--- machine it takes up the file that was in front.
local function start(self, program)
  local file, line = self.state.file, self.state.line
  if not file or file == "" then
    file, line = self.args.file and full(self, self.args.file), self.args.line
  end
  self:clear("server")
  local command = program .. " --cmd 'lua load(vim.env.CONTERM_NVIM)()'"
  if line then command = command .. " +" .. ("%d"):format(line) end
  if file then command = command .. " -- " .. quoted(file) end
  return { command = command, env = { CONTERM_NVIM = inside } }
end

--- Runs f when Neovim can be asked, which takes a moment after it was opened.
local function ready(self, done, f)
  local tries, stop = 0, nil
  local function look()
    if missing then done(nil, "there is no nvim on this machine, or not where your shell looks")
    elseif self.state.server then f()
    elseif tries >= 50 then done(nil, "Neovim doesn't start")
    else return false end
    if stop then stop() end
    return true
  end
  if not look() then stop = ui.every(0.1, function() tries = tries + 1 look() end) end
end

--- Asks Neovim to do something, and hands on what it says.
local function send(self, done, what, ...)
  local now = self.state
  local words = { "'" .. what .. "'" }
  for _, v in ipairs { ... } do
    words[#words + 1] = type(v) == "number" and ("%d"):format(v) or '"' .. v:gsub('[\\"]', "\\%0"):gsub("\n", "\\n") .. '"'
  end
  local over, stop, late = false, nil, nil
  local function finish(...)
    if over then return end
    over = true
    late()
    done(...)
  end
  late = ui.after(5, function()
    if stop then stop() end
    finish(nil, "Neovim doesn't answer: it may be waiting for a key")
  end)
  stop = ui.exec({ now.program, "--server", now.server, "--remote-expr", "v:lua.ContermX(" .. table.concat(words, ",") .. ")" }, {},
    function(status, output)
      local answer, names, said = output:match("^%s*(%l%l)\n([^\n]*)\n(.*)$")
      if status ~= 0 or not answer then return finish(nil, "Neovim can't be reached") end
      local changed = {}
      for name in names:gmatch("([^\31]*)\31") do changed[#changed + 1] = name end
      self:set { changed = changed, unsaved = #changed }
      said = said:gsub("\n$", "")
      -- Its errors begin with where in the code above they were raised.
      if answer == "no" then return finish(nil, (said:match("(E%d+: .*)$") or said)) end
      finish(said)
    end)
end

local function ask(self, done, what, ...)
  local words = table.pack(...)
  ready(self, done, function() send(self, done, what, table.unpack(words, 1, words.n)) end)
end

return {
  api = 7,
  about = "Neovim, which can be told what to open and says what it has open.",
  takes = {
    { "file", "text", "The file or folder to begin with", path = true },
    { "line", "integer", "The line to go to" },
  },
  again = "open",
  unsaved = { at = "changed", save = { method = "save", args = { all = true } } },
  state = {
    { "file", "text", "The file in front; empty for one without a name" },
    { "line", "integer", "The line of the cursor, from 1" },
    { "column", "integer", "The character of the cursor in its line, from 1" },
    { "modified", "flag", "Whether that file has changes that aren't saved" },
    { "unsaved", "integer", "How many files have such changes" },
    { "changed", "list", "Their names; empty for one that has none" },
    { "new", "flag", "Whether the file in front is one that hasn't been written yet" },
    { "mode", "text", "Neovim's mode: n, i, v and so on" },
    { "server", "text", "The address of Neovim's own socket; empty if no Neovim was found" },
    { "program", "text", "Where the running Neovim is" },
  },
  streams = { nvim = { "Neovim's own language, for an app that draws it itself", at = "server" } },
  events = { saved = { "A file has been written", gives = { { "file", "text", "The file", required = true } } } },
  terminal = function(self)
    missing, ours = false, false
    return start(self, "nvim")
  end,
  on = {
    ended = function(self, e)
      if missing then return self:start() end
      -- A shell says so when it has no such program.
      if e.status ~= 127 then return self:finish() end
      -- The user's own goes first, also when it is installed later.
      local bundled = not ours and ui.bundled("nvim")
      if bundled then
        ours = true
        return self:start(start(self, bundled:find("[^%w/._-]") and quoted(bundled) or bundled))
      end
      missing = true
      -- Nothing that an app could draw.
      self:set { server = "" }
      self:start(advice)
    end,
  },
  methods = {
    open = { "Opens a file, or goes to a place in the one in front",
      takes = { { "file", "text", "The file; the one in front if missing", path = true }, { "line", "integer", "The line, from 1" },
                { "column", "integer", "The character in the line, from 1" } },
      run = function(self, args, done)
        ask(self, function(said, why) done(said and {} or nil, why) end, "open", args.file and full(self, args.file) or "", args.line or 0, args.column or 0)
        return self.later
      end },
    save = { "Writes the file in front, or all", takes = { { "all", "flag", "Every file with changes" } },
      run = function(self, args, done)
        ask(self, function(said, why) done(said and {} or nil, why) end, "save", args.all and 1 or 0)
        return self.later
      end },
    command = { "Runs one of Neovim's commands, as after a colon", takes = { { "line", "text", "The command", required = true } },
      gives = { { "output", "text", "What it printed", required = true } },
      run = function(self, args, done)
        ask(self, function(said, why) done(said and { output = said } or nil, why) end, "command", args.line)
        return self.later
      end },
    lines = { "The text of a file that is open, with what isn't saved yet", effect = "look",
      takes = { { "from", "integer", "The first line; 1 if missing" }, { "to", "integer", "The last line; the end if missing" },
                { "file", "text", "Which one; the one in front if missing", path = true } },
      gives = { { "text", "text", "The lines", required = true } },
      run = function(self, args, done)
        ask(self, function(said, why) done(said and { text = said } or nil, why) end, "lines", args.from or 1, args.to or -1, args.file and full(self, args.file) or "")
        return self.later
      end },
    replace = { "Puts other lines in place of some in a file that is open, which u takes back in one step. It isn't saved by that",
      takes = { { "from", "integer", "The first line, from 1", required = true },
                { "to", "integer", "The last line; one less than the first puts the text before it", required = true },
                { "text", "text", "The new lines; empty to remove them", required = true },
                { "file", "text", "Which file; the one in front if missing", path = true } },
      run = function(self, args, done)
        ask(self, function(said, why) done(said and {} or nil, why) end, "replace", args.from, args.to, args.text, args.file and full(self, args.file) or "")
        return self.later
      end },
    selected = { "The text that is selected, and where it is; without one the text is empty, and the lines are the cursor's", effect = "look",
      gives = { { "text", "text", "The text", required = true }, { "file", "text", "The file it is in", required = true },
                { "from", "integer", "Its first line", required = true }, { "to", "integer", "Its last line", required = true } },
      run = function(self, _, done)
        ask(self, function(said, why)
          if not said then return done(nil, why) end
          local from, to, file, text = said:match("^(%d+) (%d+)\n([^\n]*)\n(.*)%.$")
          done { from = math.tointeger(from), to = math.tointeger(to), file = file, text = text }
        end, "selected")
        return self.later
      end },
    files = { "The files it has open", effect = "look",
      gives = { { "files", "list", "Each with file, modified, and shown for one that is on the screen", required = true } },
      run = function(self, _, done)
        ask(self, function(said, why)
          if not said then return done(nil, why) end
          local out = {}
          for changed, shown, file in said:gmatch("(%d)(%d)([^\n]+)") do out[#out + 1] = { file = file, modified = changed == "1", shown = shown == "1" } end
          done { files = out }
        end, "files")
        return self.later
      end },
    quit = { "Ends Neovim, and closes its pane. With changes that aren't saved it says so and stays, unless told what becomes of them", effect = "end",
      takes = { { "save", "flag", "Write them first" }, { "discard", "flag", "Lose them" } },
      run = function(self, args, done)
        if args.save and args.discard then error("save them or discard them, not both", 0) end
        ask(self, function(said, why) done(said and {} or nil, why) end, "quit", args.save and 1 or args.discard and 2 or 0)
        return self.later
      end },
    report = { "For Neovim itself: what it has open now", takes = { { "now", "object", "The state", required = true } },
      run = function(self, args)
        if not args.now.changed then args.now.changed = {} end
        self:set(args.now)
      end },
    wrote = { "For Neovim itself: it has written a file", takes = { { "file", "text", "The file", required = true } },
      run = function(self, args) self:tell("saved", { file = args.file }) end },
  },
}
