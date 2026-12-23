-- The changes of one file, to jump from one to the next. Pure: lines in, line numbers out.
local git = require("newcode.git")

local M = {}

---@return table[] first and last line of each change, in the new file
function M.list(old, new)
  return vim.tbl_map(function(hunk)
    -- Deleted lines have no line of their own, so the line beside them counts.
    local first = math.max(hunk[3], 1)
    return { first = first, last = math.max(first, hunk[3] + hunk[4] - 1) }
  end, git.hunks(old, new))
end

---The number of the change at a line, or nil.
function M.at(list, line)
  for i, change in ipairs(list) do
    if line >= change.first and line <= change.last then
      return i
    end
  end
end

---The first change after a line, or the last one that starts before it.
---@param back boolean?
function M.next(list, line, back)
  local found
  for _, change in ipairs(list) do
    if not back and change.first > line then
      return change
    elseif back and change.first < line then
      found = change
    end
  end
  return found
end

return M
