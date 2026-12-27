// The parts of Lua's C API that are macros, as functions Swift can call, and a
// call into Swift that can raise an error. (Not part of Lua.)
#ifndef cxlua_h
#define cxlua_h
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

static inline void cxlua_pop(lua_State *L, int n) { lua_settop(L, -n - 1); }
static inline int cxlua_pcall(lua_State *L, int args, int results, int handler) {
    return lua_pcallk(L, args, results, handler, 0, NULL);
}
// Text only: compiled code isn't checked by Lua and can reach outside of it.
static inline int cxlua_loadfile(lua_State *L, const char *path) { return luaL_loadfilex(L, path, "t"); }
static inline void cxlua_pushfunction(lua_State *L, lua_CFunction f) { lua_pushcclosure(L, f, 0); }
static inline void cxlua_newtable(lua_State *L) { lua_createtable(L, 0, 0); }
static inline int cxlua_registry(void) { return LUA_REGISTRYINDEX; }

#endif
