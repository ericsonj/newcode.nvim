-- The learning ELO. Pure: numbers in, numbers out. It knows no files and no screen.
--
-- You play against exercises. Solving one that is hard for you gives many points, an
-- easy one gives few. The level of an exercise says how strong it is.
local help = require("newcode.help")

local M = {}

M.LEVELS = { 800, 1000, 1200, 1400, 1600 }
M.START = 1000

-- The first results of a skill move the rating more, because we know little about you.
local FAST, SLOW, FAST_RESULTS = 32, 16, 10

---A loss is made smaller, so that trying is always better than skipping.
---@param loss number below zero
---@param skipped boolean
local function soften(loss, skipped)
  if skipped then
    return loss / 4
  end
  return loss / 8
end

---How much one result changes a rating.
---@param you number the rating before
---@param result table level (1 to 5), score (0 to 1), skipped?
---@param count number results of this skill before this one
function M.change(you, result, count)
  -- The score that somebody with your rating gets on average.
  local expected = 1 / (1 + 10 ^ ((M.LEVELS[result.level] - you) / 400))
  local change = (count < FAST_RESULTS and FAST or SLOW) * (result.score - expected)
  if change < 0 then
    return soften(change, result.skipped == true)
  end
  return change
end

---Score of code that you wrote. Failed runs do not count: they are tries. At level 1
---the gaps are the normal way to start, so they cost nothing.
function M.score_turn(turn, level)
  local hints = tonumber(turn.hints) or 0
  if turn.written_by == "ai" then
    return help.has_tried(turn) and 0.2 or 0
  elseif turn.help == "gaps" and level ~= 1 then
    return 0.6
  elseif hints > 1 then
    return 0.8
  end
  return hints == 1 and 0.9 or 1
end

---Score of an answer. The first one counts complete, and what you improve later counts
---three quarters. So a right first answer gives most, and not giving up gives a lot.
function M.score_question(first, best, total)
  return (first + (best - first) * 0.75) / total
end

---The ratings, from all the results in order. Nothing else is saved, so a result can
---be replaced and everything after it is right again.
---@param known? table { [skill] = level } what the developer said at the start
---@return table skills { [skill] = { rating, count } }
---@return table changes { [key of a result] = { skill, rating, change } }
function M.replay(results, known)
  local skills, changes = {}, {}
  for _, result in ipairs(results) do
    local start = M.LEVELS[(known or {})[result.skill]] or M.START
    local skill = skills[result.skill] or { rating = start, count = 0 }
    skills[result.skill] = skill
    local change = M.change(skill.rating, result, skill.count)
    skill.rating, skill.count = skill.rating + change, skill.count + 1
    changes[result.key] = { skill = result.skill, rating = skill.rating, change = change }
  end
  return skills, changes
end

return M
