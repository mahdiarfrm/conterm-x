/// Run before the file of an installed plugin that may not run commands: takes
/// away what reaches outside of Lua. The tables themselves are changed, since
/// `package.loaded` leads to them too.
let luaLimits = #"""
local folder, may_read, name = ...
local loadfile, load, open, type = loadfile, load, io.open, type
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
    return f:lines(...)
  end
end

-- Compiled code can reach outside of Lua, and debug into what is kept from it.
_G.load = function(chunk, title, _, ...) return load(chunk, title, "t", ...) end
_G.loadfile, _G.dofile, _G.debug = nil, nil, nil
local loaded = {}
for _, k in ipairs { "string", "table", "math", "utf8", "coroutine" } do loaded[k] = _G[k] end
_G.package = nil

-- Only what lies beside the file, and only as text.
_G.require = function(module)
  if type(module) ~= "string" or not module:find("^[%w_-][%w_.-]*$") or module:find("..", 1, true) then error("require: “" .. tostring(module) .. "” is no name of a module", 2) end
  if loaded[module] ~= nil then return loaded[module] end
  local f, why = loadfile(folder .. "/" .. module:gsub("%.", "/") .. ".lua", "t")
  if not f then error(why, 2) end
  local v = f(module)
  if v == nil then v = true end
  loaded[module] = v
  return v
end
"""#
