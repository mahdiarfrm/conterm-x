-- What there is to do in a folder, for you and the agents that work there. You
-- write things down as they come to mind; an agent gets one at a time, and says
-- when it is done or what it has to know first. It uses nothing that isn't there
-- for every block: see "Blocks" in PLUGINS.md.
local ui = cx.ui
-- How many finished things are shown, and how long a text can be.
local most, long = 40, 20000

local function name_of(path) return path:match("[^/]+$") or path end
-- Without who says so. What it is about can have a colon too.
local function reason(e) return (tostring(e):gsub("^cx[%w_.]*: ", ""):gsub("^%S+:%d+: ", "")) end
local function counted(n, one, many) return n == 1 and "1 " .. one or n .. " " .. (many or one .. "s") end
local function called(tool) return (not tool or tool == "generic") and "The agent" or tool:gsub("^%l", string.upper) end
local function clean(s) return ((utf8.len(s) and s or s:gsub("[\128-\255]", "?")):gsub("\r\n?", "\n"):gsub("[\1-\8\11-\31\127]", ""):match("^%s*(.-)%s*$")) end
local function ago(at)
  local m = math.max(0, os.time() - at) // 60
  return m < 1 and "just now" or m < 60 and m .. " min" or m < 1440 and m // 60 .. " h" or counted(m // 1440, "day")
end
--- At most so many letters.
local function short(s, n)
  local e = #s > n and utf8.offset(s, n + 1)
  return e and s:sub(1, e - 1) .. "…" or s
end

-- MARK: The list

-- It is kept as what happened to it, so that several can have it open at once:
-- this block, those on other devices, and the agents, whose commands are blocks
-- of their own. What there is now follows from that, the same for all.
local store, last, all, order, working, gone = nil, 0, {}, {}, {}, nil
-- How many were ever put on it, which numbers them, and the number that each
-- entry gave.
local count, numbers = 0, {}

local function place(id, first)
  for i, other in ipairs(order) do if other == id then table.remove(order, i) break end end
  if first then table.insert(order, 1, id) else order[#order + 1] = id end
end
local happens = {
  add = function(e, n)
    count = count + 1
    local id = tostring(count)
    numbers[n] = id
    all[id] = { id = id, text = e.text or "", files = e.files or {}, by = e.by, at = e.at or 0, status = "next" }
    place(id)
  end,
  edit = function(e, _, it) it.text = e.text or it.text end,
  first = function(e) for i = #(e.ids or {}), 1, -1 do if all[e.ids[i]] then place(e.ids[i], true) end end end,
  give = function(e, _, it) it.status, it.pane, it.tool, it.from, it.since, it.was = "on", e.pane, e.tool, e.tree, e.at or 0, e.was end,
  ask = function(e, _, it) it.status, it.question, it.answer, it.since = "asks", e.text or "", nil, e.at or 0 end,
  answer = function(e, _, it) it.status, it.answer = "next", e.text or "" place(it.id, true) end,
  done = function(e, n, it)
    it.ended = n
    it.status, it.said, it.to, it.changed, it.added, it.removed, it.since = "done", e.text, e.tree, e.files, e.added, e.removed, e.at or 0
    it.tool = e.tool or it.tool
  end,
  -- It had not been taken after all, or wasn't done after all.
  again = function(e) for i = #(e.ids or {}), 1, -1 do
    local it = all[e.ids[i]]
    if it then it.status = "next" place(it.id, true) end
  end end,
  remove = function(e)
    gone = {}
    for _, id in ipairs(e.ids or {}) do if all[id] and not all[id].isGone then all[id].isGone = true gone[#gone + 1] = id end end
  end,
  back = function() for _, id in ipairs(gone or {}) do all[id].isGone = nil end gone = nil end,
  clear = function() for _, it in pairs(all) do if it.status == "done" then it.isGone = true end end end,
  -- Whether an agent gets the next one by itself. `began` tells it from another
  -- that is started there later.
  work = function(e) if e.pane then working[e.pane] = e.on and { tool = e.tool, began = e.began } or nil end end,
}
-- What came in while this one was open, and wasn't looked at yet.
local news = {}
--- Takes in what has happened since.
local function read()
  local new, now = store:read(last)
  for i, e in ipairs(new) do
    local f, it = happens[e["do"]], e.id and all[e.id]
    if f and (it or e.id == nil) then f(e, last + i, it) end
    news[#news + 1] = e
  end
  last = now
end
--- Writes down what happened. It is decided by `f`, which sees the list as it is
--- at that moment and gives nothing if there is nothing to do.
local function write(f)
  for _ = 1, 20 do
    read()
    local e = f()
    if not e then return end
    e.at = os.time()
    local n = store:add(e, last)
    if n then read() return n, e end
  end
  error("the list changes all the time; try again", 0)
end
local function known(id)
  local it = all[(id:gsub("^#", ""))]
  if not it or it.isGone then error("there is no " .. id .. " on the list of " .. name_of(store.name), 0) end
  return it
end
local function with(status)
  local out = {}
  for _, id in ipairs(order) do local it = all[id] if it.status == status and not it.isGone then out[#out + 1] = it end end
  if status == "done" then table.sort(out, function(a, b) return a.ended > b.ended end) end
  return out
end

-- MARK: Where it is

-- On a Mac without its developer tools, git is a program that asks for them.
--
-- A repository can name a program that git passes every file through, and a
-- place to fetch from what a partial clone lacks. Neither is started: a filter
-- that the repository's own config names is replaced by none, in the environment,
-- where a name with `=` in it stays in one piece. Those of the user's config
-- stay. A git too old to say whose a filter is gets none of them. Where that
-- can't be told at all, or git is too old to take config from the environment,
-- git isn't asked anything.
local git = [[
has() { p=$(command -v git) && { [ "$p" != /usr/bin/git ] || [ "$(uname)" != Darwin ] || xcode-select -p >/dev/null 2>&1; }; }
own() {
  [ -z "$_own" ] || return 0
  _q='^filter\..*\.(clean|process)$'
  _f=$(git config --show-scope --name-only --get-regexp "$_q" 2>/dev/null); _r=$?
  [ $_r -le 1 ] || { _f=$(git config --name-only --get-regexp "$_q" 2>/dev/null); _r=$?; }
  [ $_r -le 1 ] || return 1
  _n=${GIT_CONFIG_COUNT:-0}; _t=$(printf '\t'); _l=
  while IFS=$_t read -r _s _k; do
    case $_s in local|worktree) ;; filter.*) _k=$_s;; *) continue;; esac
    _l=${_k%.*}
    for _v in clean= process= required=false; do
      export "GIT_CONFIG_KEY_$_n=$_l.${_v%%=*}" "GIT_CONFIG_VALUE_$_n=${_v#*=}"; _n=$((_n + 1))
    done
  done <<_E
$_f
_E
  export GIT_CONFIG_COUNT=$_n GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=
  [ -z "$_l" ] || [ "$(git config --get "$_l.required" 2>/dev/null)" = false ] || return 1
  _own=1
}
g() { own || return 1; git -c core.quotepath=off -c core.fsmonitor=false -c core.safecrlf=false "$@" 2>/dev/null; }
export LC_ALL=C
]]
--- A folder, its repository, and what all copies of that repository share.
local whereabouts = git .. [[
cd "$1" 2>/dev/null || exit 1
if has && own; then
  t=$(g rev-parse --show-toplevel) && c=$(g rev-parse --git-common-dir) && c=$(cd "$c" 2>/dev/null && pwd -P)
fi
printf '%s\0%s\0%s\0' "$(pwd -P)" "$t" "$c"
]]
-- Everything as it is now, as git would have it in a commit: also what isn't
-- committed, and what is new. The repository isn't touched, neither its index nor
-- its objects. What is large is left out, and so are the many files that some
-- program made and nobody told git to ignore.
local snapshot = git .. [[
has && own || exit 1
o=$1/objects; i=$1/index.$$
x=$(g rev-parse --git-path index); a=$(g rev-parse --git-path objects) || exit 1
case "$a" in *:*) exit 1;; /*) ;; *) a=$PWD/$a;; esac
mkdir -p "$o" || exit 1
trap 'rm -f "$i" "$i.lock"' EXIT
[ ! -f "$x" ] || cp -p "$x" "$i" || exit 1
export GIT_INDEX_FILE="$i" GIT_OBJECT_DIRECTORY="$o" GIT_ALTERNATE_OBJECT_DIRECTORIES="$a"
small() { m=$1; shift; xargs -0 sh -c 'm=$1; shift; [ $# -gt 0 ] || exit 0; for f do shift; set -- "$@" "./$f"; done; find "$@" -maxdepth 0 \( -type l -o -type f -size -"$m" \) -print0 2>/dev/null' sh "$m"; }
g ls-files -z -d | g update-index -z --force-remove --stdin
g ls-files -z -m | small 16384 | g update-index -z --add --replace --stdin
n=$(g ls-files -z -o --exclude-standard | tr -dc '\000' | wc -c)
[ "$n" -gt 500 ] || g ls-files -z -o --exclude-standard | small 2048 | g update-index -z --add --replace --stdin
t=$(g write-tree) || exit 1
printf '%s\n' "$t"
[ -z "$2" ] || g diff --no-ext-diff --no-textconv --shortstat "$2" "$t" --
]]
local function run(folder, script, args, done) return ui.exec({ "/bin/sh", "-c", script, "sh", table.unpack(args) }, { cwd = folder }, done) end

--- What is in the folder now, and what is different since `from`.
local function snap(self, from, done)
  if self.state.repository == "" then return done(nil) end
  run(self.state.folder, snapshot, { store.folder, from or "" }, function(status, out)
    local tree = status == 0 and out:match("^(%x+)\n")
    if not tree then return done(nil) end
    done(tree, { files = tonumber(out:match("(%d+) file")) or 0, added = tonumber(out:match("(%d+) insertion")) or 0, removed = tonumber(out:match("(%d+) deletion")) or 0 })
  end)
end

-- What waits until it is known which list it is about.
local waiting = {}
local publish, look

--- Goes to the list of a folder: that of its repository, in whichever copy, or
--- else that of a folder it is in which has one.
local function go(self, folder, meant, done)
  if folder == "~" or folder:sub(1, 2) == "~/" then folder = (os.getenv("HOME") or "") .. folder:sub(2) end
  run("/", whereabouts, { folder }, function(status, out)
    local here, top, common = out:match("^(.-)%z(.-)%z(.-)%z$")
    if status ~= 0 or not here then return done("there is no folder " .. folder) end
    local key = common ~= "" and (common:gsub("/%.git$", "")) or here
    if common == "" then
      local best
      for _, name in ipairs(ui.stores()) do
        if (here == name or here:sub(1, #name + 1) == name .. "/" and name ~= os.getenv("HOME")) and #name > #(best or "") then best = name end
      end
      key = best or here
    end
    if not store or store.name ~= key then store, last, all, order, working, gone, count, numbers = ui.store(key), 0, {}, {}, {}, nil, 0, {} end
    self:set { folder = top ~= "" and top or key, repository = common, list = key, name = key == os.getenv("HOME") and "Home" or name_of(key) }
    if meant then self:set { meant = meant } end
    read()
    news = {}
    self:clear("problem")
    done()
  end)
end
--- A method that needs the list, which is found out while others go on.
local function listed(f)
  return function(self, args, done)
    if store then return f(self, args, done) end
    waiting[#waiting + 1] = function(why)
      if why then return done(nil, why) end
      local ok, v = pcall(f, self, args, done)
      if not ok then done(nil, reason(v)) elseif v ~= self.later then done(v) end
    end
    return self.later
  end
end

-- MARK: Agents

-- The agents by their panes, with what each does and since when that is so.
local agents, best, holds = {}, nil, nil
local function meet(self)
  local ok, near = pcall(cx.agents, { folder = self.state.folder, near = self.id, meant = self.state.meant })
  -- The server is being replaced; the next look finds the new one.
  if not ok then return false end
  local isElsewhere, now = false, {}
  for _, a in ipairs(near) do now[a.pane] = a end
  for _, it in pairs(all) do if it.status == "on" and not it.isGone and it.pane and not now[it.pane] then isElsewhere = true end end
  for p in pairs(working) do if not now[p] then isElsewhere = true end end
  if isElsewhere then
    local ok, others = pcall(cx.agents)
    if not ok then return false end
    for _, a in ipairs(others) do now[a.pane] = now[a.pane] or a end
  end
  for p, a in pairs(now) do
    local was = agents[p]
    a.since = a.since or was and was.phase == a.phase and was.since or os.time()
  end
  agents, best = now, near[1]
  return true
end

--- Why something that an agent is on needs you, if it does. That it has ended its
--- turn says nothing about whether it is done.
local function trouble(it)
  -- Whoever took it outside of any pane can't be looked at.
  if it.pane == "" then return end
  local a, who = agents[it.pane], called(it.tool)
  if not a then return who .. " has ended" end
  if a.phase == "attention" then return who .. " asks something in its terminal" end
  if a.phase ~= "ready" or os.time() - a.since < 3 then return end
  if a.since ~= it.was then return who .. " stopped and didn’t say that it is done" end
  return os.time() - it.since > 20 and who .. " didn’t begin with it" or nil
end

--- What an agent is told of one of them.
local function message(it)
  local out = { it.text }
  if #it.files > 0 then out[#out + 1] = (#it.files == 1 and "The file for it: " or "The files for it:\n") .. table.concat(it.files, "\n") end
  if it.answer then out[#out + 1] = "You asked: " .. it.question .. "\nThe answer: " .. it.answer end
  out[#out + 1] = ("(Number %s on the list of %s. When it is done, run: cx todo done %s 'what you did, in a line'. If you can’t go on without an answer, run: cx todo ask %s 'the question', and stop there; the answer comes later.)")
    :format(it.id, name_of(store.name), it.id, it.id)
  return table.concat(out, "\n\n")
end

local isGiving, taken = false, "somebody else has it already"
--- Gives one to an agent. Only one of all who try at the same moment can.
local function give(self, it, to, gently, done)
  if isGiving then return done("something is just being sent") end
  isGiving = true
  local function over(why) isGiving = false publish(self) done(why) end
  snap(self, nil, function(tree)
    local ok, n = pcall(write, function()
      return all[it.id].status ~= "on" and not all[it.id].isGone and { ["do"] = "give", id = it.id, pane = to.pane, tool = to.tool, was = to.since, tree = tree } or nil
    end)
    if not ok or not n then return over(not ok and reason(n) or taken) end
    local ok, why = pcall(cx.block.call, to.pane, "say", { text = message(it), gently = gently })
    if ok then return over() end
    write(function() return { ["do"] = "again", ids = { it.id } } end)
    over(reason(why))
  end)
end

--- Why the next one has to wait, if it does: what was just done is looked at by
--- the checks of the folder before anything else changes it.
local function unproven(self, a)
  local ok, blocks = pcall(cx.block.list)
  for _, b in ipairs(ok and blocks or {}) do
    local s = b.state
    if b.type == "checks" and s.folder == self.state.folder and s.auto and #(s.checks or {}) > 0 then
      if s.phase == "running" or (s.judged or 0) < a.since then return "the checks run first" end
      if s.phase == "failed" then return "the checks fail" end
    end
  end
end

--- Gives the next one to each agent that takes them by itself and has nothing to do.
local function hand(self)
  if isGiving then return end
  holds = nil
  for pane, w in pairs(working) do
    local a, isBusy = agents[pane], false
    if not a or a.began ~= w.began then
      -- What was agreed was agreed with that one.
      write(function() return working[pane] and { ["do"] = "work", pane = pane, on = false } or nil end)
      return publish(self)
    end
    for _, it in ipairs(with("on")) do isBusy = isBusy or it.pane == pane end
    local it = with("next")[1]
    if it and not isBusy and a.phase == "ready" and os.time() - a.since >= 3 then
      holds = unproven(self, a)
      if holds then return publish(self) end
      return give(self, it, a, true, function(why)
        -- The next one is looked for at the next beat.
        if why and why ~= taken then holds = why publish(self) end
      end)
    end
  end
end

-- MARK: What there is

local shown
function publish(self)
  local out, now = {}, { last, holds or "", best and best.pane .. best.tool or "", self.state.folder, os.time() // 60 }
  for _, status in ipairs { "asks", "on", "next", "done" } do
    for i, it in ipairs(with(status)) do
      if status == "done" and i > most then break end
      local why = status == "on" and trouble(it) or nil
      now[#now + 1] = why
      out[#out + 1] = { id = it.id, text = short(it.text, 400), status = status, files = it.files, question = status == "asks" and it.question or nil,
                        said = status == "done" and it.said or nil, tool = it.tool, trouble = why }
    end
  end
  now = table.concat(now, "\0")
  if now == shown then return end
  shown = now
  local w = best and working[best.pane]
  self:set { items = out, version = self.state.version + 1 }
  if best then self:set { agent = { pane = best.pane, tool = best.tool, takes = w ~= nil } } else self:clear("agent") end
end

--- Whether this one is open, and not only there for a command, and another one
--- for this list, if there is one.
local function isOpen(self)
  local ok, blocks = pcall(cx.block.list)
  local here, there = false, nil
  for _, b in ipairs(ok and blocks or {}) do
    if b.id == self.id then here = true elseif b.type == "todo" and b.state.list == store.name then there = b.id end
  end
  return here, there
end
function look(self)
  if not store then return end
  read()
  local new = news
  news = {}
  for _, e in ipairs(new) do
    local it = e.id and all[e.id]
    if e["do"] == "ask" and it and it.status == "asks" then
      self:tell("asks", { id = it.id, question = it.question })
    elseif e["do"] == "done" and it and it.status == "done" then self:tell("done", { id = it.id, said = it.said }) end
  end
  if meet(self) then hand(self) end
  publish(self)
end

--- Takes away what is only kept for things that are off the list.
local function sweep(self, done)
  local isUsed, needsTrees = {}, false
  for _, it in pairs(all) do
    if not it.isGone then
      needsTrees = needsTrees or it.from ~= nil
      for _, f in ipairs(it.files) do isUsed[f] = true end
    end
  end
  for _, f in ipairs(self.state.draft) do isUsed[f] = true end
  local old = {}
  local ok, there = pcall(ui.files, store.folder .. "/files")
  for _, f in ipairs(ok and there or {}) do
    local path = store.folder .. "/files/" .. f.name
    if not isUsed[path] then old[#old + 1] = path end
  end
  if not needsTrees then old[#old + 1] = store.folder .. "/objects" end
  if #old == 0 then return done() end
  run(store.folder, 'rm -rf -- "$@"', old, function() done() end)
end

--- Beside this one, or in the block of that type which is in the tab already.
local function show(self, kind, again, args)
  local there, session = nil, nil
  local function has(t, id) return t and (t.pane == id or has(t.first, id) or has(t.second, id)) end
  local blocks = cx.block.list()
  for _, b in ipairs(blocks) do if b.id == self.id then session = b.session end end
  for _, tab in ipairs(session and cx.layout(session) or {}) do
    if has(tab.tree, self.id) then for _, b in ipairs(blocks) do if b.type == kind and has(tab.tree, b.id) then there = b.id end end end
  end
  if there then cx.block.call(there, again, args) return there end
  return cx.block.open(kind, args, { cwd = self.state.folder, beside = session and self.id or nil })
end

local function text_of(s, what)
  s = clean(s)
  if s == "" then error("say " .. what, 0) end
  if #s > long then error("that is too long: at most " .. long .. " letters", 0) end
  return s
end
local function ids_of(ids)
  local out = {}
  for i, id in ipairs(ids) do out[i] = known(id).id end
  return out
end
--- Who typed the command, when that was an agent.
local function typist(pane)
  local ok, there = pcall(cx.agents)
  for _, a in ipairs(pane and ok and there or {}) do if a.pane == pane then return a end end
  return {}
end

--- What there is to see: the list, or one of it.
local function seen(self, args)
  if args.of then
    local it = all[args.of]
    if not it then return { title = "", note = "It isn’t there any more" } end
    local parts = { { kind = "prose", text = it.text } }
    for _, f in ipairs(it.files) do
      local ext = (f:match("%.([^./]+)$") or ""):lower()
      if ext ~= "" and ("png jpg jpeg gif heic webp tiff"):find(ext, 1, true) then parts[#parts + 1] = { kind = "image", file = f, height = 420, about = name_of(f) }
      else parts[#parts + 1] = { kind = "rows", rows = { { id = f, title = name_of(f), icon = "file", file = f } } } end
    end
    if it.question then parts[#parts + 1] = { kind = "prose", title = called(it.tool) .. " Asked", text = it.question } end
    if it.answer then parts[#parts + 1] = { kind = "prose", title = "The Answer", text = it.answer } end
    if it.said then parts[#parts + 1] = { kind = "prose", title = "What Was Done", detail = it.added and counted(it.changed, "file") .. ", +" .. it.added .. " −" .. it.removed or nil, text = it.said } end
    return { title = "Number " .. it.id, detail = (it.by and "from " .. called(it.by) .. ", " or "") .. ago(it.at), parts = parts }
  end
  local s, rows, left, asked = self.state, {}, 0, 0
  if not store then return { title = s.name, icon = "checklist", note = s.problem and s.problem:gsub("^%l", string.upper) or "" } end
  local who = best and called(best.tool)
  local takes = best and working[best.pane]
  local function row(it, group, icon, text, detail, actions, mark)
    local first, rest = it.text:match("^([^\n]*)\n?(.*)$")
    actions[#actions + 1] = { title = "Remove", icon = "remove", key = "cmd+backspace", many = "ids", call = { method = "remove", args = { ids = { it.id } } } }
    rows[#rows + 1] = { id = it.id, group = group, icon = icon, title = short(first, 300), text = text or rest ~= "" and short(rest, 200) or nil, detail = detail, view = true, actions = actions, mark = mark }
    return rows[#rows]
  end
  local function tick(it) return { title = "Done", icon = "check", many = "ids", call = { method = "tick", args = { ids = { it.id } } } } end
  local function again(it, title) return { title = title, icon = "undo", many = "ids", call = { method = "again", args = { ids = { it.id } } } } end
  local on, stopped = {}, {}
  for _, it in ipairs(with("on")) do table.insert(trouble(it) and stopped or on, it) end
  for _, it in ipairs(with("asks")) do
    asked = asked + 1
    row(it, "Needs You", "message", it.question, called(it.tool), {
      { title = "Answer", icon = "edit", key = "enter", into = "text", call = { method = "answer", args = { id = it.id, text = "" } } }, tick(it) })
  end
  for _, it in ipairs(stopped) do
    asked = asked + 1
    row(it, "Needs You", "warning", trouble(it), ago(it.since), { tick(it), again(it, "Back on the List") }).pane = agents[it.pane] and it.pane or nil
  end
  for _, it in ipairs(on) do
    row(it, "On It", "working", nil, called(it.tool) .. ", " .. ago(it.since), { tick(it), again(it, "Back on the List") }).pane = agents[it.pane] and it.pane or nil
  end
  for i, it in ipairs(with("next")) do
    left = left + 1
    local actions = { { title = "Edit", icon = "edit", key = "enter", into = "text", call = { method = "change", args = { id = it.id, text = it.text } } } }
    if who then actions[#actions + 1] = { title = "Send to " .. who .. " Now", icon = "play", key = "cmd+enter", call = { method = "send", args = { id = it.id } } } end
    if i > 1 then actions[#actions + 1] = { title = "Do First", icon = "up", key = "cmd+up", many = "ids", call = { method = "first", args = { ids = { it.id } } } } end
    actions[#actions + 1] = tick(it)
    row(it, "Next", "circle", it.answer and "Your answer: " .. it.answer or nil, #it.files > 0 and counted(#it.files, "file") or it.by and "from " .. called(it.by) or nil, actions, "Done")
  end
  local done = with("done")
  for i, it in ipairs(done) do
    if i > most then break end
    local actions = {}
    if it.to then actions[1] = { title = "Review", icon = "changes", key = "enter", call = { method = "review", args = { id = it.id } } } end
    actions[#actions + 1] = again(it, "Not Done")
    row(it, "Done", "circle-check", it.said, it.to and "+" .. it.added .. " −" .. it.removed or ago(it.since), actions, "Not Done")
  end
  for i, f in ipairs(s.draft) do
    rows[#rows + 1] = { id = "draft " .. i, group = "Goes with What You Write", icon = "file", title = name_of(f), file = f,
                        actions = { { title = "Leave Out", icon = "remove", key = "cmd+backspace", many = "paths", call = { method = "detach", args = { paths = { f } } } } } }
  end
  local actions = {}
  if who and (takes or left > 0) then
    actions[1] = { title = takes and "Pause" or "Give to " .. who, icon = takes and "pause" or nil, on = takes and true or nil, call = { method = "work", args = { on = not takes } } }
  end
  if gone then actions[#actions + 1] = { title = "Put Back", icon = "undo", key = "cmd+z", call = { method = "undo" } } end
  if #done > 0 then actions[#actions + 1] = { title = "Clear Done", icon = "archive", call = { method = "clear" } } end
  local open = left + #on + asked
  return {
    title = s.name, icon = "checklist",
    detail = holds and takes and "Waits: " .. holds or #rows > 0 and (open == 0 and "all done" or open .. " to do" .. (asked > 0 and ", " .. asked .. (asked == 1 and " needs you" or " need you") or "")) or nil,
    rows = #rows > 0 and rows or nil, note = "What comes to mind while " .. (who or "an agent") .. " works:\nwrite it down here",
    field = { title = "Add something to do", call = { method = "add" }, into = "text" },
    drop = { call = { method = "attach" }, into = "paths", move = "move" },
    aside = false,
    actions = actions,
  }
end

local id = { "id", "text", "Its number", required = true }
local ids = { "ids", "list", "Their numbers", required = true }
local me = { "pane", "text", "The pane of who does it", pane = true }
return {
  api = 6,
  about = "What there is to do in a folder, for you and the agents that work there.",
  takes = {
    { "path", "text", "The folder, or one in it; where it is opened unless given", path = true },
    { "agent", "text", "The pane of the agent that gets things to do; one that works in the folder unless given" },
  },
  again = "go",
  kept = true,
  state = {
    { "folder", "text", "The folder", required = true },
    { "repository", "text", "Its git repository, empty when there is none", required = true },
    { "list", "text", "The name the list is kept under", required = true },
    { "name", "text", "What it is called", required = true },
    { "items", "list", "Each with id, text, status (asks, on, next or done), files, and what there is of question, said, tool and trouble", required = true },
    { "agent", "object", "Who gets things to do: pane, tool, and takes, whether it gets the next one by itself" },
    { "meant", "text", "The pane it was opened for" },
    { "draft", "list", "The files that go with what is written next", required = true },
    { "problem", "text", "Why there is no list" },
    { "version", "integer", "Another when anything has changed", required = true },
  },
  events = {
    asks = { "An agent has to know something", gives = { { "id", "text", "About which", required = true }, { "question", "text", "What", required = true } } },
    done = { "Something is done", gives = { { "id", "text", "Which", required = true }, { "said", "text", "What was done" } } },
  },
  open = function(self, args, back)
    local folder = args.path or self.folder
    if back then folder = self.state.folder
    else self:set { folder = folder, repository = "", list = folder, name = name_of(folder), items = {}, draft = {}, version = 0 } end
    go(self, folder, args.agent, function(why)
      if why then self:set { problem = why } end
      local all = waiting
      waiting = {}
      for _, f in ipairs(all) do f(why) end
      if not why then
        meet(self)
        publish(self)
        -- What a command writes down is seen at once, and the agents are looked
        -- at less often.
        local beats = 0
        ui.every(0.5, function()
          beats = beats + 1
          read()
          if #news > 0 or beats % 4 == 0 then look(self) end
        end)
      end
    end)
  end,
  -- Nobody would see what an agent goes on to do.
  close = function(self)
    if not store or self.state.version == 0 or select(2, isOpen(self)) then return end
    read()
    for pane in pairs(working) do write(function() return { ["do"] = "work", pane = pane, on = false } end) end
  end,
  methods = {
    go = { "Shows the list of another folder",
      takes = { { "path", "text", "The folder, or one in it; without one it stays", path = true }, { "agent", "text", "The pane of the agent that gets things to do" } },
      run = function(self, args, done)
        go(self, args.path or self.state.folder, args.agent, function(why)
          if why then return done(nil, why) end
          meet(self)
          publish(self)
          done {}
        end)
        return self.later
      end },
    list = { "What is on it, to read", effect = "look", takes = { { "all", "flag", "Also what is done" } }, gives = { { "text", "text", "All of it", required = true } },
      run = listed(function(self, args)
        read()
        local out = {}
        for _, group in ipairs { { "asks", "Waits for an answer" }, { "on", "Being done" }, { "next", "Next" }, args.all and { "done", "Done" } or nil } do
          local its = with(group[1])
          if #its > 0 then out[#out + 1] = (#out > 0 and "\n" or "") .. group[2] end
          for i, it in ipairs(its) do
            if i > 200 then break end
            out[#out + 1] = ("%4s  %s"):format(it.id, (it.text:gsub("\n%s*", "\n      ")))
            if group[1] == "asks" then out[#out + 1] = "      Question: " .. it.question end
            if group[1] == "done" and it.said then out[#out + 1] = "      " .. it.said:gsub("\n%s*", "\n      ") end
            for _, f in ipairs(it.files) do out[#out + 1] = "      " .. f end
          end
        end
        return { text = #out > 0 and table.concat(out, "\n") or "Nothing is left to do" }
      end) },
    add = { "Puts something on the list",
      takes = { { "text", "text", "What there is to do", required = true }, { "files", "list", "Files for it, such as a picture", path = true }, me },
      gives = { { "id", "text", "Its number", required = true }, { "row", "text", "The same" } },
      run = listed(function(self, args)
        local e = { ["do"] = "add", text = text_of(args.text, "what there is to do"), files = args.files or {}, by = typist(args.pane).tool }
        for _, f in ipairs(self.state.draft) do e.files[#e.files + 1] = f end
        local n = write(function() return e end)
        self:set { draft = {} }
        publish(self)
        -- What is written is most often one of several, so nothing is selected.
        return { id = numbers[n] }
      end) },
    next = { "Takes the next one, and says what it is. As long as that isn’t done, it is the same one again",
      takes = { me }, gives = { { "text", "text", "What to do, and what to say when it is done", required = true } },
      run = listed(function(self, args, done)
        read()
        for _, it in ipairs(with("on")) do if args.pane and it.pane == args.pane then return { text = message(it) } end end
        snap(self, nil, function(tree)
          local who, it = typist(args.pane), nil
          local ok, why = pcall(write, function()
            it = with("next")[1]
            return it and { ["do"] = "give", id = it.id, pane = args.pane or "", tool = who.tool, was = who.since, tree = tree }
          end)
          if not ok then return done(nil, reason(why)) end
          publish(self)
          done { text = it and message(it) or #with("asks") > 0 and "Nothing is left to do but what waits for an answer" or "Nothing is left to do" }
        end)
        return self.later
      end) },
    done = { "Says that one is done", takes = { id, { "said", "text", "What was done, in a line" }, me },
      run = listed(function(self, args, done)
        read()
        local it = known(args.id)
        if it.status == "done" then return {} end
        snap(self, it.from, function(tree, new)
          local tool = typist(args.pane).tool
          local ok, why = pcall(write, function()
            local e = { ["do"] = "done", id = it.id, text = args.said and short(clean(args.said), 2000), tool = tool }
            if tree and it.from then e.tree, e.files, e.added, e.removed = tree, new.files, new.added, new.removed end
            return e
          end)
          if not ok then return done(nil, reason(why)) end
          publish(self)
          done {}
        end)
        return self.later
      end) },
    ask = { "Asks what has to be known before one can be done. The answer comes with it, when it is given out again",
      takes = { id, { "question", "text", "What", required = true }, me },
      run = listed(function(self, args)
        local text = text_of(args.question, "what you have to know")
        write(function() return { ["do"] = "ask", id = known(args.id).id, text = text } end)
        -- By whoever asks, so that it is told once, however many show the list.
        local here, there = isOpen(self)
        self:notify(called(typist(args.pane).tool or all[known(args.id).id].tool) .. " has a question", text, { asks = true, pane = here and self.id or there or args.pane })
        publish(self)
      end) },
    answer = { "Answers what was asked about one, which is then the next", takes = { id, { "text", "text", "The answer", required = true } },
      run = listed(function(self, args)
        local text = text_of(args.text, "what the answer is")
        write(function()
          local it = known(args.id)
          if it.status ~= "asks" then error("nothing is asked about " .. it.id, 0) end
          return { ["do"] = "answer", id = it.id, text = text }
        end)
        publish(self)
      end) },
    change = { "Says it in other words", takes = { id, { "text", "text", "What there is to do", required = true } },
      run = listed(function(self, args)
        local text = text_of(args.text, "what there is to do")
        write(function()
          local it = known(args.id)
          -- It has been told the words there were.
          if it.status == "on" then error(called(it.tool) .. " is on it already; tell it in its terminal", 0) end
          return { ["do"] = "edit", id = it.id, text = text }
        end)
        publish(self)
      end) },
    first = { "Puts some before all others", takes = { ids },
      run = listed(function(self, args) write(function() return { ["do"] = "first", ids = ids_of(args.ids) } end) publish(self) end) },
    tick = { "Marks some as done, by hand", takes = { ids },
      run = listed(function(self, args)
        for _, one in ipairs(args.ids) do write(function() return { ["do"] = "done", id = known(one).id } end) end
        publish(self)
      end) },
    again = { "Puts some back among those to do, before the others", takes = { ids },
      run = listed(function(self, args) write(function() return { ["do"] = "again", ids = ids_of(args.ids) } end) publish(self) end) },
    remove = { "Takes some off the list", takes = { ids },
      run = listed(function(self, args) write(function() return { ["do"] = "remove", ids = ids_of(args.ids) } end) publish(self) end) },
    undo = { "Puts back what was taken off last",
      run = listed(function(self) if not write(function() return gone and { ["do"] = "back" } or nil end) then error("there is nothing to put back", 0) end publish(self) end) },
    clear = { "Takes off all that is done", run = listed(function(self, _, done)
      write(function() return { ["do"] = "clear" } end)
      publish(self)
      sweep(self, function() done {} end)
      return self.later
    end) },
    send = { "Gives one to the agent now", takes = { id },
      run = listed(function(self, args, done)
        read()
        meet(self)
        local it = known(args.id)
        if not best then error("no agent works here. Start one, then send it", 0) end
        give(self, it, best, false, function(why)
          if why then done(nil, (why:gsub("^%l", string.upper))) else done {} end
        end)
        return self.later
      end) },
    work = { "Gives the agent one after the other, by itself, or no longer", takes = { { "on", "flag", "Or no longer" } },
      run = listed(function(self, args)
        meet(self)
        if args.on == false then
          for pane in pairs(working) do if not best or pane == best.pane then write(function() return { ["do"] = "work", pane = pane, on = false } end) end end
        else
          if not best then error("no agent works here. Start one, then it can take them", 0) end
          local here, there = isOpen(self)
          if not here and not there then error("that goes on only while the list is open, so that you see it: cx todo", 0) end
          write(function() return { ["do"] = "work", pane = best.pane, tool = best.tool, began = best.began, on = true } end)
        end
        look(self)
      end) },
    attach = { "Keeps files for what is written next", takes = { { "paths", "list", "Which ones", required = true, path = true }, { "move", "flag", "They are not needed where they are" } },
      run = listed(function(self, args, done)
        local draft, copy = self.state.draft, {}
        for _, p in ipairs(args.paths) do
          -- Those of the folder stay what they are, and so does what is large. A
          -- picture of the screen is often gone the next day.
          local f = not args.move and p:sub(1, #self.state.folder + 1) ~= self.state.folder .. "/" and not pcall(ui.files, p) and io.open(p, "rb")
          local size = f and f:seek("end") or 0
          if f then f:close() end
          if args.move or f and size < 50 * 1024 * 1024 then copy[#copy + 1] = p else draft[#draft + 1] = p end
        end
        if #copy == 0 then self:set { draft = draft, version = self.state.version + 1 } return {} end
        local folder = store.folder .. "/files"
        ui.folder(folder, function()
          local work = args.move and ui.move or ui.copy
          work(copy, folder, function(steps, problem)
            for _, s in ipairs(steps or {}) do draft[#draft + 1] = s.to end
            self:set { draft = draft, version = self.state.version + 1 }
            if problem then done(nil, problem) else done {} end
          end)
        end)
        return self.later
      end) },
    detach = { "Leaves files out of what is written next", takes = { { "paths", "list", "Which ones", required = true } },
      run = listed(function(self, args)
        local out, left = {}, {}
        for _, p in ipairs(args.paths) do out[p] = true end
        for _, p in ipairs(self.state.draft) do if not out[p] then left[#left + 1] = p end end
        self:set { draft = left, version = self.state.version + 1 }
      end) },
    review = { "Shows what changed while one was done", takes = { id }, gives = { { "pane", "text", "Where", required = true } },
      run = listed(function(self, args)
        local it = known(args.id)
        if not it.from or not it.to then error("what changed for it isn’t known", 0) end
        return { pane = show(self, "review", "go", { path = self.state.folder, since = it.from .. ".." .. it.to, objects = store.folder .. "/objects",
                                                      called = short(it.text:match("[^\n]*"), 60), agent = agents[it.pane] and it.pane or nil }) }
      end) },
  },
  view = function(self, args, done)
    if store or self.state.problem then return seen(self, args) end
    waiting[#waiting + 1] = function() done(seen(self, args)) end
    return self.later
  end,
}
