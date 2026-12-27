-- The coding agents on this machine and how each is doing. It uses nothing that
-- isn't there for every block: see "Blocks" in PLUGINS.md.
local ui = cx.ui

--- Each agent that runs, with what it is known as here.
local function look()
  local names, out = {}, {}
  for _, s in ipairs(cx.sessions()) do names[s.id] = s.label or s.title end
  for _, p in ipairs(cx.panes()) do
    local session = p.session and names[p.session]
    if p.agent then
      out[#out + 1] = { pane = p.id, tool = p.agent.tool, phase = p.agent.phase, title = p.label or p.title or session or p.agent.tool,
                        session = session }
    end
  end
  table.sort(out, function(a, b) return a.pane < b.pane end)
  return out
end

local function same(a, b)
  if #a ~= #b then return false end
  for i, x in ipairs(a) do
    for _, k in ipairs { "pane", "tool", "phase", "title", "session" } do if x[k] ~= b[i][k] then return false end end
  end
  return true
end

--- Brings the state up to date, and tells of an agent that has stopped.
local function update(self, quietly)
  local ok, now = pcall(look)
  -- The server is being replaced; the next look finds the new one.
  if not ok then return end
  local before = {}
  for _, a in ipairs(self.state.agents) do before[a.pane] = a end
  for _, a in ipairs(now) do
    local was = before[a.pane]
    a.since = was and was.phase == a.phase and was.since or os.time()
  end
  local minute = #now > 0 and os.time() // 60 or 0
  if same(self.state.agents, now) and minute == self.state.minute then return end
  self:set { agents = now, minute = minute }
  if quietly then return end
  for _, a in ipairs(now) do
    local was = before[a.pane]
    if a.phase ~= "working" and was and was.phase ~= a.phase then
      self:tell(a.phase == "attention" and "waiting" or "done", { pane = a.pane, title = a.title, tool = a.tool })
    end
  end
end

local function ago(since)
  local m = math.max(0, os.time() - since) // 60
  return m < 1 and "just now" or m < 60 and m .. " min" or m // 60 .. " h " .. m % 60 .. " min"
end

local groups = {
  { phase = "attention", title = "Waiting for You", icon = "warning" },
  { phase = "ready", title = "Done", icon = "check" },
  { phase = "working", title = "Working", icon = "play" },
}
local who = { { "pane", "text", "Its pane", required = true }, { "title", "text", "What the pane is called", required = true },
              { "tool", "text", "Which agent it is", required = true } }

return {
  api = 1,
  about = "The coding agents on this machine, and which of them wait for you.",
  state = {
    { "agents", "list", "Each with pane, title, session, tool, phase (working, attention or ready) and since, in seconds since 1970", required = true },
    { "minute", "integer", "Another each minute, for how long ago that was", required = true },
  },
  events = { waiting = { "An agent needs an answer", gives = who }, done = { "An agent has finished", gives = who } },
  open = function(self, _, again)
    if not again then self:set { agents = {}, minute = 0 } end
    update(self, true)
    ui.every(2, function() update(self) end)
  end,
  view = function(self)
    local parts, waiting = {}, 0
    for _, g in ipairs(groups) do
      local rows = {}
      for _, a in ipairs(self.state.agents) do
        if a.phase == g.phase then
          rows[#rows + 1] = { id = a.pane, title = a.title, detail = a.tool .. ", " .. ago(a.since), icon = g.icon,
                          -- One without a session here can only be gone to where that is kept.
                          pane = a.session and a.pane or nil }
        end
      end
      if g.phase == "attention" then waiting = #rows end
      if #rows > 0 then parts[#parts + 1] = { kind = "rows", title = g.title, rows = rows } end
    end
    return {
      title = "Agents", icon = "person",
      detail = waiting > 0 and waiting .. " waiting" or #self.state.agents > 0 and #self.state.agents .. " running" or nil,
      parts = #parts > 0 and parts or nil,
      note = "No agent is running here",
    }
  end,
}
