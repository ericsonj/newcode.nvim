-- Which exercises fit the developer, from 1 (new) to 5 (expert). Pure: results in,
-- numbers out. The rating is not used here: its losses are small on purpose, so it
-- grows too high to say what is the right size.
local M = {}

-- What the developer answers the first time: "How well do you know it?"
M.WORDS = { new = 1, little = 2, well = 3 }
M.NORMAL = 2

---Up to this level the plan of the solution is given. The exercise is the language.
M.EASY = 2

local LAST, EASIEST, HARDEST = 4, 1, 5

-- The size of an exercise. From level 3 the options of the developer are the limit.
local SIZE = { { lines = 3, words = 20, ideas = 1 }, { lines = 5, words = 30, ideas = 2 } }

---One level up after good results, one down after bad ones, or stay.
---@param average number score of the last results, from 0 to 1
---@return integer 1, 0 or -1
function M.move(average)
  if average >= 0.8 then
    return 1
  elseif average <= 0.4 then
    return -1
  end
  return 0
end

---The level of a skill. It moves with the last results, so it corrects itself when
---the AI says that a hard exercise is easy.
function M.of(results, skill, start)
  local level, last = start or M.NORMAL, {}
  for _, result in ipairs(results) do
    if result.skill == skill then
      last[#last + 1] = result.score
    end
    if #last == LAST then
      local sum = 0
      for _, score in ipairs(last) do
        sum = sum + score
      end
      local move = M.move(sum / LAST)
      level = math.min(math.max(level + move, EASIEST), HARDEST)
      -- A new level starts with no results, or it would move again at once.
      last = move == 0 and vim.list_slice(last, 2) or {}
    end
  end
  return level
end

---Does an exercise of this level show the plan of the solution, in plain words?
---@param level integer? old stories do not say one. They count as easy.
function M.shows_plan(level)
  if not level then
    return true
  end
  return level <= M.EASY
end

---What is missing in the explanation of an exercise. This is for the AI that writes it.
---@param turn table your_turn of a step
---@return string[]
function M.unclear(turn)
  local problems, plan = {}, turn.pseudo or {}
  if #(turn.given or {}) == 0 then
    problems[#problems + 1] = "has no `given`: say which values the developer can use"
  end
  if #(turn.examples or {}) < 2 then
    problems[#problems + 1] = "needs 2 `examples` or more, each with an input and its result"
  end
  if M.shows_plan(turn.level) and #plan == 0 then
    problems[#problems + 1] = "is easy, so it needs `pseudo`: the plan in plain words"
  elseif not M.shows_plan(turn.level) and #plan > 0 then
    problems[#problems + 1] = ("is level %d, so `pseudo` helps too much"):format(turn.level)
  end
  local code = vim.tbl_map(vim.trim, turn.solution)
  for _, line in ipairs(plan) do
    if vim.trim(line) ~= "" and vim.list_contains(code, vim.trim(line)) then
      problems[#problems + 1] = ("has code in `pseudo`. Say it in words: %s"):format(vim.trim(line))
    end
  end
  return problems
end

---Lines to think about. A line that only closes a block is not one.
local function lines_of(solution)
  local count = 0
  for _, line in ipairs(solution) do
    local text = vim.trim(line):gsub("^end", "")
    count = count + (text:find("[^%s%]%)};,]") and 1 or 0)
  end
  return count
end

---Is this exercise the right size? Returns the problems as texts. Without a level
---nothing is checked, because old stories do not say one.
---@param exercise table name, level?, solution?, ask?, ideas?
---@param yours integer the level of the developer
function M.fit(exercise, yours)
  local level, problems = exercise.level, {}
  if not level then
    return problems
  end
  if math.abs(level - yours) > 1 then
    problems[1] = ("%s is level %d, and the developer is at level %d"):format(exercise.name, level, yours)
  end
  local size = SIZE[level]
  local function limit(what, count, max)
    if count > max then
      problems[#problems + 1] = ("%s has %d %s. At level %d the limit is %d"):format(
        exercise.name,
        count,
        what,
        level,
        max
      )
    end
  end
  if size and exercise.solution then
    limit("lines", lines_of(exercise.solution), size.lines)
  elseif size then
    local _, words = exercise.ask:gsub("%S+", "")
    limit("words", words, size.words)
    limit("ideas", exercise.ideas, size.ideas)
  end
  return problems
end

return M
