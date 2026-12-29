/// What runs inside Neovim for the view. It lasts as long as the view is
/// attached and leaves nothing behind.
enum EditorScript {
    /// How many rows the command line has, and whether there is a row of tabs: 1,
    /// or 2 if it is not Neovim's own.
    static let room = """
    local isSeen = vim.o.showtabline == 2 or vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1
    local v = vim.version()
    return { minor = v.major > 0 and 100 or v.minor, line = vim.o.cmdheight, tabs = not isSeen and 0 or vim.o.tabline == "" and 1 or 2 }
    """

    /// Given the number of the channel and whether nobody else looks on.
    /// Answers with how many lines a notch of a wheel stands for.
    static let join = #"""
    local chan, alone, away, line = ...
    -- Below 0 it isn't known, and stays as it is.
    local function rows() if line >= 0 and vim.o.cmdheight ~= line then vim.o.cmdheight = line end end
    if not alone then rows() end
    local old = _G.ContermXView
    if old then old.leave() end
    local view = { chan = chan }
    _G.ContermXView = view
    local wheel = tonumber(vim.o.mousescroll:match("ver:(%d+)")) or 3
    -- Line by line, and the view fills in what is between two lines. A terminal
    -- that looks on has it as it was.
    local kept = vim.o.mousescroll
    if alone then vim.o.mousescroll = "ver:1,hor:1" end
    -- LazyVim moves the lines there one after the other, which the view does
    -- itself: together it would be slow, and keys in between are lost to it.
    local snacks = vim.g.snacks_scroll
    if alone then vim.g.snacks_scroll = false end
    local group = vim.api.nvim_create_augroup("conterm-x-view", {})
    -- The rows of the command line are the view's, also when the user changes
    -- how many.
    if alone then vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "cmdheight", callback = function()
      local new = tonumber(vim.v.option_new) or 0
      if new == 0 then return end
      line = new
      vim.o.cmdheight = 0
      pcall(vim.rpcnotify, chan, "conterm_line", new)
    end }) end
    function view.leave()
      if alone and vim.o.mousescroll == "ver:1,hor:1" then vim.o.mousescroll = kept end
      if alone and vim.g.snacks_scroll == false then vim.g.snacks_scroll = snacks end
      if alone then vim.schedule(rows) end
      pcall(vim.api.nvim_del_augroup_by_name, "conterm-x-view")
      if _G.ContermXView == view then _G.ContermXView = nil end
    end
    vim.api.nvim_create_autocmd("UILeave", { group = group, callback = function()
      if vim.v.event.chan == chan then view.leave() end
    end })

    -- What goes to the clipboard of another machine is wanted on this one too.
    -- Each viewer has a group of its own, for there may be several.
    if away then
      local copies = vim.api.nvim_create_augroup("conterm-x-copy-" .. chan, {})
      vim.api.nvim_create_autocmd("TextYankPost", { group = copies, callback = function()
        local e = vim.v.event
        if e.regname ~= "+" and e.regname ~= "*" and not (e.regname == "" and vim.o.clipboard:find("unnamed")) then return end
        pcall(vim.rpcnotify, chan, "conterm_copy", table.concat(e.regcontents, "\n") .. (e.regtype == "V" and "\n" or ""))
      end })
      vim.api.nvim_create_autocmd("UILeave", { group = copies, callback = function()
        if vim.v.event.chan == chan then vim.schedule(function() pcall(vim.api.nvim_del_augroup_by_id, copies) end) end
      end })
    end

    local function visual()
      local mode = vim.api.nvim_get_mode().mode
      local kind = mode:sub(1, 1)
      if kind == "v" or kind == "V" or kind == "\22" then return kind end
      if kind == "s" then return "v" elseif kind == "S" then return "V" elseif kind == "\19" then return "\22" end
    end
    -- What is selected; nil if nothing is.
    function view.selected()
      local kind = visual()
      if not kind then return end
      local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = kind })
      return table.concat(lines, "\n") .. (kind == "V" and "\n" or "")
    end
    function view.cut()
      local text = view.selected()
      if text then vim.api.nvim_feedkeys(vim.keycode('<C-g>'):rep(vim.api.nvim_get_mode().mode:lower():sub(1, 1) == "s" and 1 or 0) .. '"_d', "nx", false) end
      return text
    end
    function view.all()
      vim.api.nvim_feedkeys(vim.keycode("<C-\\><C-n>") .. "gg0VG", "n", false)
    end
    function view.undo(redo)
      vim.cmd.stopinsert()
      vim.schedule(function() pcall(vim.cmd, redo and "silent redo" or "silent undo") end)
    end
    -- The mode as the functions about mappings know it.
    local function mapmode()
      local mode = vim.api.nvim_get_mode().mode
      return mode:sub(1, 2) == "no" and "o" or ({ v = "x", V = "x", ["\22"] = "x", S = "s", ["\19"] = "s", R = "i" })[mode:sub(1, 1)] or mode:sub(1, 1)
    end
    -- What keys with the Command key do in every text field of a Mac.
    local usual = { ["<D-Left>"] = "<Home>", ["<D-Right>"] = "<End>", ["<D-Up>"] = "<C-Home>", ["<D-Down>"] = "<C-End>" }
    -- Such a key: the user's own mapping goes first. One that nobody has a use
    -- for is dropped, or insert mode would write its name.
    function view.command(key, name)
      local kind = mapmode()
      if vim.fn.maparg(key, kind) ~= "" then vim.api.nvim_input(key) return end
      if name and view[name] then return view[name]() end
      if key == "<D-BS>" and kind == "i" then vim.api.nvim_input("<C-u>") return end
      if usual[key] then vim.api.nvim_input(usual[key]) end
    end
    -- The entries of the menu PopUp for where the pointer is. Nil leaves the
    -- click to Neovim. The cursor goes there first, unless that is in what is
    -- selected: as 'mousemodel' "popup_setpos" says, and as on a Mac.
    function view.menu()
      local kind, at = mapmode(), vim.fn.getmousepos()
      if not ({ n = 1, x = 1, s = 1, i = 1 })[kind] or vim.o.mousemodel:sub(1, 5) ~= "popup" or at.winid == 0 or at.line == 0 then return end
      local buf = vim.api.nvim_win_get_buf(at.winid)
      local mapped = vim.api.nvim_buf_call(buf, function()
        return vim.fn.maparg("<RightMouse>", kind) ~= "" or vim.fn.maparg("<RightRelease>", kind) ~= ""
      end)
      if mapped then return end
      local shape, here, inside = visual(), vim.api.nvim_get_current_win() == at.winid, false
      if shape and here then
        local a, b = vim.fn.getpos("v"), vim.fn.getpos(".")
        if a[2] > b[2] or a[2] == b[2] and a[3] > b[3] then a, b = b, a end
        -- Not in 0.10.
        if vim.fn.exists("*getregionpos") == 1 then
          for _, r in ipairs(vim.fn.getregionpos(a, b, { type = shape })) do
            if r[1][2] == at.line and (shape == "V" or at.column >= r[1][3] and at.column <= r[2][3]) then inside = true end
          end
        else
          inside = at.line >= a[2] and at.line <= b[2]
            and (shape == "V" or (at.line > a[2] or at.column >= a[3]) and (at.line < b[2] or at.column <= b[3]))
        end
      end
      if not inside then
        if shape then vim.cmd("normal! \27") kind = "n" end
        if not here then
          if kind == "i" then vim.cmd.stopinsert() kind = "n" end
          vim.api.nvim_set_current_win(at.winid)
        end
        pcall(vim.api.nvim_win_set_cursor, at.winid, { at.line, math.max(0, at.column - 1) })
      end
      local mode = (kind == "x" or kind == "s") and "v" or kind
      -- Whose entries depend on what is under the cursor say so now.
      pcall(vim.api.nvim_exec_autocmds, "MenuPopup", { pattern = mode, modeline = false })
      local uses = { Cut = "cut", Copy = "copy", Paste = "paste", ["Select All"] = "all" }
      local function entries(of)
        local out = {}
        for _, i in ipairs(of or {}) do
          local does, line = (i.mappings or {})[mode], i.name:match("^%-.*%-$")
          if i.hidden == 1 then
          elseif i.submenus then
            local more = entries(i.submenus)
            if #more > 0 then out[#out + 1] = { name = i.name, entries = more } end
          elseif line then
            if #out > 0 and out[#out].name ~= "-" then out[#out + 1] = { name = "-" } end
          -- One tells how to be rid of this menu in a terminal.
          elseif does and does.enabled ~= 0 and not does.rhs:find("disable-mouse", 1, true) then
            local use = uses[i.name]
            if use and use ~= "all" and not does.rhs:find('"[+*]') then use = nil end
            out[#out + 1] = { name = i.name, use = use, keys = does.rhs, mapped = does.noremap == 0 }
          end
        end
        if #out > 0 and out[#out].name == "-" then out[#out] = nil end
        return out
      end
      local all = {}
      for _, m in ipairs(vim.fn.menu_get("PopUp", mode)) do vim.list_extend(all, entries(m.submenus)) end
      return all
    end
    function view.pick(keys, mapped)
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), mapped and "m" or "n", false)
    end
    function view.save()
      if vim.bo.buftype ~= "" then return end
      if vim.api.nvim_buf_get_name(0) == "" then vim.api.nvim_input("<C-\\><C-n>:write ") return end
      vim.cmd("silent write")
    end
    function view.open(files)
      for _, f in ipairs(files) do vim.cmd.edit(vim.fn.fnameescape(f)) end
    end

    -- What Neovim would draw in the row of tabs, as pieces with a style each.
    -- Nil if nothing is set for it.
    local clicks = {}
    local function style(groups)
      local all, long = {}, { fg = "foreground", bg = "background", sp = "special" }
      for _, g in ipairs(groups) do
        local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = g, link = false })
        for k, v in pairs(ok and hl or {}) do if type(v) ~= "table" then all[long[k] or k] = v end end
      end
      return all
    end
    function view.tabline(columns)
      local row = vim.o.tabline
      if row == "" then return end
      if row:sub(1, 2) == "%!" then
        vim.g.statusline_winid = vim.api.nvim_get_current_win()
        local ok, text = pcall(vim.api.nvim_eval, row:sub(3))
        vim.g.statusline_winid = nil
        row = ok and tostring(text) or ""
      end
      local how = { use_tabline = true, highlights = true, maxwidth = columns }
      local ok, seen = pcall(vim.api.nvim_eval_statusline, row, how)
      if not ok then return {} end
      local pieces = {}
      for i, h in ipairs(seen.highlights) do
        local next = seen.highlights[i + 1]
        local text = seen.str:sub(h.start + 1, next and next.start or -1)
        if text ~= "" then pieces[#pieces + 1] = { text, style(h.groups or { h.group }) } end
      end
      -- Which part does what when clicked isn't told. So once more with those
      -- parts marked in place of the colours, each with the name of a group of
      -- its own: then it says where they begin.
      clicks = {}
      if not view.marks then view.marks = vim.tbl_keys(vim.api.nvim_get_hl(0, {})) end
      local does, n = {}, 1
      local function mark(act)
        n = n + 1
        if not view.marks[n] then return "" end
        does[view.marks[n]] = act or false
        return "%#" .. view.marks[n] .. "#"
      end
      local out, i = {}, 1
      while i <= #row do
        local at = row:find("%", i, true)
        if not at then out[#out + 1] = row:sub(i) break end
        out[#out + 1] = row:sub(i, at - 1)
        local rest = row:sub(at)
        local function take(pattern) local a, b, c, d = rest:find(pattern) if a then i = at + b return true, c, d end end
        local found, c, d = take("^%%(%d*)@([^@]*)@")
        if found then out[#out + 1] = mark({ call = d, id = tonumber(c) or 0 })
        else
          found, c = take("^%%(%d*)T")
          if found then out[#out + 1] = mark((tonumber(c) or 0) > 0 and { tab = tonumber(c) } or nil)
          else
            found, c = take("^%%(%d*)X")
            if found then out[#out + 1] = mark((tonumber(c) or 0) > 0 and { close = tonumber(c) } or nil)
            elseif take("^%%#[^#]*#") or take("^%%%$[^$]*%$") or take("^%%%d?%*") then
            elseif take("^%%%%") then out[#out + 1] = "%%"
            else
              take("^%%[%-%d%.]*{%%?.-}")
              if i <= at then i = at + 1 end
              out[#out + 1] = row:sub(at, i - 1)
            end
          end
        end
      end
      local fine, marked = pcall(vim.api.nvim_eval_statusline, table.concat(out), how)
      if fine and marked.str == seen.str then
        for k, h in ipairs(marked.highlights) do
          local next, act = marked.highlights[k + 1], does[h.group]
          local first = vim.fn.strdisplaywidth(marked.str:sub(1, h.start))
          if act then clicks[#clicks + 1] = { first, next and vim.fn.strdisplaywidth(marked.str:sub(1, next.start)) or columns, act } end
        end
      end
      return pieces
    end
    function view.click(column, count, button, keys)
      for _, c in ipairs(clicks) do
        if column >= c[1] and column < c[2] then
          local act = c[3]
          if act.call then vim.cmd(("call %s(%d, %d, '%s', '%s')"):format(act.call, act.id, count, button, keys))
          elseif act.close then pcall(vim.cmd, "confirm tabclose " .. act.close)
          elseif button == "l" then pcall(vim.cmd, "tabnext " .. act.tab) end
          return
        end
      end
    end
    -- 0.10 leaves the row empty that a viewer before this one drew itself.
    if not alone then vim.schedule(function() pcall(vim.cmd, "redrawtabline") end) end
    return { wheel = wheel }
    """#

    /// Calls one of the functions above, if the view has joined.
    static func call(_ name: String) -> String { "local v = _G.ContermXView; if v then return v.\(name)(...) end" }
}
