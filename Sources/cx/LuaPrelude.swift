/// The `cx` table scripts see. Written in Lua so that an error carries the
/// script's own file and line; everything it does goes through `call`, one
/// function in LuaCommands.swift.
let luaPrelude = #"""
local primitive, default = ...
-- Kept from the file of a plugin, which may lose the global.
local debug = debug
local loading = false
local actions, order, keys, modes, problems = {}, {}, {}, {}, {}

local function line(level)
  local i = debug.getinfo(level + 1, "l")
  return i and i.currentline > 0 and i.currentline or nil
end

local function make(host)
  local cx = {}

  local function call(name, args)
    if loading then
      error("cx." .. name .. " can't be used while init.lua is read; put it inside an action", 3)
    end
    local ok, v = primitive(host, name, args)
    if not ok then error(v, 3) end
    return v
  end

  local function options(o)
    if o ~= nil and type(o) ~= "table" then error("options are given as a table, like { timeout = 5 }", 3) end
    return o or {}
  end

  function cx.new(name, o)
    if type(name) == "table" then name, o = name.name, name end
    o = options(o)
    local v = call("new", { name = name, command = o.command, cwd = o.cwd, env = o.env })
    return v.pane, v.session
  end

  function cx.tab(session, o)
    if type(session) == "table" then session, o = session.session, session end
    o = options(o)
    local v = call("tab", { session = session, command = o.command, cwd = o.cwd, env = o.env, on = o.on })
    return v.pane, v.session
  end

  function cx.split(pane, o)
    if type(pane) == "table" then pane, o = pane.pane, pane end
    o = options(o)
    local v = call("split", { pane = pane, down = o.down, command = o.command, cwd = o.cwd, env = o.env, on = o.on })
    return v.pane, v.session
  end

  --- Opens a plugin beside a pane.
  function cx.plugin(name, o)
    o = options(o)
    local v = call("plugin", { name = name, args = o.args, pane = o.pane, down = o.down, cwd = o.cwd })
    return v.pane, v.session
  end

  function cx.run(pane, command, o)
    o = options(o)
    local v = call("run", { pane = pane, command = command, timeout = o.timeout })
    return v.status, v.output
  end

  function cx.send(pane, text, o)
    o = options(o)
    call("send", { pane = pane, text = text, enter = o.enter })
  end

  function cx.key(pane, ...) call("key", { pane = pane, keys = { ... } }) end

  function cx.read(pane, o)
    o = options(o)
    local v = call("read", { pane = pane, lines = o.lines })
    return v
  end

  function cx.wait(pane, o)
    o = options(o)
    local v = call("wait", { pane = pane, text = o.text, agent = o.agent, exit = o.exit, timeout = o.timeout })
    return v
  end

  function cx.report(state, o)
    o = options(o)
    call("report", { state = state, pane = o.pane, tool = o.tool })
  end

  function cx.sessions() local v = call("sessions", {}) return v end
  function cx.panes() local v = call("panes", {}) return v end
  --- The agents that run, each { pane, tool, phase, title, folder, began, since, changed }
  --- with `since`, when it came to that phase, the one that is most likely meant first: `meant`, a pane; then those in the tab
  --- of `near`, a pane or a block; then the one that last did something. With
  --- `folder` only those that work in it.
  function cx.agents(o)
    o = options(o)
    -- A shell can have come there through a link that macOS has for it.
    local function place(p) return (p:gsub("^/private/", "/"):gsub("(.)/$", "%1")) end
    local root, out, near = o.folder and place(o.folder), {}, {}
    for _, p in ipairs(call("panes", {})) do
      local at = p.cwd and place(p.cwd)
      if p.agent and (not root or p.id == o.meant or at and (at == root or root == "/" or at:sub(1, #root + 1) == root .. "/")) then
        out[#out + 1] = { pane = p.id, tool = p.agent.tool, phase = p.agent.phase, title = p.label or p.title, folder = p.cwd,
                          began = p.began, since = p.agentSince, changed = p.changed }
      end
    end
    local session
    for _, b in ipairs(#out > 1 and o.near and call("blocks", { verb = "list" }) or {}) do if b.id == o.near then session = b.session end end
    for _, tab in ipairs(session and call("layout", { session = session }) or {}) do
      local here, ids = false, {}
      local function go(t)
        if not t then return end
        if t.pane then ids[#ids + 1] = t.pane here = here or t.pane == o.near return end
        go(t.first) go(t.second)
      end
      go(tab.tree)
      if here then for _, id in ipairs(ids) do near[id] = true end end
    end
    local function score(a) return (a.pane == o.meant and 2e12 or near[a.pane] and 1e12 or 0) + (a.changed or 0) end
    table.sort(out, function(a, b)
      local x, y = score(a), score(b)
      if x ~= y then return x > y end
      return a.pane < b.pane
    end)
    return out
  end
  function cx.kill(pane) call("kill", { pane = pane }) end
  function cx.finish(session) call("finish", { session = session }) end
  function cx.focus(pane) call("focus", { pane = pane }) end
  function cx.open(what) call("open", { what = what }) end
  function cx.rename(session, name) call("rename", { session = session, name = name }) end
  function cx.layout(session) return call("layout", { session = session }) end
  function cx.undo(session) call("undo", { session = session }) end
  function cx.redo(session) call("redo", { session = session }) end
  function cx.timeline(session, lines) return call("timeline", { session = session, lines = lines and tostring(lines) }) end
  function cx.branch(session, at) return call("branch", { session = session, at = at and tostring(at) }) end
  function cx.label(pane, name) call("label", { pane = pane, name = name }) end
  function cx.zoom(pane, on) call("zoom", { pane = pane, off = on == false }) end
  function cx.swap(pane, other) call("swap", { pane = pane, other = other }) end
  function cx.resize(pane, direction, percent) call("resize", { pane = pane, direction = direction, percent = percent }) end
  function cx.move(pane, other, o)
    call("move", { pane = pane, other = other, down = o and o.down })
  end
  function cx.sleep(seconds) call("sleep", { seconds = seconds }) end
  function cx.app(name) call("app", { name = name }) end

  function cx.exec(command, o)
    o = options(o)
    local v = call("exec", { command = command, cwd = o.cwd })
    return v.status, v.output
  end

  function cx.events(o)
    o = options(o)
    local handle = call("events", { blocks = o.blocks })
    return function()
      local ok, e = primitive(host, "next", { handle = handle, event = o.event, pane = o.pane,
                                              session = o.session, block = o.block, name = o.name,
                                              timeout = o.timeout })
      if not ok then error(e, 2) end
      return e or nil
    end
  end

  --- Blocks of every type, by what their contracts say.
  cx.block = {}
  function cx.block.types() local v = call("blocks", { verb = "types" }) return v end
  function cx.block.list() local v = call("blocks", { verb = "list" }) return v end
  function cx.block.open(kind, args, o)
    o = options(o)
    local v = call("blocks", { verb = "open", type = kind, args = args, cwd = o.cwd, beside = o.beside, down = o.down, session = o.session, on = o.on })
    return v
  end
  function cx.block.inspect(block) local v = call("blocks", { verb = "inspect", block = block }) return v end
  function cx.block.call(block, method, args, o)
    o = options(o)
    local v = call("blocks", { verb = "call", block = block, method = method, args = args, timeout = o.timeout })
    return v
  end
  function cx.block.close(block) call("blocks", { verb = "close", block = block }) end

  return cx
end

local function outside(name)
  return function() error("cx." .. name .. " belongs in init.lua", 2) end
end

local cx = make(default)
cx.action, cx.bind, cx.mode = outside("action"), outside("bind"), outside("mode")

function cx.host(name)
  if name == nil or name == "local" then return make(nil) end
  if type(name) ~= "string" then error("cx.host needs the name of a machine", 2) end
  return make(name)
end

local configure = {}

--- What a key does: the name of an action, a function, or a mode.
local function target(what, keysText, mode, at)
  if type(what) == "function" then
    local name = "key " .. (mode and mode .. " " or "") .. keysText
    actions[name] = what
    order[#order + 1] = { name = name, hidden = true }
    return name
  elseif type(what) == "table" and what.mode then return "mode:" .. what.mode
  elseif type(what) == "string" then return what end
  problems[#problems + 1] = { line = at, text = "a key needs the name of an action or a function" }
end

function configure.action(name, o, run)
  if type(o) == "function" then o, run = {}, o end
  if type(name) ~= "string" or name == "" or type(run) ~= "function" or type(o) ~= "table" then
    error('write it as cx.action("Name", { icon = "bolt" }, function(ctx) … end)', 2)
  end
  if actions[name] then
    problems[#problems + 1] = { line = line(2), text = "there are two actions named “" .. name .. "”" }
    return
  end
  actions[name] = run
  order[#order + 1] = { name = name, icon = o.icon and tostring(o.icon), detail = o.detail and tostring(o.detail) }
end

function configure.bind(keysText, what)
  if type(keysText) ~= "string" then error('write it as cx.bind("cmd+shift+y", "Name")', 2) end
  local at = line(2)
  local name = target(what, keysText, nil, at)
  if name then keys[#keys + 1] = { keys = keysText, action = name, line = at } end
end

function configure.mode(name, bindings)
  if type(name) ~= "string" or name == "" or type(bindings) ~= "table" then
    error('write it as cx.mode("resize", { h = "Name" })', 2)
  end
  local at, sorted = line(2), {}
  for k in pairs(bindings) do sorted[#sorted + 1] = tostring(k) end
  table.sort(sorted)
  modes[#modes + 1] = name
  for _, k in ipairs(sorted) do
    local to = target(bindings[k], k, name, at)
    if to then keys[#keys + 1] = { keys = k, action = to, mode = name, line = at } end
  end
  return { mode = name }
end

_G.cx = cx

return {
  isLoading = function() return loading end,
  configure = function(on, folder)
    loading = on
    -- `require` finds what lies beside init.lua.
    if folder then package.path = folder .. "/?.lua;" .. package.path end
    for k, v in pairs(configure) do cx[k] = on and v or outside(k) end
  end,
  config = function()
    return { actions = order, keys = keys, modes = modes, problems = problems }
  end,
  action = function(name) return actions[name] end,
}
"""#
