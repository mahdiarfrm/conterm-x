/// What runs inside Neovim for the view. It lasts as long as the view is
/// attached and leaves nothing behind.
enum EditorScript {
    /// Given the number of the channel and whether nobody else looks on.
    /// Answers with how many lines a notch of a wheel stands for.
    static let join = #"""
    local chan, alone = ...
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
    function view.leave()
      if alone and vim.o.mousescroll == "ver:1,hor:1" then vim.o.mousescroll = kept end
      if alone and vim.g.snacks_scroll == false then vim.g.snacks_scroll = snacks end
      pcall(vim.api.nvim_del_augroup_by_name, "conterm-x-view")
      if _G.ContermXView == view then _G.ContermXView = nil end
    end
    vim.api.nvim_create_autocmd("UILeave", { group = group, callback = function()
      if vim.v.event.chan == chan then view.leave() end
    end })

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
    -- What keys with the Command key do in every text field of a Mac.
    local usual = { ["<D-Left>"] = "<Home>", ["<D-Right>"] = "<End>", ["<D-Up>"] = "<C-Home>", ["<D-Down>"] = "<C-End>" }
    -- Such a key: the user's own mapping goes first. One that nobody has a use
    -- for is dropped, or insert mode would write its name.
    function view.command(key, name)
      local mode = vim.api.nvim_get_mode().mode
      local kind = mode:sub(1, 2) == "no" and "o" or ({ v = "x", V = "x", ["\22"] = "x", S = "s", ["\19"] = "s", R = "i" })[mode:sub(1, 1)] or mode:sub(1, 1)
      if vim.fn.maparg(key, kind) ~= "" then vim.api.nvim_input(key) return end
      if name and view[name] then return view[name]() end
      if key == "<D-BS>" and kind == "i" then vim.api.nvim_input("<C-u>") return end
      if usual[key] then vim.api.nvim_input(usual[key]) end
    end
    function view.save()
      if vim.bo.buftype ~= "" then return end
      if vim.api.nvim_buf_get_name(0) == "" then vim.api.nvim_input("<C-\\><C-n>:write ") return end
      vim.cmd("silent write")
    end
    function view.open(files)
      for _, f in ipairs(files) do vim.cmd.edit(vim.fn.fnameescape(f)) end
    end
    return { wheel = wheel }
    """#

    /// Calls one of the functions above, if the view has joined.
    static func call(_ name: String) -> String { "local v = _G.ContermXView; if v then return v.\(name)(...) end" }
}
