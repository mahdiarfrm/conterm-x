import CLua
import CxCore
import Foundation

/// A value on its way into or out of Lua.
enum LuaValue: Decodable {
    case null, bool(Bool), int(Int), number(Double), string(String), list([LuaValue]), table([String: LuaValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([LuaValue].self) { self = .list(v) }
        else { self = .table(try c.decode([String: LuaValue].self)) }
    }

    /// What `--json` would have printed.
    init<T: Encodable>(encoding v: T) throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        self = try JSONDecoder().decode(LuaValue.self, from: e.encode(v))
    }

    var string: String? {
        switch self {
        case .string(let s): s
        case .int(let i): String(i)
        case .number(let d): String(d)
        default: nil
        }
    }
    var number: Double? {
        switch self {
        case .int(let i): Double(i)
        case .number(let d): d
        default: nil
        }
    }
    var line: Int? { number.flatMap { Int(exactly: $0.rounded(.towardZero)) } }
    var isTrue: Bool {
        switch self { case .null, .bool(false): false; default: true }
    }
    subscript(_ key: String) -> LuaValue? {
        if case .table(let t) = self { t[key] } else { nil }
    }
    var list: [LuaValue] {
        if case .list(let l) = self { l } else { [] }
    }

    func push(_ L: OpaquePointer) {
        luaL_checkstack(L, 4, nil)
        switch self {
        case .null: lua_pushnil(L)
        case .bool(let b): lua_pushboolean(L, b ? 1 : 0)
        case .int(let i): lua_pushinteger(L, lua_Integer(i))
        case .number(let d): lua_pushnumber(L, d)
        case .string(let s):
            let b = Array(s.utf8)
            b.withUnsafeBytes { _ = lua_pushlstring(L, $0.baseAddress?.assumingMemoryBound(to: CChar.self), b.count) }
        case .list(let l):
            cxlua_newtable(L)
            for (i, v) in l.enumerated() { v.push(L); lua_rawseti(L, -2, lua_Integer(i + 1)) }
        case .table(let t):
            cxlua_newtable(L)
            for (k, v) in t { LuaValue.string(k).push(L); v.push(L); lua_rawset(L, -3) }
        }
    }

    /// Functions and the like are left out, and so is what is nested too deep,
    /// for a table may hold itself. The deepest that is meant is a list in the
    /// call of an action, of a row, of a part of a view.
    init(_ L: OpaquePointer, at index: Int32, depth: Int = 0) {
        switch lua_type(L, index) {
        case LUA_TBOOLEAN: self = .bool(lua_toboolean(L, index) != 0)
        case LUA_TNUMBER:
            self = lua_isinteger(L, index) != 0 ? .int(Int(lua_tointegerx(L, index, nil))) : .number(lua_tonumberx(L, index, nil))
        case LUA_TSTRING: self = .string(LuaValue.text(L, index))
        case LUA_TTABLE where depth < 12:
            luaL_checkstack(L, 4, nil)
            let at = lua_absindex(L, index), count = lua_rawlen(L, at)
            if count > 0 {
                self = .list((1...count).map {
                    lua_rawgeti(L, at, lua_Integer($0))
                    defer { cxlua_pop(L, 1) }
                    return LuaValue(L, at: -1, depth: depth + 1)
                })
                return
            }
            var t: [String: LuaValue] = [:]
            lua_pushnil(L)
            while lua_next(L, at) != 0 {
                // Only a string may be read as one: reading a number changes the key.
                if lua_type(L, -2) == LUA_TSTRING { t[LuaValue.text(L, -2)] = LuaValue(L, at: -1, depth: depth + 1) }
                cxlua_pop(L, 1)
            }
            self = .table(t)
        default: self = .null
        }
    }

    static func text(_ L: OpaquePointer, _ index: Int32) -> String {
        var n = 0
        guard let p = lua_tolstring(L, index, &n) else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: p, count: n), as: UTF8.self)
    }
}

struct LuaFailure: Error { var text: String }

/// One Lua state with the `cx` table in it.
final class LuaEngine {
    private let L: OpaquePointer
    /// Where the prelude's own functions are kept.
    private var prelude: Int32 = 0
    private var serve: Int32 = 0

    /// `host`: the machine `cx` means when a script doesn't say.
    init(host: String? = nil) throws {
        L = luaL_newstate()
        luaL_openlibs(L)
        guard luaL_loadstring(L, luaPrelude) == LUA_OK else { throw LuaFailure(text: LuaValue.text(L, -1)) }
        Self.pushPrimitive(L)
        (host.map { .string($0) } ?? LuaValue.null).push(L)
        try call(args: 2, results: 1)
        prelude = luaL_ref(L, cxlua_registry())
        guard luaL_loadstring(L, luaUI) == LUA_OK else { throw LuaFailure(text: LuaValue.text(L, -1)) }
        Self.pushPrimitive(L)
        lua_getglobal(L, "cx")
        pushPrelude("isLoading")
        try call(args: 3, results: 1)
        serve = luaL_ref(L, cxlua_registry())
    }

    /// Takes from Lua what `grant` doesn't give. Before the file is read, and
    /// for good.
    private func limit(to file: String) throws {
        guard let grant = PluginGrant.of(file) else { return }
        LuaCommands.shared.grant = grant
        guard !grant.has(.run) else { return }
        guard luaL_loadstring(L, luaLimits) == LUA_OK else { throw LuaFailure(text: LuaValue.text(L, -1)) }
        LuaValue.string((file as NSString).deletingLastPathComponent).push(L)
        LuaValue.bool(grant.has(.read)).push(L)
        LuaValue.string(grant.name).push(L)
        try call(args: 3, results: 0)
    }

    /// Runs a file that says what a block is, for as long as the block is there.
    func serve(file: String, type: String) throws {
        try limit(to: file)
        lua_rawgeti(L, cxlua_registry(), lua_Integer(serve))
        guard cxlua_loadfile(L, file) == LUA_OK else { throw LuaFailure(text: LuaValue.text(L, -1)) }
        try call(args: 0, results: 1)
        LuaValue.string(type).push(L)
        try call(args: 2, results: 0)
    }
    deinit { lua_close(L) }

    /// Never raises an error itself: that would jump over Swift's frames.
    private static func pushPrimitive(_ L: OpaquePointer) {
        cxlua_pushfunction(L) { L in
            guard let L else { return 0 }
            let r = LuaCommands.shared.perform(LuaValue(L, at: 2).string ?? "", LuaValue(L, at: 3), on: LuaValue(L, at: 1).string)
            lua_settop(L, 0)
            switch r {
            case .success(let v): lua_pushboolean(L, 1); v.push(L)
            case .failure(let e): lua_pushboolean(L, 0); LuaValue.string(e.text).push(L)
            }
            return 2
        }
    }

    private func call(args: Int32, results: Int32) throws {
        guard cxlua_pcall(L, args, results, 0) == LUA_OK else {
            let text = lua_type(L, -1) == LUA_TSTRING ? LuaValue.text(L, -1) : String(cString: luaL_tolstring(L, -1, nil))
            lua_settop(L, 0)
            throw LuaFailure(text: text)
        }
    }

    private func pushPrelude(_ name: String) {
        lua_rawgeti(L, cxlua_registry(), lua_Integer(prelude))
        lua_getfield(L, -1, name)
        lua_rotate(L, -2, 1)
        cxlua_pop(L, 1)
    }

    /// Runs a file or a line of code. What it returns, if a number, is the
    /// exit status.
    func run(file: String? = nil, code: String? = nil, arguments: [String]) throws -> Int32 {
        if let file { try limit(to: file) }
        LuaValue.list(arguments.map { .string($0) }).push(L)
        LuaValue.string(file ?? "-e").push(L)
        lua_rawseti(L, -2, 0)
        lua_setglobal(L, "arg")
        let rc = file.map { cxlua_loadfile(L, $0) } ?? code!.withCString { luaL_loadbufferx(L, $0, strlen($0), "=-e", "t") }
        guard rc == LUA_OK else { throw LuaFailure(text: LuaValue.text(L, -1)) }
        luaL_checkstack(L, Int32(arguments.count) + 4, nil)
        for a in arguments { LuaValue.string(a).push(L) }
        try call(args: Int32(arguments.count), results: 1)
        defer { cxlua_pop(L, 1) }
        return LuaValue(L, at: -1).number.map { Int32(truncatingIfNeeded: Int($0)) } ?? 0
    }

    /// Reads init.lua: its actions and keys are noted, none is run.
    func configure(file: String) throws -> CxConfig {
        pushPrelude("configure"); lua_pushboolean(L, 1)
        LuaValue.string((file as NSString).deletingLastPathComponent).push(L)
        try call(args: 2, results: 0)
        guard cxlua_loadfile(L, file) == LUA_OK else { throw LuaFailure(text: LuaValue.text(L, -1)) }
        try call(args: 0, results: 0)
        pushPrelude("configure"); lua_pushboolean(L, 0)
        try call(args: 1, results: 0)
        pushPrelude("config")
        try call(args: 0, results: 1)
        let v = LuaValue(L, at: -1)
        cxlua_pop(L, 1)
        var c = CxConfig()
        for a in v["actions"]?.list ?? [] {
            c.actions.append(CxConfig.Action(name: a["name"]?.string ?? "", icon: a["icon"]?.string, detail: a["detail"]?.string,
                                             hidden: a["hidden"]?.isTrue == true ? true : nil))
        }
        for k in v["keys"]?.list ?? [] {
            c.keys.append(CxConfig.Key(keys: k["keys"]?.string ?? "", action: k["action"]?.string ?? "",
                                       mode: k["mode"]?.string, line: k["line"]?.line))
        }
        c.modes = (v["modes"]?.list ?? []).compactMap(\.string)
        c.problems = (v["problems"]?.list ?? []).map { CxConfig.Problem(line: $0["line"]?.line, text: $0["text"]?.string ?? "") }
        return c
    }

    /// Runs an action that `configure` noted.
    func run(action: String, context: [String: LuaValue]) throws {
        pushPrelude("action"); LuaValue.string(action).push(L)
        try call(args: 1, results: 1)
        guard lua_type(L, -1) == LUA_TFUNCTION else { throw LuaFailure(text: "there is no action “\(action)” in init.lua") }
        LuaValue.table(context).push(L)
        try call(args: 1, results: 0)
    }
}
