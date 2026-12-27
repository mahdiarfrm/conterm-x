/// Run before the file of an installed plugin that may not run commands: takes
/// away what reaches outside of Lua. The tables themselves are changed, since
/// `package.loaded` leads to them too.
///
/// The plugin can replace every global and every function in a table, so what
/// decides here uses only locals and calls no methods.
let luaLimits = #"""
local folder, may_read, name = ...
local loadfile, load, open, type, error, tostring = loadfile, load, io.open, type, error, tostring
local find, gsub, select = string.find, string.gsub, select
local out, files = io.stdout, getmetatable(io.stdout).__index
local put, lines = files.write, files.lines
local function no(what, need) return function() error(what .. ": the plugin " .. name .. " was not allowed this (" .. need .. ")", 2) end end

for _, k in ipairs { "execute", "getenv", "remove", "rename", "setlocale", "tmpname" } do os[k] = no("os." .. k, "run") end
for _, k in ipairs { "popen", "tmpfile", "output" } do io[k] = no("io." .. k, "run") end
for _, k in ipairs { "open", "lines", "input" } do io[k] = no("io." .. k, "read") end
if may_read then
  io.open = function(path, mode)
    if mode ~= nil and mode ~= "r" and mode ~= "rb" then error("io.open: the plugin " .. name .. " may only read (run)", 2) end
    return open(path, mode)
  end
  io.lines = function(path, ...)
    local f, why = open(path, "r")
    if not f then error(why, 2) end
    return lines(f, ...)
  end
end

-- A terminal does what is printed on it: it sets the clipboard, and notes
-- commands for later. Of all that, a plugin may have only colours.
local function clean(s)
  return (gsub(s, "(\27?)([^\27]*)", function(esc, rest)
    if esc ~= "" and not find(rest, "^%[[%d;:]*m") then esc = "" end
    rest = gsub(rest, "[\0-\8\11\12\14-\31\127]", "?")
    rest = gsub(rest, "\194[\128-\159]", "?")
    return esc .. gsub(rest, "\194$", "?")
  end))
end
files.write = function(f, ...)
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    local r, why = put(f, type(v) == "string" and clean(v) or v)
    if not r then return r, why end
  end
  return f
end
io.write = function(...) return files.write(out, ...) end
print = function(...)
  for i = 1, select("#", ...) do
    if i > 1 then put(out, "\t") end
    put(out, clean(tostring((select(i, ...)))))
  end
  put(out, "\n")
end

-- Compiled code can reach outside of Lua, and debug into what is kept from it.
_G.load = function(chunk, title, _, ...) return load(chunk, title, "t", ...) end
_G.loadfile, _G.dofile, _G.debug = nil, nil, nil
local loaded = {}
for _, k in ipairs { "string", "table", "math", "utf8", "coroutine" } do loaded[k] = _G[k] end
_G.package = nil

-- Only what lies beside the file, and only as text.
_G.require = function(module)
  if type(module) ~= "string" or not find(module, "^[%w_-][%w_.-]*$") or find(module, "..", 1, true) then
    error("require: “" .. tostring(module) .. "” is no name of a module", 2)
  end
  if loaded[module] ~= nil then return loaded[module] end
  local f, why = loadfile(folder .. "/" .. gsub(module, "%.", "/") .. ".lua", "t")
  if not f then error(why, 2) end
  local v = f(module)
  if v == nil then v = true end
  loaded[module] = v
  return v
end
"""#
