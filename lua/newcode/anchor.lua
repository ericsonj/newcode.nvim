-- The story points at code by its text, because line numbers move.
local M = {}

---`from` can have several lines. They must follow each other in the file.
local function starts(lines, from)
  local want, found = vim.split(from, "\n", { plain = true }), {}
  for i = 1, #lines - #want + 1 do
    local same = true
    for n, text in ipairs(want) do
      if lines[i + n - 1] ~= text then
        same = false
        break
      end
    end
    if same then
      found[#found + 1] = i
    end
  end
  return found, #want
end

---First and last line of a code entry, and the last line of `from`.
---Without a match: nil and the reason.
function M.resolve(lines, entry)
  if not entry.from then
    return 1, #lines, 0
  end
  local found, count = starts(lines, entry.from)
  if #found ~= 1 then
    local text = vim.trim(entry.from):gsub("%s*\n%s*", " ")
    return nil, (#found == 0 and "not found: %s" or "found more than once: %s"):format(text)
  end
  local first, inner = found[1], found[1] + count - 1
  if not entry.to then
    return first, inner, inner
  end
  for i = inner, #lines do
    if lines[i] == entry.to then
      return first, i, inner
    end
  end
  return nil, ("end not found: %s"):format(vim.trim(entry.to))
end

---The entry for the lines first..last: the line before them, with more lines
---above it until it is unique, and the line after them.
function M.around(lines, first, last)
  if first < 2 or last >= #lines then
    return nil, "there must be a line before and after the code"
  end
  for top = first - 1, math.max(1, first - 10), -1 do
    local from = table.concat(vim.list_slice(lines, top, first - 1), "\n")
    local entry = { from = from, to = lines[last + 1] }
    if #starts(lines, from) == 1 then
      local _, stop = M.resolve(lines, entry)
      if stop ~= last + 1 then
        return nil, "choose a complete block, like the body of a function"
      end
      return entry
    end
  end
  return nil, "the lines before this code repeat in the file"
end

return M
