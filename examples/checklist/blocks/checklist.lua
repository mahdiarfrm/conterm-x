-- Things to do, beside the shell they are about. It needs nothing outside of
-- itself: the state of a block is kept by the server.
local function without(items, id)
  local out = {}
  for _, t in ipairs(items) do if t.id ~= id then out[#out + 1] = t end end
  return out
end

return {
  api = 1,
  about = "A list of things to do",
  state = {
    { "items", "list", "Each with id, text and done", required = true },
    { "last", "integer", "The last id given", required = true },
  },
  events = { finished = { "Everything on the list is done" } },
  methods = {
    add = {
      "Add something to do",
      takes = { { "text", "text", "What", required = true } },
      gives = { { "id", "text", "Its id", required = true } },
      run = function(self, args)
        local id = tostring(self.state.last + 1)
        local items = { table.unpack(self.state.items) }
        items[#items + 1] = { id = id, text = args.text, done = false }
        self:set { items = items, last = self.state.last + 1 }
        return { id = id }
      end,
    },
    toggle = {
      "Mark one as done, or as not done",
      takes = { { "id", "text", "Its id", required = true } },
      run = function(self, args)
        local items, left, found = {}, 0, false
        for i, t in ipairs(self.state.items) do
          local done = t.done
          if t.id == args.id then done, found = not done, true end
          items[i] = { id = t.id, text = t.text, done = done }
          if not done then left = left + 1 end
        end
        if not found then error("there is no " .. args.id, 0) end
        self:set { items = items }
        if left == 0 then self:tell("finished") end
      end,
    },
    remove = {
      "Take one off the list",
      takes = { { "id", "text", "Its id", required = true } },
      run = function(self, args) self:set { items = without(self.state.items, args.id) } end,
    },
  },
  open = function(self, _, again)
    if not again then self:set { items = {}, last = 0 } end
  end,
  view = function(self)
    local rows, left = {}, 0
    for i, t in ipairs(self.state.items) do
      if not t.done then left = left + 1 end
      rows[i] = {
        id = t.id, title = t.text, icon = t.done and "check" or nil, detail = t.done and "done" or nil,
        call = { method = "toggle", args = { id = t.id } },
        actions = { { title = "Remove", icon = "remove", call = { method = "remove", args = { id = t.id } } } },
      }
    end
    return {
      title = "To Do", icon = "check", detail = #rows > 0 and left .. " left" or nil,
      note = #rows == 0 and "Nothing to do yet." or nil,
      parts = {
        { kind = "field", title = "Something to do", into = "text", call = { method = "add" } },
        { kind = "rows", rows = rows },
      },
    }
  end,
}
