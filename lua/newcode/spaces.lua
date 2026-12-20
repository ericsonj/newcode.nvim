-- Finds the lines where only spaces changed, so they are not mixed with real changes.
local git = require("newcode.git")

local M = {}

---For each new line, the old line it comes from. An added line comes from none.
local function origins(hunks, total)
  local from, shift, done = {}, 0, 0
  local function same(last)
    for i = done + 1, last do
      from[i] = i + shift
    end
  end
  for _, hunk in ipairs(hunks) do
    local _, removed, start, added = unpack(hunk)
    local before = added == 0 and start or start - 1
    same(before)
    done, shift = before + added, shift + removed - added
  end
  same(total)
  return from
end

---The new lines where only spaces changed.
---@param from table<integer, integer> the old line of each new line, when spaces do not count
function M.changed(old, new, from)
  local found = {}
  for i, line in ipairs(new) do
    if from[i] and old[from[i]] ~= line then
      found[#found + 1] = i
    end
  end
  return found
end

---Look again at the changed blocks that the story does not explain, without spaces.
---@param hunks table[] every changed block of the file
---@param left table[] the blocks to look at again
---@return table[] real blocks that change more than spaces
---@return integer[] lines new lines where only spaces changed
function M.split(old, new, hunks, left)
  local loose = git.hunks(old, new, true)
  local exact_from, loose_from = origins(hunks, #new), origins(loose, #new)
  -- Both ways to compare are right, but they can disagree about which of two equal
  -- lines is new, like "}". Using both for the same lines could hide one. So the file
  -- is cut where they agree, and each part uses only one of them.
  local part, count = { [0] = 0 }, 0
  for i = 1, #new do
    if exact_from[i] and exact_from[i] == loose_from[i] then
      count = count + 1
    end
    part[i] = count
  end
  local open = {}
  for _, hunk in ipairs(left) do
    open[part[hunk[3]]] = true
  end
  local real = vim.tbl_filter(function(hunk)
    return open[part[hunk[3]]] == true
  end, loose)
  local lines = vim.tbl_filter(function(i)
    return open[part[i]] == true
  end, M.changed(old, new, loose_from))
  return real, lines
end

return M
