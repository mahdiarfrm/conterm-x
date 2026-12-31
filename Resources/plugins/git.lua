-- The state of a git repository: cx plugin run git [folder]
local ui = cx.ui
local top, branch, note = nil, "", nil
local list, diff
local cancel, busy, shown

-- Never takes the lock another git may want, and takes paths as they are.
--
-- A repository can name a program that git passes every file through, and a
-- place to fetch from what a partial clone lacks. Neither is started: a filter
-- that the repository's own config names is replaced by none, in the environment,
-- where a name with `=` in it stays in one piece. Those of the user's config
-- stay. A git too old to say whose a filter is gets none of them. Where that
-- can't be told at all, or git is too old to take config from the environment,
-- git isn't asked anything.
local own = [[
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
own || exit 1
exec git --no-optional-locks --literal-pathspecs -c core.quotepath=off -c core.fsmonitor=false "$@"
]]
-- Staging is the user's own act in the repository, and what git keeps of a file
-- has to be what its filter makes of it: there git runs as it is.
local function git(words, done, asItIs)
  local all = asItIs and { "git", "--no-optional-locks", "--literal-pathspecs", "-c", "core.quotepath=off" }
    or { "/bin/sh", "-c", own, "sh" }
  for _, w in ipairs(words) do all[#all + 1] = w end
  return ui.exec(all, { cwd = top }, done)
end

local function look(f)
  if cancel then cancel() end
  if not f then shown = nil return diff:show("") end
  local words = { "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty" }
  if f.staged then words[#words + 1] = "--cached" end
  if f.state == "?" then words[#words + 1] = "--no-index" end
  words[#words + 1] = "--"
  if f.state == "?" then words[#words + 1] = "/dev/null" end
  if f.old then words[#words + 1] = f.old end
  words[#words + 1] = f.path
  cancel = git(words, function(_, text)
    cancel = nil
    local key = f.path .. (f.staged and "+" or "-")
    if key == shown and text == diff.text then return end
    if key == shown then diff.text = text else diff:show(text) end
    shown = key
  end)
end

local function same(a, b) return a and b and a.path == b.path and a.staged == b.staged end

local function read(text)
  local groups = { { title = "Staged" }, { title = "Changed" }, { title = "Untracked" } }
  local fields = {}
  for f in text:gmatch("([^\0]+)") do fields[#fields + 1] = f end
  local i = 1
  while fields[i] do
    -- The first is "## main...origin/main [ahead 1]".
    local head = fields[i]:match("^## (.*)$")
    local x, y, path = fields[i]:match("^(.)(.) (.*)$")
    if head then branch = head
    elseif x then
      local old
      if x == "R" or x == "C" then i = i + 1 old = fields[i] end
      local function add(n, state, staged, from)
        groups[n][#groups[n] + 1] = { path = path, old = from, state = state, staged = staged }
      end
      if x == "?" then add(3, "?")
      else
        local conflict = x == "U" or y == "U" or x == y and (x == "A" or x == "D")
        if conflict then add(2, "U")
        else
          if x ~= " " then add(1, x, true, old) end
          if y ~= " " then add(2, y) end
        end
      end
    end
    i = i + 1
  end
  local was, at = list:current()
  local items, found = {}, nil
  for _, g in ipairs(groups) do
    if #g > 0 then
      items[#items + 1] = { title = g.title .. " (" .. #g .. ")" }
      for _, f in ipairs(g) do
        items[#items + 1] = f
        if same(f, was) then found = #items end
      end
    end
  end
  list.items = items
  -- A file that went to the other group leaves its place to the next.
  list.selected = list:near(found or at, 1)
  look((list:current()))
end

local function refresh()
  if busy then return end
  busy = true
  git({ "status", "--porcelain=v1", "-z", "--branch", "--ignore-submodules=dirty" }, function(status, text)
    busy = false
    if status == 0 then read(text) else note = text end
  end)
end

local function change(f)
  if not f then return end
  local words = f.staged and { "reset", "-q", "--" } or { "add", "--" }
  if f.old then words[#words + 1] = f.old end
  words[#words + 1] = f.path
  git(words, function(status, text)
    note = status ~= 0 and text or nil
    refresh()
  end, true)
end

local colors = { A = "green", M = "yellow", D = "red", R = "cyan", C = "cyan", U = "bright-red", ["?"] = "bright-black" }
list = ui.list {
  width = "40%",
  empty = "Nothing to commit",
  row = function(f)
    if f.title then return { f.title, bold = true } end
    return { " ", { f.state, fg = colors[f.state] }, " " .. (f.old and f.old .. " → " or "") .. f.path }
  end,
  heading = function(f) return f.title ~= nil end,
  select = look,
  open = change,
}
diff = ui.pager {
  row = function(l)
    local c = l:sub(1, 1)
    if l:sub(1, 2) == "@@" then return { l, fg = "cyan" } end
    if l:sub(1, 4) == "+++ " or l:sub(1, 4) == "--- " or l:sub(1, 5) == "diff " then return { l, bold = true } end
    return c == "+" and { l, fg = "green" } or c == "-" and { l, fg = "red" } or l
  end,
}

local status, out = cx.exec("git rev-parse --show-toplevel", { cwd = arg[1] or "." })
if status ~= 0 then io.stderr:write(out, "\n") os.exit(1) end
top = out
ui.resume(top)
refresh()
ui.every(2, refresh)

os.exit(ui.run {
  title = "Git",
  view = function()
    return ui.column {
      ui.text({ { top:match("[^/]*$"), bold = true }, "  ", { branch, dim = true } }, { height = 1 }),
      ui.rule(),
      ui.row { list, ui.rule(), diff, grow = 1 },
      ui.text(note and { note, fg = "red" } or { "enter stage or unstage  tab to the diff  r refresh  q quit", dim = true }, { height = 1 }),
    }
  end,
  key = function(k)
    if k == "q" then ui.quit()
    elseif k == "r" then note = nil refresh()
    elseif k == "s" or k == "space" and ui.focus() == list then change((list:current()))
    else return false end
    return true
  end,
})
