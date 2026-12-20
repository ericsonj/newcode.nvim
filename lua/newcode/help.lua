-- The help ladder of "your turn": your own code, hints, gaps, the AI version.
-- Help grows only when you ask for it. Pure: the view changes the file.
local M = {}

---How much help was used so far.
---@return string rung "body", "hints", "gaps" or "ai"
---@return number hints how many hints are shown
function M.used(turn)
  return turn and turn.help or "body", turn and tonumber(turn.hints) or 0
end

---True if this code is a try of the developer, right or wrong.
---@param body string what is now between the first and the last line of the function
function M.is_try(your_turn, body)
  local has_code = body:find("%S") ~= nil
  local has_stub = your_turn.stub ~= nil and body:find(your_turn.stub, 1, true) ~= nil
  local has_gap = body:find("_%d_") ~= nil
  return has_code and not has_stub and not has_gap
end

---True if the developer ran code of their own at least once. Old records have no tries.
function M.has_tried(turn)
  return turn ~= nil and (tonumber(turn.tries or turn.failed_runs) or 0) > 0
end

---The next step of the ladder, or nil at the end. The AI version is locked until the
---first try, because reading an answer teaches little before you looked for it.
---@return table? { rung, hints, text, locked? }
function M.next(step, turn)
  local your_turn = step.your_turn
  local rung, shown = M.used(turn)
  local total, gaps = #(your_turn.hints or {}), #(your_turn.gaps or {})
  if (rung == "body" or rung == "hints") and shown < total then
    return { rung = "hints", hints = shown + 1, text = ("shows hint %d of %d"):format(shown + 1, total) }
  elseif (rung == "body" or rung == "hints") and gaps > 0 then
    return {
      rung = "gaps",
      hints = shown,
      text = ("replaces your code with the AI version, with %d gap%s to fill"):format(gaps, gaps == 1 and "" or "s"),
    }
  elseif rung ~= "ai" then
    local checks = your_turn.checks
    -- Without checks nothing runs, so the plugin cannot see a try.
    if checks and #checks.tests > 0 and not M.has_tried(turn) then
      return {
        rung = "ai",
        hints = shown,
        locked = true,
        text = "opens after one try. Write something and save, right or wrong",
      }
    end
    return { rung = "ai", hints = shown, text = "lets the AI write it. The record says it is not yours" }
  end
end

---Gaps in the order they have in the code, with the mark that stands in the file.
function M.gaps(your_turn)
  local text, list = table.concat(your_turn.solution, "\n"), {}
  for _, gap in ipairs(your_turn.gaps or {}) do
    local first, last = text:find(gap.find, 1, true)
    if first then
      list[#list + 1] = { first = first, last = last, ask = gap.ask }
    end
  end
  table.sort(list, function(a, b)
    return a.first < b.first
  end)
  for i, gap in ipairs(list) do
    gap.mark = ("_%d_"):format(i)
  end
  return list, text
end

---The solution as a snippet: <Tab> jumps from gap to gap.
function M.snippet(your_turn)
  local gaps, text = M.gaps(your_turn)
  local function escape(part)
    return (part:gsub("[\\$}]", "\\%0"))
  end
  local out, at = "", 1
  for i, gap in ipairs(gaps) do
    if gap.first >= at then
      out = out .. escape(text:sub(at, gap.first - 1)) .. ("${%d:%s}"):format(i, gap.mark)
      at = gap.last + 1
    end
  end
  return out .. escape(text:sub(at))
end

return M
