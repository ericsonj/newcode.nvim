-- Names in the text of a step, like `isBlocked()`, become links to the code of that step.
local anchor = require("newcode.anchor")

local M = {}

-- A name right after one of these words is probably defined there.
local defines = {}
for word in ("function def func fn class interface trait struct enum type const let var val local module"):gmatch("%a+") do
  defines[word] = true
end

---The name to search: "M.change(a, b)" is "change". Nil if it is not a name.
local function name_of(text)
  local path = text:gsub("%(.*%)$", ""):gsub("%->", ".")
  return path:match("^[%a_$][%w_$.:\\]*$") and path:match("([%a_$][%w_$]*)$")
end

---Is the name in this line, as a whole word? The second value: is it defined there?
local function look(line, name)
  local at, found, defined = 1, false, false
  while true do
    local first, last = line:find(name, at, true)
    if not first then
      return found, defined
    end
    if not line:sub(first - 1, first - 1):match("[%w_]") and not line:sub(last + 1, last + 1):match("[%w_]") then
      found = true
      local before = line:sub(1, first - 1):match("(%a+)%s+[%w_$.:]*$")
      defined = defined or defines[before] == true
    end
    at = last + 1
  end
end

---The one place that a name means, or nil when it is not clear. A wrong link is worse
---than no link.
---@param defined table[] places where the name is defined
---@param all table[] every place with the name, these ones too
function M.choose(defined, all)
  if #defined == 1 then
    return defined[1]
  elseif #all == 1 then
    return all[1]
  end
end

---Where a text between ` ` goes: a name in the code of the step, or one of its files.
---@param lines_of fun(entry: table): string[]
---@return table? place entry, lnum? (without it: the start of the entry)
function M.find(step, text, lines_of)
  for _, entry in ipairs(step.code) do
    if text == entry.file or text == vim.fs.basename(entry.file) then
      return { entry = entry }
    end
  end
  local name = name_of(text)
  if not name then
    return nil
  end
  local defined, all, seen = {}, {}, {}
  for _, entry in ipairs(step.code) do
    local lines = entry.side ~= "old" and lines_of(entry) or {}
    local first, last = anchor.resolve(lines, entry)
    for i = first or 1, first and last or 0 do
      local id = entry.file .. ":" .. i
      local found, is_definition = look(lines[i], name)
      -- Two entries can share lines. That is still one place.
      if found and not seen[id] then
        seen[id] = true
        local place = { entry = entry, lnum = i }
        all[#all + 1] = place
        defined[#defined + 1] = is_definition and place or nil
      end
    end
  end
  return M.choose(defined, all)
end

return M
