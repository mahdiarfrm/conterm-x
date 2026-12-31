-- What was changed in a git repository, file by file, and what you have to say
-- about it: comments on lines, sent to the agent that works there. It uses
-- nothing that isn't there for every block: see "Blocks" in PLUGINS.md.
local ui = cx.ui
-- How many files are listed; of one file how many bytes and lines are shown; and
-- how much is read of files that git doesn't know yet. How many commits are listed.
local most, bytes, lines, fresh, back_to = 400, 256 * 1024, 3000, 4 * 1024 * 1024, 30

local function name_of(path) return path:match("[^/]+$") or path end
-- Without who says so. What it is about can have a colon too.
local function reason(e) return (tostring(e):gsub("^cx[%w_.]*: ", ""):gsub("^%S+:%d+: ", "")) end
local function counted(n, one, many) return n == 1 and "1 " .. one or n .. " " .. (many or one .. "s") end
local function called(tool) return (tool == "generic" and "the agent" or tool:gsub("^%l", string.upper)) end

--- Text that any screen can show.
local function plain(s)
  if not utf8.len(s) then s = s:gsub("[\128-\255]", "?") end
  return (s:gsub("\r\n", "\n"):gsub("[\1-\8\11-\31\127]", ""))
end

--- Has the block of a type that is in the same tab do it, or opens one for it.
local function beside(self, kind, method, args)
  local all, session = {}, nil
  for _, b in ipairs(cx.block.list()) do
    if b.id == self.id then session = b.session end
    if b.type == kind and (kind ~= "nvim" or b.state.running) then all[b.id] = true end
  end
  local function has(t, id) return t and (t.pane == id or has(t.first, id) or has(t.second, id)) end
  for _, tab in ipairs(session and cx.layout(session) or {}) do
    if has(tab.tree, self.id) then
      for id in pairs(all) do if has(tab.tree, id) then cx.block.call(id, method, args) return id end end
    end
  end
  return cx.block.open(kind, args, { cwd = self.state.folder, beside = session and self.id or nil })
end

-- MARK: Asking git

-- Read only, and without the programs that a repository can name for watching and
-- showing files. An agent uses git all the time: its index is never locked.
--
-- A repository can name a program that git passes every file through, and a
-- place to fetch from what a partial clone lacks. Neither is started: a filter
-- that the repository's own config names is replaced by none, in the environment,
-- where a name with `=` in it stays in one piece. Those of the user's config
-- stay. A git too old to say whose a filter is gets none of them. Where that
-- can't be told at all, or git is too old to take config from the environment,
-- git isn't asked anything.
local git = [[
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
g() { own || return 1; git --no-optional-locks -c core.quotepath=off -c core.fsmonitor=false -c core.safecrlf=false "$@" 2>/dev/null; }
own
]]
local function ask(folder, script, args, done)
  return ui.exec({ "/bin/sh", "-c", git .. script, "sh", table.unpack(args) }, { cwd = folder }, done)
end

-- The commit to compare with is the one that the branch had grown from by then:
-- after going to another branch, what is different there is nobody's change.
local find = [[
b=
case "$1" in
  "") ;;
  -*) exit 2;;
  *) b=$(g rev-parse --verify --quiet "$1^{commit}") || exit 2;;
esac
[ -n "$b" ] || [ -z "$2" ] || b=$(g rev-parse --verify --quiet "HEAD@{$2}^{commit}")
[ -z "$b" ] || g merge-base "$b" HEAD
exit 0
]]

-- The two sides of what was changed at some other time. Not all of it has to be in
-- the repository.
local range = [[
[ -z "$3" ] || export GIT_ALTERNATE_OBJECT_DIRECTORIES="$3"
for x in "$1" "$2"; do case "$x" in -*) exit 2;; esac; g rev-parse --verify --quiet "$x^{tree}" || exit 2; done
]]

-- All of it at once, so that the names and the lines are of the same moment.
local changes = [[
[ -z "$3" ] || export GIT_ALTERNATE_OBJECT_DIRECTORIES="$3"
h=$(g rev-parse --verify --quiet HEAD); n=$(g symbolic-ref --short --quiet HEAD)
b=$1; [ -n "$b" ] || b=$h; [ -n "$b" ] || b=$(g hash-object -t tree /dev/null)
printf '%s\0%s\0' "$h" "$n"
[ -n "$2" ] || g ls-files --others --exclude-standard -z
printf '\0'
g diff --no-ext-diff --no-textconv --no-color --src-prefix=a/ --dst-prefix=b/ --ignore-submodules=dirty -M --raw -z -p "$b" ${2:+"$2"} --
]]

-- The last commits, each with its short name, what came before it, when, who and
-- what for. What the first of all is compared with is an empty folder.
local log = [[
case "$2" in -*) exit 2;; esac
e=$(g hash-object -t tree /dev/null)
g log --no-show-signature --no-color -n "$1" --format="%H%x00%h%x00%P%x00%ct%x00%an%x00%s%x00$e%x00" "$2" --
]]
-- One of them: all that was said of it, and how much of each file it changed.
local about = [[
g log --no-show-signature --no-color -1 --format=%B "$2" --; printf '\0'
g diff --no-ext-diff --no-textconv --ignore-submodules=dirty -M --numstat -z "$1" "$2" --
]]
local function commits_in(out)
  local all, at = {}, 1
  for id, short, parents, when, who, what, none in out:gmatch("%s*(%x+)%z(%x+)%z([%x ]*)%z(%d+)%z([^%z]*)%z([^%z]*)%z(%x+)%z") do
    all[at] = { id = id, short = short, from = parents:match("%x+") or none, when = tonumber(when), who = plain(who), what = plain(what) }
    at = at + 1
  end
  return all
end

--- A name as git writes it in the head of a patch when it has odd characters.
local function unquoted(s)
  local known = { a = "\a", b = "\b", t = "\t", n = "\n", v = "\v", f = "\f", r = "\r" }
  return (s:gsub("\\(%d%d%d)", function(o) return string.char(tonumber(o, 8)) end):gsub("\\(.)", function(c) return known[c] or c end))
end
local function is_of(head, path)
  if head:sub(-#path - 3) == " b/" .. path then return true end
  local quoted = head:match('"(b/[^"\\]*.-)"$')
  return quoted ~= nil and unquoted(quoted):sub(-#path - 2) == "b/" .. path
end

--- How many lines a patch adds and takes away.
local function count(hunks)
  local added, removed = 0, 0
  for sign in ("\n" .. hunks):gmatch("\n([+-])") do
    if sign == "+" then added = added + 1 else removed = removed + 1 end
  end
  return added, removed
end

--- What git said, as a list of files: path, from, status, added, removed, and
--- hunks, or why there are none.
local function read(root, out, cut)
  local function word(at)
    local e = out:find("\0", at, true)
    if e then return out:sub(at, e - 1), e + 1 end
  end
  local head, at = word(1)
  local branch, new, all = "", {}, {}
  if not at then return nil end
  branch, at = word(at)
  while at do
    local path
    path, at = word(at)
    if not path or path == "" then break end
    new[#new + 1] = path
  end
  if not at then return nil end
  while out:sub(at, at) == ":" do
    local meta, path, from
    meta, at = word(at)
    path, at = word(at)
    if not at then break end
    local status = meta:match("(%a)%d*$")
    if status == "R" or status == "C" then
      from = path
      path, at = word(at)
      if not at then break end
    end
    -- One in conflict is there more than once.
    local before = all[#all]
    if before and before.path == path then
      if status == "U" then before.status = status end
    else all[#all + 1] = { path = path, from = from, status = status, added = 0, removed = 0, hunks = "" } end
  end
  -- The patches come in the same order. A file that became a link has two.
  local i, from = 1, at and out:find("diff --git ", at, true)
  while from do
    local to = out:find("\ndiff --git ", from, true)
    local patch = out:sub(from, to or #out)
    local first = patch:match("^[^\n]*")
    local here = i
    while all[here] and not is_of(first, all[here].path) do here = here + 1 end
    local f = all[here]
    if f then
      i = here
      local begin = patch:find("\n@@ ", 1, true)
      if begin then
        f.hunks = f.hunks .. patch:sub(begin + 1)
        f.isCut = cut and not to or nil
      elseif patch:find("\nBinary files ", 1, true) then f.isBinary = true end
    end
    from = to and to + 1
  end
  for _, f in ipairs(all) do f.added, f.removed = count(f.hunks) end
  -- Those that git doesn't know yet have no patch: all of it is new. A link isn't
  -- followed, for it can lead anywhere; one that ends in a slash is a repository
  -- of its own.
  local left, folders = fresh, {}
  local function kind_of(path)
    local folder = path:match("^(.+)/[^/]*$") or ""
    if not folders[folder] then
      local all = {}
      folders[folder] = all
      local ok, there = pcall(ui.files, root .. "/" .. folder)
      for _, f in ipairs(ok and there or {}) do
        all[f.name] = f.link and "link" or f.kind
        -- On a Mac git writes an accent and its letter as one, and the disk may
        -- have them as two. Where that leaves a doubt, the file isn't read.
        if all[f.name] ~= "file" and f.kind ~= "folder" and f.name:find("[\128-\255]") then all[""] = "other" end
      end
    end
    return folders[folder][name_of(path)] or folders[folder][""] or "file"
  end
  for _, path in ipairs(new) do
    local f = { path = path, status = "A", added = 0, removed = 0, hunks = "", isNew = true }
    if path:sub(-1) ~= "/" then all[#all + 1] = f end
    local kind = path:sub(-1) ~= "/" and #all <= most and kind_of(path)
    f.isLink = kind == "link" or nil
    local file = kind == "file" and io.open(root .. "/" .. path, "rb")
    if file then
      local s = left > 0 and file:read(math.min(left, bytes) + 1) or ""
      file:close()
      left = left - #s
      if s:find("\0", 1, true) then f.isBinary = true
      elseif s ~= "" then
        if #s > bytes or left <= 0 then f.isCut = true s = s:match("^(.*\n)") or s end
        local n = select(2, s:gsub("\n", "")) + (s:sub(-1) == "\n" and 0 or 1)
        f.added = n
        -- To the letter as git will write it: seen is seen, also once it is committed.
        local isWhole = s:sub(-1) == "\n"
        f.hunks = "@@ -0,0 +1" .. (n == 1 and "" or "," .. n) .. " @@\n+" .. (isWhole and s:sub(1, -2) or s):gsub("\n", "\n+") .. "\n"
          .. (isWhole and "" or "\\ No newline at end of file\n")
      end
    end
  end
  -- With more than are listed, those that were there before come first: the many
  -- are most often made by a program.
  local isMuch = #all > most
  table.sort(all, function(a, b)
    if isMuch and a.isNew ~= b.isNew then return b.isNew == true end
    return a.path < b.path
  end)
  return { head = head, branch = branch, files = all, isCut = cut }
end

--- The lines of a patch, each with its sign, its number before and after, and
--- its text.
local function lines_of(hunks)
  local out, old, new, a, b = {}, 0, 0, 0, 0
  for l in hunks:gmatch("([^\n]*)\n") do
    if a > 0 or b > 0 then
      local sign = l:sub(1, 1)
      if sign == "+" then out[#out + 1] = { sign, nil, new, l:sub(2) } new, b = new + 1, b - 1
      elseif sign == "-" then out[#out + 1] = { sign, old, nil, l:sub(2) } old, a = old + 1, a - 1
      elseif sign ~= "\\" then out[#out + 1] = { " ", old, new, l:sub(2) } old, new, a, b = old + 1, new + 1, a - 1, b - 1 end
    else
      local o, on, n, nn = l:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")
      if o then
        old, new, a, b = tonumber(o), tonumber(n), tonumber(on) or 1, tonumber(nn) or 1
        if a == 0 then old = old + 1 end
        if b == 0 then new = new + 1 end
      end
    end
  end
  return out
end

--- Tells one text from another. It is kept with the block, which the text isn't.
local function print_of(s)
  local h = 5381
  for i = 1, #s, 64 do
    for _, b in ipairs { s:byte(i, i + 63) } do h = (h * 33 + b) & 0xffffffff end
  end
  return ("%x-%x"):format(#s, h)
end

-- MARK: What was committed before

-- The last commits, and which one was the last then; and of those that were
-- looked at what they did, by id.
local past, past_of, told = {}, nil, {}
local mark = "commit "
local function past_one(id) for _, c in ipairs(past) do if mark .. c.id == id then return c end end end
local function look_back(self, now)
  if now == past_of then return end
  past_of = now
  if now == "" then past, told = {}, {} return end
  ask(self.state.folder, log, { tostring(back_to), now }, function(status, out)
    if past_of ~= now then return end
    past = status == 0 and commits_in(out) or {}
    self:set { version = self.state.version + 1 }
  end)
end
--- The day, or of today the time.
local function when(t)
  if os.date("%Y%j", t) == os.date("%Y%j") then return os.date("%H:%M", t) end
  return (os.date(os.date("%Y", t) == os.date("%Y") and "%d %b" or "%d %b %Y", t):gsub("^0", ""))
end
local function open_commit(c) return { method = "commit", args = { commit = c.id } } end

--- What there is to see of a commit: what was said of it, and its files.
local function of_commit(self, c)
  local out = { title = c.what, icon = "branch", detail = c.who .. " · " .. os.date("%d %b %Y %H:%M", c.when):gsub("^0", "") .. " · " .. c.short,
                actions = { { title = "Show Its Changes", icon = "changes", call = open_commit(c) } } }
  local t = told[c.id]
  if not t then
    told[c.id] = {}
    ask(self.state.folder, about, { c.from, c.id }, function(status, said)
      local words, rest = said:match("^([^%z]*)%z(.*)$")
      if status ~= 0 or not words then told[c.id] = { note = "git gave no answer" }
      else
        local files, at = {}, 1
        while true do
          local added, removed, path, e = rest:match("^(%S+)\t(%S+)\t([^%z]*)%z()", at)
          if not added then break end
          -- A new name comes after the old one, and both on their own.
          if path == "" then path, e = rest:match("^[^%z]*%z([^%z]*)%z()", e) end
          if not path then break end
          files[#files + 1] = { path = plain(path), is = added == "-" and "binary" or "+" .. added .. " −" .. removed }
          at = e
        end
        told[c.id] = { words = plain(words):match("^%s*(.-)%s*$"), files = files }
      end
      self:set { version = self.state.version + 1 }
    end)
  elseif t.files then
    local rows = {}
    for i, f in ipairs(t.files) do if i <= 100 then rows[i] = { id = f.path, title = f.path, detail = f.is } end end
    out.detail = counted(#t.files, "file") .. " · " .. out.detail
    out.parts = {}
    -- The first line of it is the title.
    local more = t.words:match("^[^\n]*\n%s*(.+)$")
    if more then out.parts[1] = { kind = "text", text = more } end
    if #rows > 0 then out.parts[#out.parts + 1] = { kind = "rows", rows = rows } end
    if #out.parts == 0 then out.parts, out.note = nil, "It changed no file" end
  else out.note = t.note or "Reading the commit" end
  return out
end

-- MARK: What there is

-- The files with their patches, by path; what the state has is only the list.
local files, last, head, prints = nil, nil, "", {}

-- Whether the user has a Neovim here, so that opening a file means to edit it: nil
-- until the shell has said so, which may take it a moment.
local has_editor
local function look_for_editor(self)
  ui.exec({ os.getenv("SHELL") or "/bin/sh", "-lc", "command -v nvim" }, {}, function(status)
    local was = has_editor
    has_editor = status == 0
    if has_editor ~= was and files then self:set { version = self.state.version + 1 } end
  end)
end
local function print_now(f)
  local p = prints[f.path]
  if not p or p.of ~= f.hunks then p = { of = f.hunks, is = f.status .. print_of(f.hunks) } prints[f.path] = p end
  return p.is
end
local function is_seen(self, f) return self.state.seen[f.path] ~= nil and self.state.seen[f.path] == print_now(f) end

--- The lines of a file as it is now, or as far as anyone would look.
local function whole(self, path)
  local out, file = {}, io.open(self.state.folder .. "/" .. path, "rb")
  if not file then return out end
  local s = file:read(fresh) or ""
  file:close()
  for l in (s .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = l end
  return out
end
--- A line to tell others from: as it is shown, and not longer than is kept.
local function code_of(l)
  l = plain(l)
  local e = #l > 400 and utf8.offset(l, 0, 401)
  return e and l:sub(1, e - 1) or l
end

--- Where the line that a comment is about is now. An agent that was told of it
--- has most likely changed it.
local function follow(self)
  local all, changed, patches, texts = self.state.comments, false, {}, {}
  for _, c in ipairs(all) do
    local best
    local function try(n, l)
      if math.abs(n - c.line) <= 200 and (not best or math.abs(n - c.line) < math.abs(best - c.line)) and code_of(l) == c.code then best = n end
    end
    if c.was then
      patches[c.path] = patches[c.path] or lines_of(files[c.path] and files[c.path].hunks or "")
      for _, l in ipairs(patches[c.path]) do if l[1] == "-" then try(l[2], l[4]) end end
    else
      texts[c.path] = texts[c.path] or whole(self, c.path)
      for n = math.max(1, c.line - 200), math.min(#texts[c.path], c.line + 200) do try(n, texts[c.path][n]) end
    end
    local gone = not best or nil
    if best and best ~= c.line or gone ~= c.gone then c.line, c.gone, changed = best or c.line, gone, true end
  end
  if changed then self:set { comments = all } end
end

--- The agent to tell: the one it was opened for, or else one that works in this
--- repository; rather in the same tab, and rather the one that was active last.
local function agent(self)
  local ok, all = pcall(cx.agents, { folder = self.state.folder, near = self.id, meant = self.state.meant })
  if not ok then return self.state.agent end
  local best = all[1]
  if not best then return end
  return { pane = best.pane, tool = best.tool, phase = best.phase, title = #all > 1 and best.title or nil }, best.began
end
local function same(a, b)
  for _, k in ipairs { "pane", "tool", "phase", "title" } do if (a or {})[k] ~= (b or {})[k] then return false end end
  return true
end

local busy, again, looked, took, news, waiting = false, false, 0, 0, 0, {}
--- Reads it all again, and tells of it if anything is different.
local function look(self)
  if busy then again = true return end
  busy, looked = true, os.time()
  local base, to = self.state.commits and self.state.base or "", self.state.to or ""
  ask(self.state.folder, changes, { base, to, self.state.objects or "" }, function(status, out, cut)
    busy, took = false, os.time() - looked
    if again then again = false return look(self) end
    local got = status == 0 or cut
    -- That commit may be gone, as after a rebase and some months.
    if not got and base ~= "" then self:clear("to", "objects") self:set { base = "", since = "", commits = false } return look(self) end
    local now = got and read(self.state.folder, out, cut) or nil
    -- Files that git doesn't know yet are not in what it says.
    local all = {}
    for i, f in ipairs(now and now.files or {}) do all[i] = f.path .. "\0" .. f.status .. f.hunks end
    local whole = now and base .. "\0" .. now.head .. now.branch .. table.concat(all, "\0") or "\0"
    if whole ~= last then
      last, news, head = whole, os.time(), now and now.head or ""
      files = {}
      local list, added, removed = {}, 0, 0
      for i, f in ipairs(now and now.files or {}) do
        files[f.path] = f
        added, removed = added + f.added, removed + f.removed
        if i <= most then list[i] = { path = f.path, from = f.from, status = f.status, added = f.added, removed = f.removed } end
      end
      self:set { files = list, count = now and #now.files or 0, added = added, removed = removed, branch = now and now.branch or "",
                 ahead = now ~= nil and to == "" and self.state.base ~= "" and now.head ~= self.state.base, version = self.state.version + 1 }
      if now then self:clear("problem") else self:set { problem = "git gave no answer in " .. self.state.folder } end
      follow(self)
    end
    if now and to == "" then look_back(self, now.head) end
    -- One of them may look again, and wait for that.
    local done = waiting
    waiting = {}
    for _, f in ipairs(done) do f() end
  end)
end

local function tick(self)
  local who = agent(self)
  if not same(who, self.state.agent) then
    -- When it is done, what it did is wanted at once.
    if who then self:set { agent = who } else self:clear("agent") end
    return look(self)
  end
  -- An open pane that nobody works in shouldn't keep the machine busy.
  -- What was changed then stays what it was.
  if self.state.to then return end
  local isBusy = who and who.phase == "working" or os.time() - news < 60
  if os.time() - looked >= math.max(isBusy and 2 or 8, took * 10) then look(self) end
end

--- From a commit back to what is there now, compared as it was before.
local function leave(self, done)
  local was = self.state.was
  self:clear("to", "objects", "was")
  self:set { base = was.base, since = was.since, commits = was.commits, selected = {} }
  last = nil
  waiting[#waiting + 1] = function() done() end
  look(self)
end

--- Goes to the repository that a folder is in. `args`: what the block was opened
--- with, or is told to go to.
local function go(self, folder, args, done)
  local since, meant = args.since, args.agent
  local from, to
  if since then from, to = since:match("^(.-)%.%.%.?(.+)$") end
  if folder == "~" or folder:sub(1, 2) == "~/" then folder = (os.getenv("HOME") or "") .. folder:sub(2) end
  ask(folder, "LC_ALL=C git rev-parse --show-toplevel", {}, function(status, out)
    local root = out:match("^(.+)\n$")
    if status == 127 then return done("there is no git on this machine") end
    if status ~= 0 or not root then
      -- Git has other reasons too, such as a folder that is somebody else's.
      local why = out:match("fatal: ([^\n]+)")
      return done(why and not why:find("^not a git repository") and "git: " .. why or folder .. " is in no git repository")
    end
    local who, began = agent { id = self.id, state = { folder = root, meant = meant } }
    -- Asked for again, it goes on from where it is: from what was reviewed.
    if root == self.state.folder and files and not since and (not meant or meant == self.state.meant) then
      if self.state.was then return leave(self, done) end
      waiting[#waiting + 1] = function() done() end
      return look(self)
    end
    began = (since or "") == "" and began and os.date("!%Y-%m-%d %H:%M:%S +0000", math.floor(began))
    ask(root, to and range or find, to and { from == "" and "HEAD" or from, to, args.objects or "" } or { since or "", began or "" }, function(status, out)
      if status ~= 0 then
        return done(args.objects and "git has thrown away what changed then" or "there is no commit or branch “" .. since .. "”")
      end
      local base, other = out:match("^(%x*)\n?(%x*)")
      if root ~= self.state.folder then self:set { comments = {}, seen = {}, selected = {} } end
      self:set { folder = root, base = base, commits = base ~= "", since = args.called or since ~= "" and since or base ~= "" and "agent" or "" }
      if to then self:set { to = other, objects = args.objects or "", selected = {} } else self:clear("to", "objects") end
      if to and args.was then self:set { was = args.was } else self:clear("was") end
      if meant then self:set { meant = meant } end
      if who then self:set { agent = who } else self:clear("agent") end
      last = nil
      waiting[#waiting + 1] = function()
        -- There is always one to look at.
        local first = self.state.files[1]
        if first and #(self.state.selected or {}) == 0 then self:set { selected = { first.path } } end
        done()
      end
      look(self)
    end)
  end)
end

-- MARK: Comments

local function said(c)
  local where = c.path .. (c.was and ", line %d as it was before" or ", line %d"):format(c.line)
  return where .. (c.gone and " (it has changed since)" or "") .. "\n" .. (c.code:match("%S") and "> " .. c.code .. "\n" or "") .. c.text
end
local function message(all)
  local out = { "I have looked at your changes. " .. (#all == 1 and "One comment:" or #all .. " comments:") }
  for i, c in ipairs(all) do out[#out + 1] = (#all > 1 and i .. ". " or "") .. said(c) end
  return table.concat(out, "\n\n")
end
local function unsent(self)
  local out = {}
  for _, c in ipairs(self.state.comments) do if not c.sent then out[#out + 1] = c end end
  return out
end
local function comment(self, id)
  local all = self.state.comments
  for i, c in ipairs(all) do if c.id == id then return all, i end end
  error("there is no comment " .. id, 0)
end
local function known(self, path)
  if path:sub(1, 1) == "/" and path:sub(1, #self.state.folder + 1) == self.state.folder .. "/" then path = path:sub(#self.state.folder + 2) end
  return path
end
local function changed(self, path)
  path = known(self, path)
  local f = (files or {})[path]
  if not f then error("nothing has changed in " .. path, 0) end
  return f
end

local gone = { D = true }
local words = { A = "new file", D = "deleted", R = "renamed", C = "copied", T = "another kind of file", U = "in conflict" }
local icons = { A = "add", D = "remove", R = "link", U = "warning" }
local function sums(f)
  if f.isBinary then return "binary" end
  return "+" .. f.added .. (f.isCut and "…" or "") .. " −" .. f.removed
end
--- The line that the first change of a file is at.
local function first(f)
  local at
  for _, l in ipairs(lines_of(f.hunks)) do
    -- What was removed has no number any more, and what came instead has the next.
    if l[1] == "+" then return l[3] elseif l[1] == "-" then return (at or 0) + 1 end
    at = l[3] or at
  end
  return 1
end

--- What there is to see of one file.
local function closer(self, path)
  if not files then return { title = name_of(path), note = "Reading the changes" } end
  local f = files[path]
  if not f then return { title = name_of(path), note = "Nothing is changed in it any more" } end
  local seen = is_seen(self, f)
  local out = { title = path, icon = icons[f.status] or "file", detail = sums(f) .. (words[f.status] and " · " .. words[f.status] or ""), actions = {} }
  if not self.state.to then
    out.actions[1] = { title = "Seen", icon = "check", on = seen, key = "cmd+enter", call = { method = "seen", args = { paths = { path }, on = not seen } } }
  end
  if f.from then out.detail = out.detail .. " from " .. f.from end
  if not gone[f.status] then
    if not f.isBinary then out.actions[#out.actions + 1] = { title = "Open in Neovim", icon = "edit", key = "cmd+e", call = { method = "edit", args = { path = path } } } end
    local ext = (path:match("%.([^./]+)$") or ""):lower()
    if f.isBinary and ("png jpg jpeg gif heic webp tiff icns bmp"):find(ext, 1, true) and ext ~= "" then
      out.parts = { { kind = "image", file = self.state.folder .. "/" .. path, version = tostring(self.state.version), height = 2000, about = "The picture " .. name_of(path) } }
      return out
    end
  end
  if f.isBinary and not gone[f.status] then
    out.parts = { { kind = "file", file = self.state.folder .. "/" .. path, version = tostring(self.state.version), about = name_of(path) } }
    out.note = "This is no text"
    return out
  end
  if f.hunks == "" then
    out.note = f.isBinary and "This is no text" or f.isLink and "A link" or f.status == "A" and "Empty file" or f.status == "D" and "It was empty" or "Its lines are the same"
    return out
  end
  local text, n, at = f.hunks, 0, 0
  if #text > bytes then text = text:sub(1, bytes):match("^(.*\n)") or "" end
  while n < lines do
    at = text:find("\n", at + 1, true)
    if not at then break end
    n = n + 1
  end
  if at then text = text:sub(1, at) end
  if f.isCut or #text < #f.hunks then out.detail = out.detail .. " · the first " .. n .. " lines" end
  local notes = {}
  for _, c in ipairs(self.state.comments) do
    if c.path == path then
      notes[#notes + 1] = { id = c.id, line = not c.gone and c.line or nil, was = c.was, text = c.text,
        detail = c.gone and (c.sent and "Changed since" or "The line has changed: " .. c.code:match("^%s*(.-)%s*$")) or c.sent and (c.copied and "Copied" or "Sent") or nil,
        actions = {
          { title = "Edit", icon = "edit", into = "text", call = { method = "change", args = { id = c.id, text = c.text } } },
          { title = "Remove", icon = "remove", call = { method = "remove", args = { id = c.id } } },
        } }
    end
  end
  out.parts = { { kind = "changes", text = plain(text), notes = notes, call = { method = "comment", args = { path = path } }, into = "text", at = "line", was = "was" } }
  -- For a screen that knows no changes.
  out.note = "Update Conterm X here to see the changes"
  return out
end

local where = { "path", "text", "The file, from the folder of the repository", required = true }
return {
  api = 6,
  about = "What was changed in a git repository, and comments on it for the agent that works there.",
  takes = {
    { "path", "text", "A folder of the repository; where it is opened unless given", path = true },
    { "since", "text", "A commit or a branch to compare with; the one there was when the agent began unless given. With two, as main..feature, what is different between them" },
    { "agent", "text", "The pane of the agent that gets the comments; one that works in the repository unless given" },
    { "called", "text", "What to call the changes, when they are between two" },
    { "objects", "text", "A folder with objects of git that the repository doesn’t have", path = true },
  },
  again = "go",
  state = {
    { "folder", "text", "The folder of the repository", required = true },
    { "branch", "text", "The branch, empty when there is none" },
    { "base", "text", "The commit to compare with, empty for the last one", required = true },
    { "since", "text", "What that is: agent, a commit or a branch as it was given, or empty after a review", required = true },
    { "to", "text", "What is compared with it, when that isn’t what is there now" },
    { "objects", "text", "Where git finds more objects" },
    { "was", "object", "What was shown before a commit was opened, to go back to" },
    { "commits", "flag", "Whether what is committed since then is shown too", required = true },
    { "ahead", "flag", "Whether anything is" },
    { "files", "list", "Each with path, status as git has it, added, removed, and from, its name before", required = true },
    { "count", "integer", "How many there are, of which the first 400 are listed", required = true },
    { "added", "integer", "How many lines are new", required = true },
    { "removed", "integer", "How many lines are gone", required = true },
    { "selected", "list", "The paths of what is selected, and the rows of commits" },
    { "seen", "object", "What of the files was seen, by path", required = true },
    { "comments", "list", "Each with id, path, line, was, code, text, and if so sent and gone, when the line has changed", required = true },
    { "agent", "object", "Who gets the comments: pane, tool, phase" },
    { "meant", "text", "The pane it was opened for" },
    { "problem", "text", "Why there is nothing to see" },
    { "version", "integer", "Another when anything has changed", required = true },
  },
  events = {
    reviewed = { "All of it was marked as seen", gives = { { "folder", "text", "The repository", required = true } } },
    sent = { "Comments were sent", gives = { { "count", "integer", "How many", required = true }, { "text", "text", "All of them, as they were sent", required = true } } },
  },
  open = function(self, args, back)
    look_for_editor(self)
    if not back then
      self:set { folder = args.path or self.folder, base = "", since = "", commits = false, files = {}, count = 0, added = 0, removed = 0, selected = {},
                 seen = {}, comments = {}, version = 0 }
      go(self, args.path or self.folder, args, function(why) if why then self:set { problem = why } end end)
    else look(self) end
    ui.every(2, function() if files then tick(self) end end)
  end,
  methods = {
    go = { "Shows the changes of another repository, or since another commit",
      takes = { { "path", "text", "A folder of it; without one it stays", path = true }, { "since", "text", "A commit or a branch to compare with, or two; empty for the one there was when the agent began" },
                { "agent", "text", "The pane of the agent that gets the comments" }, { "called", "text", "What to call the changes, when they are between two" },
                { "objects", "text", "A folder with objects of git that the repository doesn’t have", path = true } },
      gives = { { "folder", "text", "The repository it shows now", required = true } },
      run = function(self, args, done)
        go(self, args.path or self.state.folder, args, function(why)
          if why then done(nil, why) else done { folder = self.state.folder } end
        end)
        return self.later
      end },
    commits = { "Shows what is committed too, or only what isn't", takes = { { "on", "flag", "Whether to show it", required = true } },
      run = function(self, args) self:set { commits = args.on } look(self) end },
    history = { "The last commits, the newest first", effect = "look",
      gives = { { "commits", "list", "Each with id, short, its short name, what, who and when, in seconds since 1970", required = true } },
      run = function()
        local out = {}
        for i, c in ipairs(past) do out[i] = { id = c.id, short = c.short, what = c.what, who = c.who, when = c.when } end
        return { commits = out }
      end },
    commit = { "Shows what a commit changed, until `back`", takes = { { "commit", "text", "Its name, or another way to say it to git, as HEAD~2", required = true } },
      run = function(self, args, done)
        ask(self.state.folder, log, { "1", args.commit }, function(status, out)
          local c, s = status == 0 and commits_in(out)[1], self.state
          if not c then return done(nil, "there is no commit “" .. args.commit .. "”") end
          local was = s.was or not s.to and { base = s.base, since = s.since, commits = s.commits } or nil
          if was then was.commit = c.id end
          go(self, s.folder, { since = c.from .. ".." .. c.id, called = c.short .. " " .. c.what, was = was }, function(why)
            if why then done(nil, why) else done {} end
          end)
        end)
        return self.later
      end },
    back = { "Goes back from a commit to what is there now", gives = { { "row", "text", "The commit" } },
      run = function(self, _, done)
        local was = self.state.was
        if not was then error("this is what is there now", 0) end
        leave(self, function() done { row = mark .. was.commit } end)
        return self.later
      end },
    list = { "What has changed", effect = "look", gives = { { "files", "list", "Each with path, status, added and removed", required = true } },
      run = function(self) return { files = self.state.files } end },
    changes = { "The changes of a file, as git diff writes them", effect = "look", takes = { where }, gives = { { "text", "text", "They", required = true } },
      run = function(self, args) return { text = plain(changed(self, args.path).hunks) } end },
    select = { "Selects files, as a click does", takes = { { "paths", "list", "Which ones", required = true } }, gives = { { "row", "text", "The first of them" } },
      run = function(self, args)
        local out = {}
        for i, p in ipairs(args.paths) do
          local isListed = past_one(p) ~= nil
          out[i] = isListed and p or changed(self, p).path
          for _, f in ipairs(self.state.files) do isListed = isListed or f.path == out[i] end
          if not isListed then error(out[i] .. " isn't among the first " .. most, 0) end
        end
        self:set { selected = out }
        return { row = out[1] }
      end },
    seen = { "Marks files as seen, until they change again",
      takes = { { "paths", "list", "Which ones", required = true }, { "on", "flag", "Or no longer" } },
      gives = { { "row", "text", "The next one that wasn't seen" } },
      run = function(self, args)
        local seen, at = self.state.seen, nil
        for _, p in ipairs(args.paths) do
          local f = changed(self, p)
          seen[f.path] = args.on ~= false and print_now(f) or nil
          at = f.path
        end
        for p in pairs(seen) do if not files[p] then seen[p] = nil end end
        self:set { seen = seen, version = self.state.version + 1 }
        if args.on == false or not at then return {} end
        -- After this one, and then from the beginning.
        local before, after, isPast
        for _, f in ipairs(self.state.files) do
          if f.path == at then isPast = true
          elseif not is_seen(self, files[f.path]) then
            if isPast then after = after or f.path else before = before or f.path end
          end
        end
        return { row = after or before }
      end },
    comment = { "Says something about a line",
      takes = { where, { "line", "integer", "Its number", required = true }, { "text", "text", "What", required = true },
                { "was", "flag", "It is a line that was there before, by its number then" } },
      gives = { { "id", "text", "The comment", required = true } },
      run = function(self, args)
        local text = plain(args.text):match("^%s*(.-)%s*$")
        if text == "" then error("say something", 0) end
        local path, code = known(self, args.path), nil
        if path:sub(1, 1) == "/" or ("/" .. path .. "/"):find("/../", 1, true) then error(path .. " is not in the repository", 0) end
        for _, l in ipairs((files or {})[path] and lines_of(files[path].hunks) or {}) do
          if args.was and l[1] == "-" and l[2] == args.line or not args.was and l[1] ~= "-" and l[3] == args.line then code = l[4] break end
        end
        -- One that nobody has touched isn't among the changes.
        code = code or not args.was and whole(self, path)[args.line] or nil
        if not code then error(path .. " has no line " .. args.line, 0) end
        local all, highest = self.state.comments, 0
        for _, c in ipairs(all) do highest = math.max(highest, tonumber(c.id) or 0) end
        local id = tostring(highest + 1)
        all[#all + 1] = { id = id, path = path, line = args.line, was = args.was or nil, code = code_of(code), text = text }
        self:set { comments = all, version = self.state.version + 1 }
        return { id = id }
      end },
    change = { "Says something else in a comment. One that was sent is new again",
      takes = { { "id", "text", "Which one", required = true }, { "text", "text", "What", required = true } },
      run = function(self, args)
        local all, i = comment(self, args.id)
        local text = plain(args.text):match("^%s*(.-)%s*$")
        if text == "" then table.remove(all, i) else all[i].text, all[i].sent, all[i].copied = text, nil, nil end
        self:set { comments = all, version = self.state.version + 1 }
      end },
    remove = { "Takes a comment away", takes = { { "id", "text", "Which one", required = true } },
      run = function(self, args)
        local all, i = comment(self, args.id)
        table.remove(all, i)
        self:set { comments = all, version = self.state.version + 1 }
      end },
    comments = { "What was said, as text", effect = "look", takes = { { "all", "flag", "Also what was sent already" } },
      gives = { { "text", "text", "All of it", required = true } },
      run = function(self, args)
        local all = args.all and self.state.comments or unsent(self)
        return { text = #all > 0 and message(all) or "" }
      end },
    send = { "Sends the comments to the agent, as one message", takes = { { "to", "text", "The pane of another agent" } },
      gives = { { "count", "integer", "How many it were", required = true } },
      run = function(self, args)
        local new = unsent(self)
        if #new == 0 then error("there are no new comments", 0) end
        local who = args.to or (agent(self) or {}).pane
        if not who then error("no agent works in this repository. Start one here, then send them", 0) end
        local text = message(new)
        local ok, why = pcall(cx.block.call, who, "say", { text = text })
        if not ok then error((reason(why):gsub("^%l", string.upper)), 0) end
        local sent, all = {}, self.state.comments
        for _, c in ipairs(new) do sent[c.id] = true end
        for _, c in ipairs(all) do if sent[c.id] then c.sent = true end end
        self:set { comments = all, version = self.state.version + 1 }
        self:tell("sent", { count = #new, text = text })
        return { count = #new }
      end },
    copy = { "Gives the comments to the clipboard, for an agent that can't be reached from here", gives = {
        { "copy", "text", "What the clipboard gets", required = true }, { "count", "integer", "How many they are", required = true } },
      run = function(self)
        local all, text, n = self.state.comments, message(unsent(self)), 0
        for _, c in ipairs(all) do if not c.sent then c.sent, c.copied, n = true, true, n + 1 end end
        if n == 0 then error("there are no new comments", 0) end
        self:set { comments = all, version = self.state.version + 1 }
        return { copy = text, count = n }
      end },
    clear = { "Takes away the comments that were sent", run = function(self)
      self:set { comments = unsent(self), version = self.state.version + 1 }
    end },
    reviewed = { "Marks all of it as seen, and shows what is new from now on, committed or not", run = function(self, _, done)
      local shown = {}
      for path, f in pairs(files or {}) do shown[path] = print_now(f) end
      -- What came since the last look was on no screen: it stays, and so does the
      -- commit to compare with, which would hide it.
      waiting[#waiting + 1] = function()
        local seen, isAll = {}, self.state.commits or not self.state.ahead
        for path, f in pairs(files) do
          if shown[path] == print_now(f) then seen[path] = shown[path] else isAll = false end
        end
        self:set { seen = seen, version = self.state.version + 1 }
        if not isAll then return done {} end
        self:set { base = head, since = "", commits = head ~= "" }
        waiting[#waiting + 1] = function()
          -- Without what is committed, the changes of a file are others.
          for path, f in pairs(files) do if seen[path] then seen[path] = print_now(f) end end
          self:set { seen = seen, version = self.state.version + 1 }
          self:tell("reviewed", { folder = self.state.folder })
          done {}
        end
        look(self)
      end
      look(self)
      return self.later
    end },
    edit = { "Opens a file in Neovim, at the first change", takes = { where, { "line", "integer", "Or at this line" } },
      gives = { { "pane", "text", "Neovim's pane", required = true } },
      run = function(self, args)
        local f = changed(self, args.path)
        if gone[f.status] then error(f.path .. " is deleted", 0) end
        return { pane = beside(self, "nvim", "open", { file = self.state.folder .. "/" .. f.path, line = args.line or first(f) }) }
      end },
    show = { "Shows a file in the file manager, where it is without the changes", takes = { where },
      gives = { { "pane", "text", "The pane of the files", required = true } },
      run = function(self, args)
        local f = changed(self, args.path)
        if gone[f.status] then error(f.path .. " is deleted", 0) end
        return { pane = beside(self, "files", "go", { path = self.state.folder .. "/" .. f.path }) }
      end },
  },
  view = function(self, args)
    if args.of then
      local c = past_one(args.of)
      return c and of_commit(self, c) or closer(self, args.of)
    end
    local s, new = self.state, #unsent(self)
    local rows, said_of, left, called_so = {}, {}, 0, {}
    for _, f in ipairs(s.files) do called_so[name_of(f.path)] = (called_so[name_of(f.path)] or 0) + 1 end
    for _, c in ipairs(s.comments) do if not c.sent then said_of[c.path] = true end end
    for i, f in ipairs(s.files) do
      local whole = files and files[f.path]
      local seen = whole and is_seen(self, whole) or false
      if not seen then left = left + 1 end
      -- The folder only where it takes that to tell them apart.
      local name = name_of(f.path)
      local r = { id = f.path, title = called_so[name] > 1 and f.path:match("[^/]+/[^/]+$") or name, icon = said_of[f.path] and "message" or seen and "check" or icons[f.status] or "edit", view = true,
        detail = whole and sums(whole) or sums(f),
        actions = {} }
      if not s.to then
        r.actions[1] = { title = seen and "Not Seen" or "Seen", icon = "check", key = "cmd+enter", many = "paths",
                         call = { method = "seen", args = { paths = { f.path }, on = not seen } } }
      end
      if not gone[f.status] then
        r.file = s.folder .. "/" .. f.path
        if not (whole and whole.isBinary) then
          local call = { method = "edit", args = { path = f.path } }
          r.instead = has_editor == false and { method = "show", args = { path = f.path } } or call
          r.actions[#r.actions + 1] = { title = "Open in Neovim", icon = "edit", key = "cmd+e", call = call }
        end
      end
      rows[i] = r
    end
    local n = #rows
    -- What was committed is there to be looked at when nothing else is.
    for _, c in ipairs(files and not s.to and not s.problem and past or {}) do
      rows[#rows + 1] = { id = mark .. c.id, title = c.what, detail = when(c.when), icon = "branch", group = "Commits", view = true, call = open_commit(c),
                          actions = { { title = "Show Its Changes", icon = "changes", call = open_commit(c) } } }
    end
    local actions, who = {}, s.agent and called(s.agent.tool)
    if new > 0 then
      -- An agent in an ssh that somebody typed can't be told from here.
      actions[1] = { title = (who and "Send " or "Copy ") .. counted(new, "Comment") .. (who and " to " .. who or ""), key = "cmd+shift+s",
                     call = { method = who and "send" or "copy" } }
    end
    if s.to and not s.was then actions[#actions + 1] = { title = "All Changes", call = { method = "go", args = { since = "" } } }
    elseif not s.to and n > 0 and (left > 0 or s.ahead) then actions[#actions + 1] = { title = "Mark Reviewed", icon = "check-all", call = { method = "reviewed" } } end
    if s.ahead then actions[#actions + 1] = { title = "Commits Too", icon = "branch", on = s.commits, call = { method = "commits", args = { on = not s.commits } } } end
    local since = s.to and s.since or s.commits and (s.since == "agent" and "since " .. (who or "the agent") .. " began" or s.since == "" and "since your review" or "since " .. s.since) or "not committed"
    local detail
    local none = "Nothing has changed" .. (s.commits and " " .. since or "")
    if n == 0 and #rows > 0 then detail = none
    elseif n > 0 then
      detail = (s.count > n and ("the first %d of %d files"):format(n, s.count) or counted(s.count, "file")) .. " · +" .. s.added .. " −" .. s.removed
        .. " · " .. (left == 0 and not s.to and "all seen" or since)
    end
    return {
      title = name_of(s.folder), icon = "changes", detail = detail, back = s.was and { method = "back" } or nil,
      choose = { call = { method = "select" }, into = "paths", at = "selected" },
      rows = #rows > 0 and rows or nil,
      note = s.problem and s.problem:gsub("^%l", string.upper) or not files and "Reading the changes" or none,
      actions = actions,
    }
  end,
}
