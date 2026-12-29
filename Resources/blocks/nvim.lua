-- Neovim on its screen, with what it has open as its state. It uses nothing
-- that isn't there for every block: see "Blocks" in PLUGINS.md.
local ui = cx.ui

-- Runs inside Neovim. It tells the block of what changes, when it has settled,
-- and answers what the block asks through Neovim's own socket.
local inside = [==[
local last, timer
local function now()
  local unsaved = 0
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[b].modified and vim.bo[b].buftype == "" then unsaved = unsaved + 1 end
  end
  local at = vim.api.nvim_win_get_cursor(0)
  local isFile = vim.bo.buftype == ""
  return { server = vim.v.servername, program = vim.v.progpath, file = isFile and vim.api.nvim_buf_get_name(0) or "",
           line = at[1], column = vim.fn.charcol("."), modified = isFile and vim.bo.modified, unsaved = unsaved,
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
-- title comes later and stays.
vim.o.title = true
vim.o.titlestring = "%{expand('%:t') == '' ? 'Neovim' : expand('%:t')}"
local group = vim.api.nvim_create_augroup("conterm-x", {})
for _, event in ipairs { "VimEnter", "BufEnter", "BufFilePost", "BufDelete", "CursorMoved", "CursorMovedI", "ModeChanged" } do
  vim.api.nvim_create_autocmd(event, { group = group, callback = soon })
end
-- Neovim 0.13 tells of it as of any option, those before with an event of its own.
pcall(vim.api.nvim_create_autocmd, "BufModifiedSet", { group = group, callback = soon })
vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "modified", callback = soon })
vim.api.nvim_create_autocmd("BufWritePost", { group = group, callback = function(e)
  soon()
  call("wrote", "file", vim.api.nvim_buf_get_name(e.buf))
end })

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
function can.lines(from, to)
  return table.concat(vim.api.nvim_buf_get_lines(0, math.max(from, 1) - 1, to, false), "\n")
end
function _G.ContermX(what, ...)
  local ok, said = pcall(can[what], ...)
  soon()
  vim.cmd.redraw()
  return (ok and "ok\n" or "no\n") .. tostring(said or "")
end
]==]

local function quoted(text) return "'" .. text:gsub("'", "'\\''") .. "'" end

-- Whether the shell found no Neovim.
local missing = false

--- Runs f when Neovim can be asked, which takes a moment after it was opened.
local function ready(self, done, f)
  local tries, stop = 0, nil
  local function look()
    if self.state.server then f()
    elseif missing then done(nil, "there is no nvim on this machine, or not where your shell looks")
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
  for _, v in ipairs { ... } do words[#words + 1] = type(v) == "number" and ("%d"):format(v) or "'" .. v:gsub("'", "''") .. "'" end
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
      local answer, said = output:match("^%s*(%l%l)\n(.*)$")
      if status ~= 0 or not answer then return finish(nil, "Neovim can't be reached") end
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

local function full(self, path)
  if path:sub(1, 1) == "~" then return (os.getenv("HOME") or "") .. path:sub(2) end
  return path:sub(1, 1) == "/" and path or self.folder .. "/" .. path
end

return {
  api = 2,
  about = "Neovim, which can be told what to open and says what it has open.",
  takes = {
    { "file", "text", "The file or folder to begin with" },
    { "line", "integer", "The line to go to" },
  },
  state = {
    { "file", "text", "The file in front; empty for one without a name" },
    { "line", "integer", "The line of the cursor, from 1" },
    { "column", "integer", "The character of the cursor in its line, from 1" },
    { "modified", "flag", "Whether that file has changes that aren't saved" },
    { "unsaved", "integer", "How many files have such changes" },
    { "mode", "text", "Neovim's mode: n, i, v and so on" },
    { "server", "text", "The address of Neovim's own socket" },
    { "program", "text", "Where the running Neovim is" },
  },
  streams = { nvim = { "Neovim's own language, for an app that draws it itself", at = "server" } },
  events = { saved = { "A file has been written", gives = { { "file", "text", "The file", required = true } } } },
  terminal = function(self)
    -- After a restart of the machine it takes up the file that was in front.
    local file, line = self.state.file, self.state.line
    if not file or file == "" then
      file, line = self.args.file and full(self, self.args.file), self.args.line
    end
    self:clear("server")
    missing = false
    local command = "nvim --cmd 'lua load(vim.env.CONTERM_NVIM)()'"
    if line then command = command .. " +" .. ("%d"):format(line) end
    if file then command = command .. " -- " .. quoted(file) end
    return { command = command, env = { CONTERM_NVIM = inside } }
  end,
  on = {
    ended = function(self, e)
      -- A shell says so when it has no such program; that stays to be read.
      missing = e.status == 127
      if not missing then self:finish() end
    end,
  },
  methods = {
    open = { "Opens a file, or goes to a place in the one in front",
      takes = { { "file", "text", "The file; the one in front if missing" }, { "line", "integer", "The line, from 1" },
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
    lines = { "The text in front, with what isn't saved yet", effect = "look",
      takes = { { "from", "integer", "The first line; 1 if missing" }, { "to", "integer", "The last line; the end if missing" } },
      gives = { { "text", "text", "The lines", required = true } },
      run = function(self, args, done)
        ask(self, function(said, why) done(said and { text = said } or nil, why) end, "lines", args.from or 1, args.to or -1)
        return self.later
      end },
    report = { "For Neovim itself: what it has open now", takes = { { "now", "object", "The state", required = true } },
      run = function(self, args) self:set(args.now) end },
    wrote = { "For Neovim itself: it has written a file", takes = { { "file", "text", "The file", required = true } },
      run = function(self, args) self:tell("saved", { file = args.file }) end },
  },
}
