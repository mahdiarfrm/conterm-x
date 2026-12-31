-- Runs the commands that show whether something works, such as the tests of a
-- project, and says what fails and where. They run when an agent has ended its
-- turn, so that "done" is looked at before anything goes on from there. Only a
-- command that its user has put here is ever run, and none that a repository
-- brings along. It uses nothing that isn't there for every block: see "Blocks"
-- in PLUGINS.md.
local ui = cx.ui
-- How many failures are listed, how many lines of an output are shown, and how
-- many of a file around a failure.
local most, lines, around = 200, 400, 6

local function name_of(path) return path:match("[^/]+$") or path end
-- Without who says so. What it is about can have a colon too.
local function reason(e) return (tostring(e):gsub("^cx[%w_.]*: ", ""):gsub("^%S+:%d+: ", "")) end
local function counted(n, one, many) return n == 1 and "1 " .. one or n .. " " .. (many or one .. "s") end
local function called(tool) return (not tool or tool == "generic") and "the agent" or tool:gsub("^%l", string.upper) end
local function clean(s) return ((utf8.len(s) and s or s:gsub("[\128-\255]", "?")):gsub("\r\n?", "\n"):gsub("[\1-\8\11-\31\127]", "")) end
local function when(at)
  local m = math.max(0, os.time() - at) // 60
  return m < 1 and "just now" or (m < 60 and m .. " min" or m < 1440 and m // 60 .. " h" or counted(m // 1440, "day")) .. " ago"
end
local function long(s) return s < 60 and math.max(1, s) .. " s" or s < 3600 and s // 60 .. " min " .. s % 60 .. " s" or s // 3600 .. " h " .. s % 3600 // 60 .. " min" end
--- At most so many letters.
local function short(s, n)
  local e = #s > n and utf8.offset(s, n + 1)
  return e and s:sub(1, e - 1) .. "…" or s
end

-- MARK: What tools print

local ends = { "^Assertion ?Error: ", "^Error: ", "^AssertionError%[?.-%]?: " }
--- The two lines that say most: what is wrong, and what was there instead.
local function brief(f)
  local all, one, two = f.more, nil, nil
  one = all[1]
  if not one then return end
  for _, p in ipairs(ends) do one = one:gsub(p, "") end
  one = one:gsub(" // Object%.is equality$", "")
  local said = {}
  for i = 2, #all do
    local l = all[i]:match("^%s*(.-)%s*$")
    local what, value = l:match("^(%a+)[%a ]*: +(.+)$")
    if what == "Expected" or what == "Received" or what == "left" or what == "right" then
      said[#said + 1] = what:lower() .. " " .. value
    elseif not two and l:find(" → ", 1, true) and not l:find("→ false$") and not l:find("→ true$") then two = l end
  end
  if one:find("^expect%(") and #said > 0 then return (table.concat(said, ", "):gsub("^%l", string.upper)) end
  if #said > 0 then two = table.concat(said, ", ") end
  two = two or all[2] and not all[2]:find("^[-+] ") and all[2]:match("^%s*(.-)%s*$") or nil
  return two and two ~= "" and one .. "\n" .. two or one
end

--- All that was said about it. A tool that compares shows both values again in a
--- table; with one line each they are in its message already.
local function whole(f)
  local out, minus, plus, from = {}, 0, 0, nil
  for i, l in ipairs(f.more) do
    local isKey = l:find("^%- Expected") or l:find("^%+ Received")
    if isKey then from = from or #out + 1
    else
      if from and l:find("^%-") then minus = minus + 1 elseif from and l:find("^%+") then plus = plus + 1 elseif from and l:find("%S") then minus = 2 end
      out[#out + 1] = i == 1 and l:gsub(" // Object%.is equality$", "") or l
    end
  end
  if from and minus <= 1 and plus <= 1 and out[1]:find("^%a*:? ?expected ") then for i = #out, math.max(from, 2), -1 do out[i] = nil end end
  while out[#out] and not out[#out]:find("%S") do out[#out] = nil end
  return #out > 0 and table.concat(out, "\n") or f.name
end

--- Understands what tools print for people, line by line, whichever tool it is.
--- So a command stays as its user wrote it, be it `npm test`, `make check` or a
--- script that runs several of them, and none needs an option for this. What
--- fails comes out as `faults`: name, suite, file, line and text of each.
local function reader()
  local r = { faults = {}, passed = 0, failed = 0, skipped = 0, packages = 0, fine = 0 }
  -- The faults by what they are; whoever takes the next lines; the test that
  -- runs, from tools that say so; and the file that Jest is at.
  local known, take, running, suite_file = {}, nil, nil, nil
  local section, module_of, printed, sums = nil, {}, {}, { 0, 0, 0 }

  local function fault(name, suite, where)
    if suite == "" then suite = nil end
    local key = (suite and suite .. " › " or "") .. name .. (where and " " .. where or "")
    local f = known[key]
    if not f then
      f = { name = name, suite = suite, key = key, more = {} }
      known[key] = f
      if #r.faults < 500 then r.faults[#r.faults + 1] = f end
    end
    return f
  end
  local function say(f, line)
    line = line:match("^(.-)%s*$")
    if line ~= "" and #f.more < 40 then f.more[#f.more + 1] = #line > 1000 and line:sub(1, 1000) .. "…" or line end
  end
  local function at(f, file, line) if not f.file then f.file, f.line = file, math.tointeger(tonumber(line)) end end
  -- Those of a library say nothing about what is wrong here.
  local function ours(file)
    return not (file:find("node_modules", 1, true) or file:find("site-packages", 1, true) or file:find("^node:") or file:find("^<")
      or file:find("/src/testing/", 1, true) or file:find("/src/runtime/", 1, true) or file:find("/rustc/", 1, true) or file:find("/pkg/mod/", 1, true))
  end
  local function add(s)
    for n, what in s:gmatch("(%d+) (%a+)") do
      n = math.tointeger(tonumber(n)) or 0
      if what == "passed" or what == "xpassed" or what == "xfailed" then r.passed = r.passed + n
      elseif what == "failed" or what:find("^errors?$") then r.failed = r.failed + n
      elseif what == "skipped" or what == "todo" or what == "ignored" then r.skipped = r.skipped + n end
    end
  end

  -- Each looks at a line, and is true if it was one of its own. The order is
  -- that of how often they are wanted.
  local tools = {}

  -- XCTest, which writes the name of a test differently on Linux.
  tools[#tools + 1] = function(l)
    local what, how = l:match("^Test Case '(.-)' (%a+)")
    if what then
      local suite, name = what:match("([%w_]+)[ .]([%w_]+)%]?$")
      running = how == "started" and { suite = suite, name = name or what } or nil
      if how == "passed" then r.passed = r.passed + 1 elseif how == "failed" then r.failed = r.failed + 1 elseif how == "skipped" then r.skipped = r.skipped + 1 end
      return true
    end
    local file, line, rest = l:match("^(%S[^:]*):(%d+): error: (.*)$")
    local whole, text = (rest or ""):match("^(%-%[.-%]) : (.*)$")
    if not whole then whole, text = (rest or ""):match("^([%w_]+%.[%w_]+) : (.*)$") end
    if not whole then return end
    local suite, name = whole:match("([%w_]+)[ .]([%w_]+)%]?$")
    local f, n = fault(name, suite), 0
    at(f, file, line)
    say(f, text)
    take = function(l)
      n = n + 1
      if n > 12 or l:find("^Test ") or l:find("^%S[^:]*:%d+: ") then return false end
      say(f, l)
      return true
    end
    return true
  end

  -- Swift Testing. The sign before each line is another on some systems.
  tools[#tools + 1] = function(l)
    local what, args, file, line, text = l:match("^%S+ +Test (.-) recorded an issue(.-) at (%S+):(%d+):%d+: (.*)$")
    if what then
      local with = args:match("^ with %d+ arguments? (.*)$")
      local f = fault((what:gsub('^"(.*)"$', "%1"):gsub("%(.*%)$", "")) .. (with and " (" .. with .. ")" or ""))
      at(f, file, line)
      say(f, text)
      take = function(l)
        local more = l:match("^\u{21B3} (.*)$")
        if not more then return false end
        say(f, more)
        return true
      end
      return true
    end
    local which, how = l:match("^%S+ +Test (.-) (%a+) after [%d.]+ seconds")
    if not which then which, how = l:match("^%S+ +Test (.-) (skipped)") end
    if not which or which:find("^run with ") or which:find("^case ") then return which ~= nil end
    if how == "passed" then r.passed = r.passed + 1 elseif how == "failed" then r.failed = r.failed + 1 elseif how == "skipped" then r.skipped = r.skipped + 1 end
    return true
  end

  -- Compilers: Swift, C and TypeScript write it in a line, Rust in two.
  tools[#tools + 1] = function(l)
    local file, line, text = l:match("^(%S[^:]*):(%d+):%d+: error: (.*)$")
    if not file then file, line, text = l:match("^(%S[^:]*):(%d+):%d+: fatal error: (.*)$") end
    if not file then file, line, text = l:match("^(%S[^()]*)%((%d+),%d+%): error TS%d+: (.*)$") end
    if not file then file, line, text = l:match("^(%S[^:]*):(%d+):%d+ %- error TS%d+: (.*)$") end
    if file then
      local f = fault(text, nil, file .. ":" .. line)
      f.isCode = true
      at(f, file, line)
      return true
    end
    file, line, text = l:match("^(%S[^:]*):(%d+): Fatal error: (.*)$")
    if file then
      local f = fault(running and running.name or "Crash", running and running.suite)
      at(f, file, line)
      say(f, text)
      return true
    end
    text = l:match("^error%b[]: (.*)$") or l:match("^error: (.*)$")
    if not text then return end
    take = function(l)
      take = nil
      local file, line = l:match("^%s*%-%-> (.-):(%d+):%d+")
      if not file then return false end
      local f = fault(text, nil, file .. ":" .. line)
      f.isCode = true
      at(f, file, line)
      return true
    end
    return true
  end

  -- Jest. What failed is said again at the end if there was much.
  tools[#tools + 1] = function(l)
    local name = l:match("^  \u{25CF} (.+)$")
    if not name then
      local file = l:match("^FAIL (%S+)")
      if file then suite_file = file return true end
      local all = l:match("^Tests: +(.*total)$")
      if all then add(all) end
      return all ~= nil
    end
    if name == "Console" or name:find("Warning") then return end
    local suite, last = name:match("^(.+) › (.-)$")
    local cannot = name == "Test suite failed to run"
    local f = cannot and fault(name_of(suite_file or name), nil, suite_file) or fault(last or name, suite)
    local isAgain = #f.more > 0
    if cannot then f.isCode = true end
    take = function(l)
      if l:find("^%S") or l:find("^  \u{25CF} ") then
        if cannot and not f.file then f.file = suite_file end
        return false
      end
      if isAgain then return true end
      local file, line = l:match("^%s+at .-%(?([^%s()]+):(%d+):%d+%)?$")
      if file and ours(file) then at(f, file, line) end
      if l:find("^%s+at ") or l:find("^%s*>?%s*%d* |") then return true end
      local broken, why, n = l:match("^%s*SyntaxError: (/.-): (.-) %((%d+):%d+%)")
      if broken then f.file, f.line, f.more = broken, math.tointeger(tonumber(n)), { why } return true end
      say(f, l:gsub("^    ", ""))
      return true
    end
    return true
  end

  -- Vitest: several names can stand above one reason.
  tools[#tools + 1] = function(l)
    local function named(l)
      local name = l:match("^ FAIL  (.+)$")
      if not name then return end
      name = name:gsub("^|.-| ", "")
      local alone = name:match("^(%S+) %[ .- %]$")
      local parts = {}
      for p in ((alone or name) .. " > "):gmatch("(.-) > ") do parts[#parts + 1] = p end
      local file = table.remove(parts, 1)
      local last = table.remove(parts)
      local f = fault(last or file, last and table.concat(parts, " › ") or nil)
      f.isCode = alone ~= nil or nil
      return f, file
    end
    local f, file = named(l)
    if not f then
      local all = l:match("^ +Tests  (.*)%(%d+%)$")
      if all then add((all:gsub(" | ", ", "))) end
      return all ~= nil
    end
    local them = { { f, file } }
    take = function(l)
      local other, its = named(l)
      if other and #f.more == 0 then them[#them + 1] = { other, its } return true end
      if other or l:find("^\u{23AF}") or l:find("^ Test Files ") then
        for _, t in ipairs(them) do if not t[1].file then t[1].file = t[2] end end
        return false
      end
      local where, line = l:match("^ \u{276F} .-([^%s]+):(%d+):%d+$")
      if not where then where, line = l:match("^%s*File: (.-):(%d+):%d+$") end
      for _, t in ipairs(them) do
        if where then if ours(where) then at(t[1], where, line) end
        elseif not l:find("^%s*%d+ *|") and not l:find("^%s+|") then say(t[1], l) end
      end
      return true
    end
    return true
  end

  -- pytest: the reasons, and below them a list that may be all there is.
  tools[#tools + 1] = function(l)
    local title = l:match("^=+ (.-) =+$")
    if title or l:match("^%d+ %a+.* in [%d.]+s") then
      title = title or l
      if title:find(" in [%d.]+s") then add((title:gsub(" in [%d.]+s.*$", ""))) end
      section = title:match("^%u+$") or title:find("^short test summary") and "SUMMARY" or nil
      return true
    end
    if section == "SUMMARY" then
      local how, id = l:match("^(%u+) (%S+)")
      if how ~= "FAILED" and how ~= "ERROR" then return end
      local file, name = id:match("^(.-)::(.+)$")
      local suite, last = (name or ""):match("^(.+)::(.-)$")
      name = last or name or id
      local f = known[(suite and suite:gsub("::", ".") .. " › " or "") .. name] or known[name]
      if f then return true end
      f = fault(name, suite and suite:gsub("::", ".") or nil)
      f.file = file or id
      local why = l:match(" %- (.*)$")
      if why then say(f, why) end
      return true
    end
    local name = section and l:match("^_+ (.-) _+$")
    if not name or name:find("^[_ ]+$") then return end
    local isRead = name:match("^ERROR collecting (.*)$")
    name = isRead or name:gsub("^ERROR at %a+ of ", "")
    local suite, last = name:match("^([%w_.]+)%.([%w_]+.*)$")
    if isRead then suite, last = nil, nil end
    local f = fault(last or name, suite)
    f.isCode = isRead and true or nil
    take = function(l)
      if l:find("^=+ ") or l:find("^_+ [^_]") and not l:find("^_ _") then return false end
      local text = l:match("^E%s*(.*)$")
      local file, line = l:match('^E%s+File "(.-)", line (%d+)')
      if file then f.file, f.line, f.isSure = file, math.tointeger(tonumber(line)), true
      elseif text then
        -- What can't be read is quoted before it says why.
        if not f.isSure or text:find("^%w+Error: ") then say(f, text) end
      else
        -- The deepest that is not in a library is where it went wrong.
        file, line = l:match("^(%S[^:]*):(%d+): ")
        if file and not f.isSure and ours(file) then f.file, f.line = file, math.tointeger(tonumber(line)) end
      end
      return true
    end
    return true
  end

  -- Go: a test before those in it, and the package they are of at the end. With
  -- -v what a test prints comes before it is said to fail.
  local own = {}
  tools[#tools + 1] = function(l)
    local how, name = l:match("^%s*%-%-%- (%u+): (%S+) %(")
    if how then
      if how == "PASS" then r.passed = r.passed + 1 return true end
      if how == "SKIP" then r.skipped = r.skipped + 1 return true end
      if how ~= "FAIL" then return end
      local above, last = name:match("^(.+)/(.-)$")
      local f = fault(last or name, above and above:gsub("/", " › ") or nil)
      f.whole = name
      own[#own + 1] = f
      for _, o in ipairs(own) do if above and o.whole == above and #o.more == 0 then o.isGroup = true end end
      local function reads(l)
        local file, line, text = l:match("^%s+(%S+%.go):(%d+): (.*)$")
        if file then at(f, file, line) say(f, text) return true end
      end
      for _, p in ipairs(printed[name] or {}) do if not reads(p) then say(f, p) end end
      take = function(l)
        if l:find("^%s*%-%-%- ") or l:find("^ok%s") or l:find("^FAIL") or l:find("^PASS") or l:find("^===") then return false end
        local why = l:match("^panic: (.*)$")
        if why then say(f, (why:gsub(" %[recovered.*$", ""))) f.isPanic = true return true end
        if f.isPanic then
          local file, line = l:match("^\t(/%S+%.go):(%d+)")
          if file and ours(file) then at(f, file, line) end
          return true
        end
        if not reads(l) and l:find("^%s%s%s%s%s") then say(f, l:match("^%s*(.*)$")) end
        return true
      end
      return true
    end
    name = l:match("^=== %u+%s+(%S+)")
    if name then
      if l:find("^=== RUN") or l:find("^=== NAME") then
        printed[name] = printed[name] or {}
        local into = printed[name]
        take = function(l)
          if not l:find("^    ") or l:find("^%s*%-%-%- ") then return false end
          if #into < 40 then into[#into + 1] = l end
          return true
        end
      end
      return true
    end
    local good, bad = l:match("^ok%s+(%S+)"), l:match("^FAIL\t(%S+)")
    if good or bad then
      r.packages = r.packages + 1
      if good then r.fine = r.fine + 1 end
      for _, o in ipairs(own) do module_of[o] = module_of[o] or bad end
      return true
    end
    if l:find("^# %S+") then
      take = function(l)
        local file, line, text = l:match("^(%S+%.go):(%d+):%d+: (.*)$")
        if not file then file, line, text = l:match("^vet: (%S+%.go):(%d+):%d+: (.*)$") end
        if not file then return l:find("^\t") ~= nil end
        local f = fault(text, nil, file .. ":" .. line)
        f.isCode = true
        at(f, file, line)
        return true
      end
      return true
    end
  end

  -- Cargo: which failed, then why.
  tools[#tools + 1] = function(l)
    local function named(s)
      local file, what, line = s:match("^(%S+%.rs) %- (.-) ?%(line (%d+)%)$")
      if file then local f = fault(what ~= "" and what or name_of(file), "Documentation") at(f, file, line) return f end
      local above, last = s:match("^(.+)::(.-)$")
      return fault(last or s, above and above:gsub("::", " › ") or nil)
    end
    local name, how = l:match("^test (.-) %.%.%. (%a+)")
    if name then
      if how == "ok" then r.passed, sums[1] = r.passed + 1, sums[1] + 1
      elseif how == "ignored" then r.skipped, sums[3] = r.skipped + 1, sums[3] + 1
      elseif how == "FAILED" then r.failed, sums[2] = r.failed + 1, sums[2] + 1 named(name) end
      return true
    end
    local p, f, i = l:match("^test result: .- (%d+) passed; (%d+) failed; (%d+) ignored")
    if p then
      -- With -q there were no lines for the tests.
      r.passed, r.failed, r.skipped = r.passed + p - sums[1], r.failed + f - sums[2], r.skipped + i - sums[3]
      r.passed, r.failed, r.skipped = math.tointeger(r.passed), math.tointeger(r.failed), math.tointeger(r.skipped)
      sums = { 0, 0, 0 }
      return true
    end
    name = l:match("^%-%-%-%- (.-) stdout %-%-%-%-$")
    if not name then return end
    f = named(name)
    local isIt = false
    take = function(l)
      if l:find("^%-%-%-%- ") or l:find("^failures:") or l:find("^test result") then return false end
      local old, file, line = l:match("panicked at '(.*)', (.-):(%d+):%d+$")
      if not old then file, line = l:match("panicked at (.-):(%d+):%d+:$") end
      if file then
        if ours(file) then f.file, f.line = file, math.tointeger(tonumber(line)) end
        if old then say(f, old) end
        isIt = not old
      elseif l:find("^note: ") or l:find("^stack backtrace") then isIt = false
      elseif isIt then say(f, (l:gsub("^assertion `(.-)` failed: ", "%1: "))) end
      return true
    end
    return true
  end

  function r.line(l)
    -- Colours, titles and what else is meant for a terminal.
    if l:find("\27", 1, true) then l = l:gsub("\27%[[%d;?]*[%a]", ""):gsub("\27%][^\7\27]*\7?", ""):gsub("\27.", "") end
    -- Of what was written over, the last is what one sees.
    if l:find("\r", 1, true) then l = l:gsub("\r+$", ""):match("([^\r]*)$") end
    if take then
      local mine = take
      if mine(l) then return l end
      if take == mine then take = nil end
    end
    for _, t in ipairs(tools) do if t(l) then break end end
    return l
  end
  --- All of it was read.
  function r.finish()
    if take then take("") end
    local out, code, tests = {}, {}, {}
    for _, f in ipairs(r.faults) do
      if not f.isGroup then
        f.package, f.text = module_of[f], brief(f)
        table.insert(f.isCode and code or tests, f)
      end
    end
    -- What can't be built comes before what fails, which may follow from it.
    for _, f in ipairs(code) do out[#out + 1] = f end
    for _, f in ipairs(tests) do out[#out + 1] = f end
    r.faults = out
    if r.failed == 0 then r.failed = #tests end
    return r
  end
  return r
end

-- MARK: What is kept

-- The commands, for all copies of a repository, as what happened to them: more
-- than one of this block can be open, and a command typed anywhere is a block of
-- its own. What an agent or a repository suggests is no command until it is
-- taken.
local store, last, all, order, gone, isAuto, refused, count, numbers
-- The runs in this folder, with what the last one of each command gave; the one
-- that goes on, wherever; and how the files were when all of it passed.
local runs, seen, results, going, good = nil, 0, {}, nil, nil

local happens = {
  add = function(e, n)
    count = count + 1
    local id = tostring(count)
    numbers[n], all[id], order[#order + 1] = id, { id = id, line = e.line or "" }, id
  end,
  edit = function(e, _, it) it.line = e.line or it.line end,
  remove = function(e)
    gone = {}
    for _, id in ipairs(e.ids or {}) do if all[id] and not all[id].isGone then all[id].isGone = true gone[#gone + 1] = id end end
  end,
  back = function() for _, id in ipairs(gone or {}) do all[id].isGone = nil end gone = nil end,
  refuse = function(e) if e.line then refused[e.line] = true end end,
  auto = function(e) isAuto = e.on ~= false end,
}
local function read()
  local new, now = store:read(last)
  for i, e in ipairs(new) do
    local f, it = happens[e["do"]], e.id and all[e.id]
    if f and (it or e.id == nil) then f(e, last + i, it) end
  end
  last = now
  new, seen = runs:read(seen)
  for _, e in ipairs(new) do
    if e["do"] == "begin" then going = e
    elseif e["do"] == "over" then
      going = nil
      for id, got in pairs(e.checks or {}) do got.at, got.tree, results[id] = e.at, e.tree, got end
      if e.good then good = e.tree end
    end
  end
  return #new > 0
end
--- Writes down what happened. It is decided by `f`, which sees everything as it
--- is at that moment and gives nothing if there is nothing to do.
local function write(f)
  for _ = 1, 20 do
    read()
    local e = f()
    if not e then return end
    e.at = os.time()
    local n = store:add(e, last)
    if n then read() return n end
  end
  error("the commands change all the time; try again", 0)
end
local function known(id)
  local it = all[(id:gsub("^#", ""))]
  if not it or it.isGone then error("there is no command " .. id .. " in the checks of " .. name_of(store.name), 0) end
  return it
end
local function commands()
  local out = {}
  for _, id in ipairs(order) do if not all[id].isGone then out[#out + 1] = all[id] end end
  return out
end
--- What the last run of a command gave, unless it is another command now.
local function result(it) local r = results[it.id] return r and r.line == it.line and r or nil end
local function log_of(id) return runs.folder .. "/" .. id .. ".log" end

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
-- How the files are now, in two numbers: that of those git knows already, and
-- that of all. They are those of the trees git would make of them, so a commit
-- of the same files has the same. The repository isn't touched, neither its index
-- nor its objects. What is large is left out, and so are the many files that some
-- program made and nobody told git to ignore. With $2 the objects of before are
-- needed no more.
local snapshot = git .. [[
has && own || exit 1
[ -z "$2" ] || rm -rf "$1/objects"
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
g write-tree || exit 1
n=$(g ls-files -z -o --exclude-standard | tr -dc '\000' | wc -c)
[ "$n" -gt 500 ] || g ls-files -z -o --exclude-standard | small 2048 | g update-index -z --add --replace --stdin
g write-tree
]]
-- The files that say how a project is tested, in the folder and two below it.
local marks = git .. [[
set -- Package.swift package.json pyproject.toml pytest.ini tox.ini setup.cfg go.mod Cargo.toml Makefile makefile justfile
if has && g rev-parse >/dev/null; then
  for f do shift; set -- "$@" "$f" "*/$f"; done
  g ls-files -co --exclude-standard -- "$@" | awk -F/ 'NF < 4' | head -40
else ls -d -- "$@" 2>/dev/null; fi
exit 0
]]
local names = git .. [[
if has && g rev-parse >/dev/null; then g ls-files -co --exclude-standard | head -60000
else find . -name '.?*' -prune -o -name node_modules -prune -o -type f -print 2>/dev/null | sed 's|^\./||' | head -20000; fi
]]
-- Runs a line as a terminal of its user would, with the programs that their shell
-- finds, and writes what it prints to a file. What the files of the shell print
-- is not a part of it, and one that ends or waits for something doesn't keep the
-- line from running. The file is there as soon as the line begins. A line gets a
-- group of its own from the block, by which all it starts is ended; some shells
-- make another.
local runner = [[
export CX_AT="$PWD" CX_LOG="$1" CX_LINE="$2" CI=true NO_COLOR=1
unset FORCE_COLOR CX_BLOCK
export CX_BEGIN='exec >"$CX_LOG" 2>&1 </dev/null; cd -- "$CX_AT" || exit; l=$CX_LINE; unset CX_AT CX_LOG CX_LINE CX_BEGIN; exec /bin/sh -c "$l"'
s=${SHELL:-}; [ -x "$s" ] || s=/bin/zsh; [ -x "$s" ] || s=/bin/sh
p=
trap '[ -z "$p" ] || { kill -TERM "-$p" "$p"; sleep 1; kill -KILL "-$p"; } 2>/dev/null; exit 143' TERM
rm -f "$CX_LOG"
for how in -lic -lc; do
  "$s" "$how" 'exec /bin/sh -c "$CX_BEGIN"' >/dev/null 2>&1 </dev/null & p=$!
  i=0
  while [ ! -e "$CX_LOG" ] && kill -0 "$p" 2>/dev/null && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  [ ! -e "$CX_LOG" ] || { wait "$p"; exit; }
  kill -KILL "$p" 2>/dev/null; wait "$p" 2>/dev/null
done
/bin/sh -c "$CX_BEGIN" & p=$!; wait "$p"
]]
local function shell(folder, script, args, done) return ui.exec({ "/bin/sh", "-c", script, "sh", table.unpack(args) }, { cwd = folder }, done) end

--- How the files are, or nothing where that can't be known.
local function tree(self, isFresh, done)
  if self.state.repository == "" then return done(nil) end
  shell(self.state.folder, snapshot, { runs.folder, isFresh and "fresh" or "" }, function(status, out)
    local tracked, whole = out:match("^(%x+)\n(%x+)\n$")
    done(status == 0 and whole and { tracked = tracked, whole = whole } or nil)
  end)
end

local function text_at(path)
  local f = io.open(path, "rb")
  local s = f and f:read(200000) or nil
  if f then f:close() end
  return s
end
--- The scripts of a package.json by name. Their text has quotes of its own.
local function scripts_of(s)
  local at, out = select(2, s:find('"scripts"%s*:%s*{')), {}
  local function string_at(i)
    local from = s:match('^%s*,?%s*"()', i)
    local to = from
    while to and s:sub(to, to) ~= '"' do
      if to > #s then return end
      to = to + (s:sub(to, to) == "\\" and 2 or 1)
    end
    if from then return s:sub(from, to - 1), to + 1 end
  end
  while at do
    local name, after = string_at(at + 1)
    local colon = name and s:match("^%s*:()", after)
    local text, ending = nil, nil
    if colon then text, ending = string_at(colon) end
    if not text then break end
    out[name], at = text, ending - 1
  end
  return out
end

--- The commands that a project seems to be tested with. They are only shown: a
--- file of a repository must not decide what runs here.
local function suggested(folder, marked)
  local out, has = {}, {}
  local function add(dir, line, from)
    if dir ~= "" then line = "cd " .. (dir:find("[^%w_./-]") and "'" .. dir:gsub("'", "'\\''") .. "'" or dir) .. " && " .. line end
    out[#out + 1] = { line = line, from = from }
  end
  local function offer(dir, line, from)
    local kind = line:match("^%S+")
    -- What covers a folder covers those in it.
    for d, kinds in pairs(has) do if (d == "" or (dir .. "/"):sub(1, #d + 1) == d .. "/") and kinds[kind] then return end end
    has[dir] = has[dir] or {}
    has[dir][kind] = true
    add(dir, line, from)
  end
  table.sort(marked, function(a, b)
    local x, y = select(2, a:gsub("/", "")), select(2, b:gsub("/", ""))
    if x ~= y then return x < y end
    return a < b
  end)
  for _, path in ipairs(marked) do
    local dir, name = path:match("^(.*)/([^/]+)$")
    if not dir then dir, name = "", path end
    local here = folder .. (dir ~= "" and "/" .. dir or "") .. "/"
    local function there(f)
      local h = io.open(here .. f, "rb")
      if h then h:close() end
      return h ~= nil
    end
    if name == "Package.swift" then offer(dir, pcall(ui.files, here .. "Tests") and "swift test" or "swift build", path)
    elseif name == "go.mod" then offer(dir, "go test ./...", path)
    elseif name == "Cargo.toml" then offer(dir, "cargo test", path)
    elseif name == "package.json" then
      local scripts = scripts_of(text_at(here .. name) or "")
      local with = there("pnpm-lock.yaml") and "pnpm" or there("yarn.lock") and "yarn" or (there("bun.lock") or there("bun.lockb")) and "bun run" or "npm"
      -- What npm writes there itself is not a test.
      if scripts.test and not scripts.test:find("no test specified", 1, true) then offer(dir, with .. " test", path) end
      for _, s in ipairs { "typecheck", "lint" } do
        if scripts[s] then add(dir, (with == "npm" and "npm run" or with) .. " " .. s, path) end
      end
    elseif name:lower() == "makefile" or name == "justfile" then
      local s, with = "\n" .. (text_at(here .. name) or ""), name == "justfile" and "just" or "make"
      for _, target in ipairs { "test", "check" } do if s:find("\n" .. target .. "%s*:[^=]") or s:find("\n" .. target .. ":\n") then offer(dir, with .. " " .. target, path) break end end
    else
      local s = text_at(here .. name) or ""
      if name == "pytest.ini" or s:find("pytest", 1, true) then
        local own = there(".venv/bin/pytest") and ".venv/bin/pytest" or there("venv/bin/pytest") and "venv/bin/pytest"
        offer(dir, there("uv.lock") and "uv run pytest" or there("poetry.lock") and "poetry run pytest" or own or "pytest", path)
      end
    end
  end
  return out
end

-- What waits until it is known what it is about, and what was found there.
local waiting, found = {}, {}
-- Whether what failed in the last runs has been read, which takes a moment.
-- Until then nothing is said of them.
local isRead = false
local publish

local function go(self, folder, meant, done)
  if folder == "~" or folder:sub(1, 2) == "~/" then folder = (os.getenv("HOME") or "") .. folder:sub(2) end
  shell("/", whereabouts, { folder }, function(status, out)
    local here, top, common = out:match("^(.-)%z(.-)%z(.-)%z$")
    if status ~= 0 or not here then return done("there is no folder " .. folder) end
    local key = common ~= "" and (common:gsub("/%.git$", "")) or here
    folder = top ~= "" and top or here
    if not store or store.name ~= key then
      store, last, all, order, gone, isAuto, refused, count, numbers = ui.store(key), 0, {}, {}, nil, true, {}, 0, {}
    end
    if not runs or self.state.folder ~= folder then
      runs, results, going, good, found = ui.store(folder .. " (runs)"), {}, nil, nil, {}
      -- Only the last of them say how it is now.
      seen = math.max(0, select(2, runs:read(1 << 40)) - 200)
    end
    self:set { folder = folder, repository = common, name = folder == os.getenv("HOME") and "Home" or name_of(folder) }
    if meant then self:set { meant = meant } end
    isRead = false
    read()
    self:clear("problem")
    shell(folder, marks, {}, function(_, out)
      local marked = {}
      for path in out:gmatch("[^\n]+") do marked[#marked + 1] = path end
      found = suggested(folder, marked)
      publish(self)
    end)
    done()
  end)
end
--- A method that needs the commands, which are found out while others go on.
local function ready(f)
  return function(self, args, done)
    if store and isRead then
      -- What was written elsewhere a moment ago counts here too.
      read()
      return f(self, args, done)
    end
    waiting[#waiting + 1] = function(why)
      if why then return done(nil, why) end
      local ok, v = pcall(f, self, args, done)
      if not ok then done(nil, reason(v)) elseif v ~= self.later then done(v) end
    end
    return self.later
  end
end

-- MARK: A run

-- What failed in the last run of each command, read from what it printed, the
-- end of that, and how many lines it was. The run that goes on here.
local faults, tails, counts, job = {}, {}, {}, nil

--- Reads what a command prints, piece by piece.
local function reading(id)
  local r, path, at, rest, tail, count = reader(), log_of(id), 0, "", {}, 0
  local function line(l)
    l = r.line(l)
    count = count + 1
    tail[#tail + 1] = #l > 2000 and l:sub(1, 2000) .. "…" or l
    if #tail > 2 * lines then tail = table.move(tail, #tail - lines + 1, #tail, 1, {}) end
  end
  local out = { reader = r }
  --- As much as is there now, or for one that has ended all of it.
  function out.more(isAll)
    local f = io.open(path, "rb")
    if not f then return end
    f:seek("set", at)
    repeat
      local s = f:read(1 << 20)
      if s then
        at, s = at + #s, rest .. s
        local from = 1
        while true do
          local e = s:find("\n", from, true)
          if not e then break end
          line(s:sub(from, e - 1))
          from = e + 1
        end
        rest = s:sub(from)
        -- One without an end, as from something that isn't text.
        if #rest > 1 << 20 then rest = "" end
      end
    until not s or not isAll
    f:close()
    if isAll and rest ~= "" then line(rest) rest = "" end
  end
  function out.tail() return clean(table.concat(tail, "\n", math.max(1, #tail - lines + 1))) end
  function out.count() return count end
  function out.finish() out.more(true) r.finish() return r end
  return out
end

--- Finds the files that the failures of a command are in: a tool names them from
--- where it runs, from the folder of a package, or by their last part only.
local function place(self, line, list, done)
  local root, dir = self.state.folder, line:match("^cd ([^;&|]+) &&")
  dir = dir and dir:gsub("%s+$", ""):gsub("^'(.*)'$", "%1") or nil
  local left = {}
  local function is(path)
    local f = io.open(root .. "/" .. path, "rb")
    if f then f:close() end
    return f ~= nil
  end
  for _, f in ipairs(list) do
    local p = f.file
    if p then
      for _, r in ipairs { root, "/private" .. root, (root:gsub("^/private/", "/")) } do if p:sub(1, #r + 1) == r .. "/" then p = p:sub(#r + 2) f.path = p break end end
      if not f.path then
        p = p:gsub("^%./", "")
        if p:find("/", 1, true) and p:sub(1, 1) ~= "/" and dir and is(dir .. "/" .. p) then f.path = dir .. "/" .. p
        elseif p:find("/", 1, true) and p:sub(1, 1) ~= "/" and is(p) then f.path = p
        else left[#left + 1] = f end
      end
    end
  end
  if #left == 0 then return done() end
  shell(root, names, {}, function(_, out)
    for _, f in ipairs(left) do
      local p, near = f.file:gsub("^[./]+", ""), {}
      for path in ("\n" .. out):gmatch("[^\n]*" .. name_of(p):gsub("%p", "%%%0") .. "%f[\n\0]") do
        if path == p or path:sub(-#p - 1) == "/" .. p then near[#near + 1] = path end
      end
      if #near > 1 and (f.package or dir) then
        local fits = {}
        for _, path in ipairs(near) do
          local d = path:match("^(.*)/") or ""
          if f.package and d ~= "" and f.package:sub(-#d - 1) == "/" .. d or dir and path:sub(1, #dir + 1) == dir .. "/" then fits[#fits + 1] = path end
        end
        near = fits
      end
      -- Of two that could be meant, neither is said to be it.
      if #near == 1 then f.path = near[1] end
    end
    done()
  end)
end

--- Takes in what a command has printed, now or in a run that this block didn't
--- see.
local function learn(self, it, from, done)
  local r = from.finish()
  local list = {}
  for i, f in ipairs(r.faults) do if i <= most then list[i] = f f.id, f.check = it.id .. " " .. f.key, it.id end end
  place(self, it.line, list, function()
    faults[it.id], tails[it.id], counts[it.id] = list, from.tail(), from.count()
    done(r)
  end)
end

--- Reads what the last runs printed, and lets those go on that wait for it.
local function recall(self, done)
  faults, tails, counts = {}, {}, {}
  local n = 0
  local function one()
    n = n + 1
    local it = commands()[n]
    if it and result(it) then return learn(self, it, reading(it.id), function() faults[it.id].at = result(it).at one() end) end
    if it then return one() end
    isRead = true
    done()
    local them = waiting
    waiting = {}
    for _, f in ipairs(them) do f() end
  end
  one()
end

-- Whether the files are others than those that were run, when that was looked at
-- last, and how long it took.
local isChanged, looked, took, isLooking, isFresh = false, 0, 0, false, false

local begin
local function over(self, isStopped)
  local mine, isMoved = job, false
  local function write_down(tree_now, isGood)
    local now = os.time()
    for id, got in pairs(mine.got) do
      local was, fails, n = results[id], {}, 0
      if was and was.line ~= got.line then was = nil end
      for _, f in ipairs(got.status ~= 0 and faults[id] or {}) do
        n = n + 1
        if n <= 300 then fails[f.key] = was and was.fails and was.fails[f.key] or now end
      end
      got.fails, got.isFirst = fails, was == nil or nil
    end
    runs:add { ["do"] = "over", at = now, by = self.id, tree = tree_now, checks = mine.got, stopped = isStopped or nil, good = isGood or nil }
    job, isChanged = nil, isMoved
    read()
    self:clear("given")
    publish(self)
    for _, f in ipairs(mine.waits) do f(isStopped and "it was stopped" or nil) end
  end
  if isStopped then
    if mine.stop then mine.stop() end
    return write_down(mine.before and mine.before.whole)
  end
  tree(self, false, function(after)
    if job ~= mine then return end
    local before, now = mine.before, after and after.whole
    -- A run can leave files behind, which is no change of what was looked at. An
    -- edit is, and what it made of it hasn't been.
    isMoved = after ~= nil and before.tracked ~= nil and before.tracked ~= after.tracked
    if isMoved then now = before.whole end
    local isGood, bad = now ~= nil, {}
    for _, it in ipairs(commands()) do
      local r = mine.got[it.id] or result(it)
      isGood = isGood and r and r.status == 0 and (mine.got[it.id] or r.tree == now)
      if mine.got[it.id] and r.status ~= 0 then bad[#bad + 1] = it end
    end
    write_down(now, isGood)
    if isGood and now ~= before.whole or isGood and mine.by == "agent" then tree(self, true, function() end) end
    local first
    local n = 0
    for _, it in ipairs(bad) do for _, f in ipairs(faults[it.id]) do first, n = first or f, n + 1 end end
    if #bad == 0 then self:tell("passed", {}) return end
    self:tell("failed", { count = math.max(n, #bad) })
    if mine.by == "agent" then
      local title = n == 1 and first.name .. " fails" or n > 1 and n .. " failures in " .. self.state.name or bad[1].line .. " fails"
      self:notify(short(clean(title), 200), n == 1 and first.text and clean(first.text) or n > 1 and short(clean(first.name), 200) .. " and " .. counted(n - 1, "other") or "In " .. self.state.name, { asks = true, pane = self.id })
    end
  end)
end

local function next_one(self)
  local mine, id = job, nil
  repeat id = table.remove(mine.queue, 1) until not id or all[id] and not all[id].isGone
  if not id then return over(self) end
  local it, from = all[id], reading(id)
  os.remove(log_of(id))
  mine.id, mine.from, mine.at = id, from, os.time()
  local line = it.line
  mine.stop = shell(self.state.folder, runner, { log_of(id), line }, function(status)
    if job ~= mine then return end
    mine.stop = nil
    learn(self, { id = id, line = line }, from, function(r)
      if job ~= mine then return end
      mine.got[id] = { line = line, status = status, took = os.time() - mine.at, passed = r.passed, failed = r.failed, skipped = r.skipped, packages = r.packages, fine = r.fine }
      mine.id = nil
      next_one(self)
    end)
  end)
  publish(self)
end
--- Runs some commands, one after the other: two at a time would wait for each
--- other, or build into the same folder. `by`: "agent" when one has ended its
--- turn.
function begin(self, ids, by, done)
  if job then
    for _, id in ipairs(ids) do
      local isNext = false
      for _, q in ipairs(job.queue) do isNext = isNext or q == id end
      if not isNext then job.queue[#job.queue + 1] = id end
    end
    if done then job.waits[#job.waits + 1] = done end
    return publish(self)
  end
  local mine = { queue = table.move(ids, 1, #ids, 1, {}), by = by, got = {}, waits = { done } }
  job = mine
  runs:add { ["do"] = "begin", at = os.time(), by = self.id, ids = ids }
  read()
  publish(self)
  tree(self, false, function(t)
    if job ~= mine then return end
    mine.before = t or {}
    next_one(self)
  end)
end

-- MARK: Agents

local best, isBusy, ended = nil, false, 0
--- Whether an agent works here, and when the last one ended its turn.
local function meet(self)
  local ok, here = pcall(cx.agents, { folder = self.state.folder, near = self.id, meant = self.state.meant })
  -- The server is being replaced; the next look finds the new one.
  if not ok then return false end
  local was = isBusy
  isBusy, best = false, here[1]
  for _, a in ipairs(here) do
    if a.phase == "working" or a.phase == "attention" then isBusy = true
    elseif a.phase == "ready" and a.since then ended = math.max(ended, a.since) end
  end
  -- One that is gone has ended too.
  if was and not isBusy and os.time() - ended > 10 then ended = os.time() end
  return true
end

--- The others of this block that are open for this folder, the first of them
--- first, and whether this one is among them: a command is not.
local function open_here(self)
  local ok, blocks = pcall(cx.block.list)
  local out, isHere = {}, false
  for _, b in ipairs(ok and blocks or {}) do
    if b.type == "checks" and b.state.folder == self.state.folder then
      if b.id == self.id then isHere = true end
      out[#out + 1] = b
    end
  end
  table.sort(out, function(a, b) if a.created ~= b.created then return a.created < b.created end return a.id < b.id end)
  return out, isHere
end

local function compare(self, done)
  isLooking, looked = true, os.time()
  tree(self, false, function(t)
    isLooking, took = false, os.time() - looked
    local was = isChanged
    isChanged = false
    for _, it in ipairs(commands()) do
      local r = result(it)
      if t and r and r.tree and r.tree ~= t.whole then isChanged = true end
    end
    if was ~= isChanged then publish(self) end
    if done then done(t) end
  end)
end

local function watch(self)
  if not store or not isRead or not meet(self) then return end
  local isNews = read()
  if job then
    -- It has gone on, and what is run isn't what there will be.
    if isBusy and job.by == "agent" then over(self, true) end
  elseif isNews then
    -- Somebody else has run them.
    isChanged = false
    for _, it in ipairs(commands()) do if result(it) and result(it).at ~= (faults[it.id] or {}).at then learn(self, it, reading(it.id), function() faults[it.id].at = result(it).at publish(self) end) end end
  end
  local judged, its = self.state.judged or 0, commands()
  if job or going or isBusy or isLooking or #its == 0 then return publish(self) end
  local isDue = isAuto and (isFresh or ended > judged and os.time() - ended >= 3)
  if isDue then
    local others, isHere = open_here(self)
    -- Of several only the first does it.
    if not isHere or others[1].id ~= self.id then isDue = false end
  end
  if not isDue then
    if os.time() - looked >= math.max(10, took * 10) then compare(self) end
    return publish(self)
  end
  isFresh = false
  compare(self, function(t)
    if job or isBusy then return end
    local isKnown = t ~= nil
    for _, it in ipairs(commands()) do isKnown = isKnown and result(it) ~= nil and result(it).tree == t.whole end
    if not isKnown then
      local ids = {}
      for i, it in ipairs(commands()) do ids[i] = it.id end
      begin(self, ids, "agent")
    end
    self:set { judged = math.max(ended, judged) }
    publish(self)
  end)
end

-- MARK: What there is

local function sums(r)
  local out = {}
  if r.passed > 0 then out[1] = r.passed .. " passed" end
  if r.failed > 0 then out[#out + 1] = r.failed .. " failed" end
  if r.skipped > 0 then out[#out + 1] = r.skipped .. " skipped" end
  if #out == 0 and r.packages > 0 then out[1] = r.fine .. " of " .. counted(r.packages, "package") .. " passed" end
  return #out > 0 and table.concat(out, ", ") or nil
end
--- The failures there are, those first that weren't there in the run before.
local function failing()
  local new, old = {}, {}
  for _, it in ipairs(commands()) do
    local r = result(it)
    if r and r.status ~= 0 then
      for _, f in ipairs(faults[it.id] or {}) do
        f.since = r.fails and r.fails[f.key]
        f.isOld = not r.isFirst and f.since ~= nil and f.since ~= r.at
        table.insert(f.isOld and old or new, f)
      end
    end
  end
  return table.move(old, 1, #old, #new + 1, new), #old
end

local shown
function publish(self)
  if not isRead then return end
  local its, checks, isFine, isRun, at = commands(), {}, true, false, nil
  for i, it in ipairs(its) do
    local r = result(it)
    local status = r and (r.status == 0 and "passed" or "failed") or "new"
    if job and job.id == it.id then status = "running" elseif job then for _, id in ipairs(job.queue) do if id == it.id then status = "waiting" end end
    elseif going then for _, id in ipairs(going.ids or {}) do if id == it.id then status = "running" end end end
    isFine, isRun, at = isFine and r ~= nil and r.status == 0, isRun or r ~= nil, r and math.max(at or 0, r.at) or at
    checks[i] = { id = it.id, line = it.line, status = status, at = r and r.at, took = r and r.took, passed = r and r.passed, failed = r and r.failed, skipped = r and r.skipped }
  end
  local list = {}
  for i, f in ipairs((failing())) do
    if i > most then break end
    list[i] = { id = f.id, check = f.check, name = short(clean(f.name), 300), suite = f.suite and clean(f.suite), path = f.path, line = f.line, text = f.text and short(clean(f.text), 600), since = f.since, isOld = f.isOld or nil }
  end
  local phase = #its == 0 and "empty" or (job or going) and "running" or not isRun and "new" or isFine and "passed" or #list == 0 and not isFine and checks[1] and "failed" or "failed"
  if phase == "failed" then
    -- One that never ran says nothing yet.
    local isBad = false
    for _, c in ipairs(checks) do isBad = isBad or c.status == "failed" end
    if not isBad then phase = "new" end
  end
  local offers, has = {}, {}
  for _, it in ipairs(its) do has[it.line] = true end
  for _, o in ipairs(found) do if #offers < 5 and not has[o.line] and not refused[o.line] then offers[#offers + 1] = o end end
  local now = { phase, isAuto, isChanged, at or 0, os.time() // 60, best and best.pane .. best.tool or "", gone and #gone or 0, #offers, good or "", self.state.folder, self.state.judged or 0,
                job and (job.id or "") .. " " .. (job.from and job.from.reader.passed + job.from.reader.failed or 0) .. " " .. (os.time() - (job.at or os.time())) or "" }
  for _, c in ipairs(checks) do now[#now + 1] = c.line .. c.status .. (c.at or "") end
  for _, f in ipairs(list) do now[#now + 1] = f.id .. (f.path or "") .. (f.line or "") end
  for i, v in ipairs(now) do now[i] = tostring(v) end
  now = table.concat(now, "\0")
  if now == shown then return end
  shown = now
  self:set { phase = phase, checks = checks, failures = list, offers = offers, auto = isAuto, changed = isChanged, version = self.state.version + 1 }
  if best then self:set { agent = { pane = best.pane, tool = best.tool } } else self:clear("agent") end
end

local function fault_of(id)
  for _, list in pairs(faults) do for _, f in ipairs(list) do if f.id == id then return f end end end
end
--- The failures that are meant by their ids, or by those of their commands.
local function meant(ids)
  local out, bare = {}, {}
  if not ids then
    out = failing()
    for _, it in ipairs(commands()) do if result(it) and result(it).status ~= 0 and #(faults[it.id] or {}) == 0 then bare[#bare + 1] = it end end
  end
  for _, id in ipairs(ids or {}) do
    local f = fault_of(id)
    if f then out[#out + 1] = f
    elseif all[id] then
      for _, f in ipairs(faults[id] or {}) do out[#out + 1] = f end
      if #(faults[id] or {}) == 0 and result(all[id]) and result(all[id]).status ~= 0 then bare[#bare + 1] = all[id] end
    end
  end
  return out, bare
end
--- What an agent is told: what fails, where, why, and where all of it can be read.
local function message(list, bare)
  local out, by = {}, {}
  for _, f in ipairs(list) do by[f.check] = by[f.check] or {} table.insert(by[f.check], f) end
  for _, it in ipairs(bare) do by[it.id] = {} end
  for _, it in ipairs(commands()) do
    local its = by[it.id]
    if its then
      out[#out + 1] = (#out > 0 and "\n" or "") .. "This fails here: " .. it.line
      for i, f in ipairs(its) do
        if i > 20 then out[#out + 1] = "\nand " .. #its - 20 .. " more" break end
        local where = f.path or f.file
        out[#out + 1] = ("\n%d. %s%s"):format(i, f.suite and f.suite .. " › " or "", f.name)
        if where then out[#out + 1] = where .. (f.line and ", line " .. f.line or "") end
        for n, l in ipairs(f.more) do if n <= 12 then out[#out + 1] = l end end
      end
      if #its == 0 then
        local tail = {}
        for l in (tails[it.id] or ""):gmatch("[^\n]+") do tail[#tail + 1] = l end
        out[#out + 1] = "It ended with status " .. result(it).status .. (#tail > 0 and ". The last of what it printed:\n" .. table.concat(tail, "\n", math.max(1, #tail - 19))
          or counts[it.id] == 0 and ". It printed nothing." or "")
      end
      -- An agent goes and reads the file, which is outside of its folder, so it
      -- has to ask for that first: only where there is more in it than is said here.
      local all = counts[it.id]
      if #its > 0 or not all or all > 20 then out[#out + 1] = "\n(All that it printed: " .. log_of(it.id) .. ")" end
    end
  end
  return clean(table.concat(out, "\n"))
end

--- What a command tells whoever typed it.
local function report()
  local out = {}
  for _, it in ipairs(commands()) do
    local r = result(it)
    out[#out + 1] = ("%4s  %s"):format(it.id, it.line)
    out[#out + 1] = "      " .. (r and (r.status == 0 and "passes" or "fails") .. ", " .. (sums(r) and sums(r) .. ", " or "") .. long(r.took) .. ", " .. when(r.at) or "hasn’t run yet")
    for i, f in ipairs(r and r.status ~= 0 and faults[it.id] or {}) do
      if i > 50 then break end
      out[#out + 1] = "      " .. (f.suite and f.suite .. " › " or "") .. f.name .. (f.path and "  " .. f.path .. (f.line and ":" .. f.line or "") or "")
      if f.text then out[#out + 1] = "        " .. f.text:gsub("\n", "\n        ") end
    end
  end
  return #out > 0 and clean(table.concat(out, "\n")) or "No command is set up here. Add one: cx checks add 'npm test'"
end

--- The lines of a file around a failure, as changes with none in them.
local function source(self, f)
  local file = f.path and f.line and io.open(self.state.folder .. "/" .. f.path, "rb")
  if not file then return end
  local out, n, from = {}, 0, math.max(1, f.line - around)
  for l in file:lines() do
    n = n + 1
    if n > f.line + around or n > 200000 then break end
    if n >= from then out[#out + 1] = " " .. short(clean((l:gsub("\r$", ""))), 1000) end
  end
  file:close()
  if from + #out <= f.line then return end
  return ("@@ -%d,%d +%d,%d @@\n"):format(from, #out, from, #out) .. table.concat(out, "\n") .. "\n"
end

local function actions_of(self, f)
  local who, out = best and called(best.tool), {}
  if f.path then out[1] = { title = "Open in Neovim", icon = "code", key = "enter", call = { method = "edit", args = { id = f.id } } } end
  if who then out[#out + 1] = { title = "Give to " .. who, icon = "message", key = "cmd+enter", many = "ids", call = { method = "give", args = { ids = { f.id } } } } end
  out[#out + 1] = { title = "Copy", icon = "file", many = "ids", call = { method = "copy", args = { ids = { f.id } } } }
  return out
end
local function of_command(self, it, status)
  local out, r = {}, result(it)
  if status == "running" or status == "waiting" then out[1] = { title = "Stop", icon = "stop", key = "enter", call = { method = "stop" } }
  else out[1] = { title = r and "Run Again" or "Run", icon = r and "refresh" or "play", key = "enter", many = "ids", call = { method = "run", args = { ids = { it.id } } } } end
  if best and r and r.status ~= 0 then out[2] = { title = "Give to " .. called(best.tool), icon = "message", key = "cmd+enter", many = "ids", call = { method = "give", args = { ids = { it.id } } } } end
  out[#out + 1] = { title = "Edit", icon = "edit", into = "line", call = { method = "change", args = { id = it.id, line = it.line } } }
  out[#out + 1] = { title = "Remove", icon = "remove", key = "cmd+backspace", many = "ids", call = { method = "remove", args = { ids = { it.id } } } }
  return out
end

--- One of them, closer.
local function closer(self, id)
  local f, it = fault_of(id), all[id]
  if f then
    local text, where = source(self, f), f.path and f.path .. (f.line and ":" .. f.line or "") or f.file and name_of(f.file)
    local detail = {}
    if f.suite then detail[1] = f.suite end
    detail[#detail + 1] = where
    local why = clean(whole(f))
    local since = f.isOld and "Fails since " .. when(f.since):gsub(" ago$", "") or nil
    return { title = short(clean(f.name), 300), detail = #detail > 0 and table.concat(detail, " · ") or nil, icon = "warning", actions = actions_of(self, f),
      parts = { text and { kind = "changes", text = text, notes = { { id = "1", line = f.line, text = why, detail = since, icon = "warning" } } } or { kind = "text", text = why } } }
  end
  if not it or it.isGone then return { title = "", note = "It isn’t there any more" } end
  local isNow = job and job.id == id
  local r, text = result(it), isNow and job.from.tail() or tails[id]
  local status = isNow and "running" or nil
  return { title = it.line, icon = "terminal", actions = of_command(self, it, status),
    detail = isNow and "runs for " .. long(os.time() - job.at) or r and (r.status == 0 and "passed" or "ended with status " .. r.status) .. " · " .. long(r.took) .. " · " .. when(r.at) or nil,
    parts = text and text ~= "" and { { kind = "text", text = text } } or nil, note = isNow and "Nothing was printed yet" or r and "It printed nothing" or "It hasn’t run yet" }
end

local function seen_now(self, args)
  if args.of then return closer(self, args.of) end
  local s, rows, who, list = self.state, {}, best and called(best.tool), failing()
  if not store or not isRead then return { title = s.name, icon = "verified", note = s.problem and s.problem:gsub("^%l", string.upper) or "" } end
  local given, fresh = {}, 0
  for _, id in ipairs(s.given or {}) do given[id] = true end
  for i, f in ipairs(list) do
    if i > most then break end
    if not given[f.id] then fresh = fresh + 1 end
    rows[#rows + 1] = { id = f.id, group = f.isOld and "Still Failing" or "Failing", icon = given[f.id] and "message" or "warning", title = short(clean(f.name), 300), text = f.text and short(clean(f.text), 600) or nil,
                        detail = (f.path or f.file) and name_of(f.path or f.file) .. (f.line and ":" .. f.line or "") or nil, view = true, actions = actions_of(self, f) }
  end
  local passed, at, isBad, bad = 0, 0, false, 0
  for i, c in ipairs(s.checks) do
    local it, icon, text, detail = all[c.id], "circle", nil, nil
    local r = it and result(it)
    if r then passed, at = passed + r.passed, math.max(at, r.at) end
    if c.status == "running" then
      icon = "testing"
      if job and job.id == c.id then
        local n, total = job.from.reader.passed + job.from.reader.failed, r and r.passed + r.failed or 0
        detail = n > 0 and (total >= n and n .. " of " .. total or tostring(n)) or os.time() - job.at > 1 and long(os.time() - job.at) or nil
      end
    elseif c.status == "waiting" then detail = "next"
    elseif r then
      icon, text, detail = r.status == 0 and "check" or "warning", sums(r), long(r.took)
      if r.status ~= 0 then
        isBad, bad = true, bad + 1
        if #(faults[c.id] or {}) == 0 then
          fresh = fresh + (given[c.id] and 0 or 1)
          local said
          for l in (tails[c.id] or ""):gmatch("[^\n]+") do if l:find("%w") then said = l:match("^%s*(.-)%s*$") end end
          text = said and short(said, 300) or "It ended with status " .. r.status
        end
      end
    end
    rows[#rows + 1] = { id = c.id, group = "Commands", icon = icon, title = c.line, text = text, detail = detail, view = true, actions = it and of_command(self, it, c.status) or {} }
  end
  for _, o in ipairs(s.offers) do
    rows[#rows + 1] = { id = "offer " .. o.line, group = "Found Here", icon = "add", title = o.line, detail = o.from, mark = "Use", actions = {
      { title = "Use", icon = "add", key = "enter", call = { method = "add", args = { line = o.line, run = true } } },
      { title = "Don’t Suggest", icon = "remove", key = "cmd+backspace", call = { method = "refuse", args = { line = o.line } } } } }
  end
  local actions = {}
  local isOn = s.phase == "running"
  if #s.checks > 0 then
    if isOn then actions[1] = { title = "Stop", icon = "stop", key = "cmd+r", call = { method = "stop" } }
    elseif who and fresh > 0 and not s.changed then actions[1] = { title = "Give " .. (fresh == 1 and "It" or "All " .. fresh) .. " to " .. who, call = { method = "give" } }
    elseif s.phase == "new" or s.changed then actions[1] = { title = "Run", call = { method = "run" } } end
    if not isOn and s.phase ~= "new" then actions[#actions + 1] = { title = "Run Again", icon = "refresh", key = "cmd+r", call = { method = "run" } } end
    actions[#actions + 1] = { title = "Run When " .. (who and who:gsub("^t", "T") or "an Agent") .. " Is Done", icon = "clock", on = s.auto, call = { method = "auto", args = { on = not s.auto } } }
    if isBad and good and s.repository ~= "" then actions[#actions + 1] = { title = "Review What Changed Since It Passed", icon = "changes", call = { method = "review" } } end
  end
  if gone then actions[#actions + 1] = { title = "Put Back", icon = "undo", key = "cmd+z", call = { method = "undo" } } end
  local detail
  if isOn then detail = "running"
  elseif s.phase == "passed" or s.phase == "failed" then
    local out = { isBad and (#list > 0 and counted(#list, "failure") or bad == 1 and "1 command fails" or bad .. " commands fail") or nil }
    if passed > 0 then out[#out + 1] = passed .. " passed" elseif not isBad then out[1] = "all pass" end
    out[#out + 1] = s.changed and "changed since" or when(at)
    detail = table.concat(out, " · ")
  elseif #s.checks > 0 and s.auto then detail = "runs when " .. (who or "an agent") .. " is done" end
  return {
    title = s.name, icon = "verified", detail = detail, rows = #rows > 0 and rows or nil, actions = actions,
    choose = { call = { method = "select" }, into = "ids", at = "selected" },
    note = "Add the command that shows whether it works.\nIt runs each time " .. (who or "an agent") .. " is done",
    field = { title = #s.offers > 0 and #s.checks == 0 and "Or another command" or "Add a command, such as npm test", call = { method = "add", args = { run = true } }, into = "line" },
  }
end

--- Shows something in the block of a type that is in this tab, or in a new one
--- beside this.
local function beside(self, kind, again, args)
  local blocks, session, there = cx.block.list(), nil, nil
  local function has(t, id) return t and (t.pane == id or has(t.first, id) or has(t.second, id)) end
  for _, b in ipairs(blocks) do if b.id == self.id then session = b.session end end
  for _, tab in ipairs(session and cx.layout(session) or {}) do
    if has(tab.tree, self.id) then for _, b in ipairs(blocks) do if b.type == kind and (kind ~= "nvim" or b.state.running) and has(tab.tree, b.id) then there = b.id end end end
  end
  if there then cx.block.call(there, again, args) return there end
  return cx.block.open(kind, args, { cwd = self.state.folder, beside = session and self.id or nil })
end

local id = { "id", "text", "Its number", required = true }
local which = { "ids", "list", "The numbers of commands, or the ids of failures; all unless given" }
return {
  api = 6,
  about = "The commands that show whether something works, run when an agent is done, and what fails.",
  takes = {
    { "path", "text", "The folder, or one in it; where it is opened unless given", path = true },
    { "agent", "text", "The pane of the agent that gets what fails; one that works in the folder unless given" },
  },
  again = "go",
  kept = true,
  state = {
    { "folder", "text", "The folder", required = true },
    { "repository", "text", "Its git repository, empty when there is none", required = true },
    { "name", "text", "What it is called", required = true },
    { "phase", "text", "How it is", options = { "empty", "new", "running", "passed", "failed" }, required = true },
    { "checks", "list", "The commands, each with id, line, status (new, waiting, running, passed or failed), and of its last run at, took, passed, failed and skipped", required = true },
    { "failures", "list", "What fails, each with id, check, name, and if known suite, path, line, text and since", required = true },
    { "offers", "list", "Commands that were found here and not taken, each with line and from", required = true },
    { "auto", "flag", "Whether they run by themselves when an agent is done", required = true },
    { "changed", "flag", "Whether files have changed since they ran", required = true },
    { "judged", "number", "The end of the last turn of an agent that was looked at" },
    { "agent", "object", "Who gets what fails: pane and tool" },
    { "given", "list", "The ids of what was given to the agent since the last run" },
    { "meant", "text", "The pane it was opened for" },
    { "selected", "list", "The ids of what is selected" },
    { "problem", "text", "Why there is nothing" },
    { "version", "integer", "Another when anything has changed", required = true },
  },
  events = {
    passed = { "They ran, and none failed" },
    failed = { "They ran, and something failed", gives = { { "count", "integer", "How much", required = true } } },
  },
  open = function(self, args, back)
    local folder = args.path or self.folder
    if back then folder = self.state.folder
    else
      self:set { folder = folder, repository = "", name = name_of(folder), phase = "empty", checks = {}, failures = {}, offers = {}, auto = true, changed = false, judged = os.time(), version = 0 }
    end
    -- Opened, it shows how things are now.
    isFresh = not back
    go(self, folder, args.agent, function(why)
      if why then self:set { problem = why } end
      if why then
        local them = waiting
        waiting = {}
        for _, f in ipairs(them) do f(why) end
        return
      end
      -- It was run by this block, which has been away since.
      if going and going.by == self.id then runs:add { ["do"] = "over", at = os.time(), by = self.id, stopped = true } read() end
      recall(self, function()
        meet(self)
        publish(self)
        local beats = 0
        ui.every(0.5, function()
          beats = beats + 1
          if job and job.from then job.from.more() if beats % 2 == 0 then publish(self) end end
          if beats % 4 == 0 then watch(self) end
        end)
      end)
    end)
  end,
  close = function(self) if job then over(self, true) end end,
  methods = {
    go = { "Shows the checks of another folder", takes = { { "path", "text", "The folder, or one in it; without one it stays", path = true }, { "agent", "text", "The pane of the agent that gets what fails" } },
      run = function(self, args, done)
        if job then over(self, true) end
        go(self, args.path or self.state.folder, args.agent, function(why)
          if why then return done(nil, why) end
          recall(self, function()
            meet(self)
            publish(self)
            done {}
          end)
        end)
        return self.later
      end },
    list = { "The commands and how each went, to read", effect = "look", gives = { { "text", "text", "All of it", required = true } },
      run = ready(function() read() return { text = report() } end) },
    run = { "Runs the commands, or some of them", long = true,
      takes = { which, { "wait", "flag", "Answers only when they have ended, and fails if one of them does" } }, gives = { { "text", "text", "How they went" } },
      run = ready(function(self, args, done)
        local ids = {}
        for _, id in ipairs(args.ids or {}) do ids[#ids + 1] = known(id).id end
        if #ids == 0 then for i, it in ipairs(commands()) do ids[i] = it.id end end
        if #ids == 0 then error("no command is set up here. Add one: cx checks add 'npm test'", 0) end
        local others, isHere = open_here(self)
        if not isHere and others[1] then
          -- One that is seen runs them. Typed, a command is only there to wait.
          local ok, got = pcall(cx.block.call, others[1].id, "run", { ids = ids, wait = true })
          if not ok then error(reason(got), 0) end
          return got
        end
        local function result_of(why)
          if why then return done(nil, why) end
          for _, id in ipairs(ids) do if result(all[id]) and result(all[id]).status ~= 0 then return done(nil, "they don’t all pass\n" .. report()) end end
          done { text = report() }
        end
        if args.wait or not isHere then begin(self, ids, "user", result_of) return self.later end
        begin(self, ids, "user")
        return {}
      end) },
    stop = { "Stops what runs", run = ready(function(self)
      if job then return over(self, true) end
      if not going then error("nothing runs here", 0) end
      cx.block.call(going.by, "stop")
    end) },
    add = { "Adds a command", takes = { { "line", "text", "The command, as it is typed in a terminal", required = true }, { "run", "flag", "Runs it too" } },
      gives = { { "id", "text", "Its number", required = true }, { "row", "text", "The same" } },
      run = ready(function(self, args)
        local line = clean(args.line):match("^%s*(.-)%s*$")
        if line == "" then error("name a command, such as npm test", 0) end
        if #line > 4000 then error("that is too long for a command", 0) end
        local id
        read()
        for _, it in ipairs(commands()) do if it.line == line then id = it.id end end
        id = id or numbers[write(function() return { ["do"] = "add", line = line } end)]
        if args.run then begin(self, { id }, "user") end
        publish(self)
        return { id = id, row = id }
      end) },
    change = { "Changes a command", takes = { id, { "line", "text", "The command", required = true } },
      run = ready(function(self, args)
        local line = clean(args.line):match("^%s*(.-)%s*$")
        if line == "" then error("name a command, such as npm test", 0) end
        write(function() local it = known(args.id) return it.line ~= line and { ["do"] = "edit", id = it.id, line = line } or nil end)
        publish(self)
      end) },
    remove = { "Takes commands away", takes = { { "ids", "list", "Their numbers", required = true } },
      run = ready(function(self, args)
        write(function()
          local ids = {}
          for i, one in ipairs(args.ids) do ids[i] = known(one).id end
          return { ["do"] = "remove", ids = ids }
        end)
        publish(self)
      end) },
    undo = { "Puts back what was taken away last",
      run = ready(function(self) if not write(function() return gone and { ["do"] = "back" } or nil end) then error("there is nothing to put back", 0) end publish(self) end) },
    refuse = { "Suggests a command no longer", takes = { { "line", "text", "Which one", required = true } },
      run = ready(function(self, args) write(function() return { ["do"] = "refuse", line = args.line } end) publish(self) end) },
    auto = { "Runs them by themselves when an agent is done, or no longer", takes = { { "on", "flag", "Or no longer" } },
      run = ready(function(self, args)
        write(function() return { ["do"] = "auto", on = args.on ~= false } end)
        -- What was done before is no reason to begin now.
        self:set { judged = os.time() }
        publish(self)
      end) },
    output = { "The end of what a command printed", effect = "look", takes = { id }, gives = { { "text", "text", "It", required = true } },
      run = ready(function(_, args)
        local it = known(args.id)
        return { text = job and job.id == it.id and job.from.tail() or tails[it.id] or "" }
      end) },
    select = { "Selects rows, as a click does", takes = { { "ids", "list", "Which ones", required = true } }, run = function(self, args) self:set { selected = args.ids } end },
    give = { "Gives what fails to the agent, as one message", takes = { which, { "to", "text", "The pane of another agent" } }, gives = { { "count", "integer", "How much it was", required = true } },
      run = ready(function(self, args)
        meet(self)
        local list, bare = meant(args.ids)
        if #list + #bare == 0 then error("nothing fails", 0) end
        local who = args.to or best and best.pane
        if not who then error("no agent works here. Start one, then give it to that", 0) end
        local ok, why = pcall(cx.block.call, who, "say", { text = message(list, bare) })
        if not ok then error((reason(why):gsub("^%l", string.upper)), 0) end
        local given = self.state.given or {}
        for _, f in ipairs(list) do given[#given + 1] = f.id end
        for _, it in ipairs(bare) do given[#given + 1] = it.id end
        self:set { given = given, version = self.state.version + 1 }
        return { count = #list + #bare }
      end) },
    copy = { "Gives what fails to the clipboard", takes = { which }, gives = { { "copy", "text", "What the clipboard gets", required = true } },
      run = ready(function(_, args)
        local list, bare = meant(args.ids)
        if #list + #bare == 0 then error("nothing fails", 0) end
        return { copy = message(list, bare) }
      end) },
    edit = { "Opens the place of a failure in Neovim", takes = { { "id", "text", "Which one", required = true } }, gives = { { "pane", "text", "Neovim's pane", required = true } },
      run = ready(function(self, args)
        local f = fault_of(args.id)
        if not f or not f.path then error("its file isn’t known", 0) end
        return { pane = beside(self, "nvim", "open", { file = self.state.folder .. "/" .. f.path, line = f.line }) }
      end) },
    review = { "Shows what changed since all of it passed", gives = { { "pane", "text", "Where", required = true } },
      run = ready(function(self, _, done)
        if not good then error("it hasn’t passed here yet", 0) end
        tree(self, false, function(t)
          if not t then return done(nil, "git can’t say what is different") end
          local ok, pane = pcall(beside, self, "review", "go", { path = self.state.folder, since = good .. ".." .. t.whole, objects = runs.folder .. "/objects",
                                                                  called = "it passed", agent = best and best.pane or nil })
          if ok then done { pane = pane } else done(nil, reason(pane)) end
        end)
        return self.later
      end) },
  },
  view = function(self, args, done)
    if store and isRead or self.state.problem then return seen_now(self, args) end
    waiting[#waiting + 1] = function() done(seen_now(self, args)) end
    return self.later
  end,
}
