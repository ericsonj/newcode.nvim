-- Connects a story with the rating: which exercises it has, and what they gave you.
local help = require("newcode.help")
local level = require("newcode.level")
local profile = require("newcode.profile")
local rating = require("newcode.rating")
local record_mod = require("newcode.record")
local talk = require("newcode.talk")

local M = {}

local names =
  { php = "PHP", css = "CSS", html = "HTML", sql = "SQL", javascript = "JavaScript", typescript = "TypeScript" }

---Code has one rating for each language: strong in one can be new in another.
local function language(file)
  local name = vim.filetype.match({ filename = file }) or vim.fn.fnamemodify(file, ":e")
  return (name:gsub("react$", ""))
end

function M.code_skill(file)
  return "code/" .. language(file)
end

---Business knowledge belongs to one project. Technical knowledge goes with you.
function M.question_skill(root, question)
  return question.kind == "business" and "business/" .. root or "technical"
end

---Name of a skill on the screen: "code/lua" is "Code · Lua".
function M.label(skill)
  local code = skill:match("^code/(.+)$")
  if code then
    return "Code · " .. (names[code] or code:sub(1, 1):upper() .. code:sub(2))
  end
  local root = skill:match("^business/(.+)$")
  if root then
    return "Business · " .. vim.fs.basename(root)
  end
  return skill:sub(1, 1):upper() .. skill:sub(2)
end

---The level of the developer in a skill. The second value says if it is only a guess:
---nobody asked, and there are not enough results.
function M.level(saved, skill)
  local start = (saved.known or {})[skill]
  return level.of(saved.results, skill, start), start == nil
end

---The exercises of a page: the code you write, and the question.
---@return table[] { id, skill, level, page, turn? }
local function exercises(S, page)
  local list, step = {}, page.step
  -- Without checks nothing can say if the code is right, so it is not measured.
  if step and record_mod.tests(step) then
    list[#list + 1] = {
      id = "turn:" .. step.id,
      skill = M.code_skill(step.code[1].file),
      level = step.your_turn.level or level.NORMAL,
      page = page,
      turn = true,
    }
  end
  local question = talk.question(S, page)
  if question then
    list[#list + 1] = {
      id = step and "question:" .. step.id or "final",
      skill = M.question_skill(S.root, question),
      level = question.level or level.NORMAL,
      page = page,
    }
  end
  return list
end

local function key(S, id)
  return ("%s#%s#%s"):format(S.root, S.story.id, id)
end

---The result of an exercise, or nil when it is not solved or cannot be measured.
---@return table? result score
---@return boolean? wrong the developer says that the AI compared badly
local function measure(S, exercise)
  if exercise.turn then
    local turn = S.record.turns[exercise.page.step.id]
    local yours = turn and turn.passed and turn.written_by ~= "ai"
    return yours and { score = rating.score_turn(turn, exercise.level) } or nil
  end
  local entry = talk.answer(S, exercise.page)
  if not entry or entry.compared_by ~= "ai" or not entry.first_found then
    return nil
  elseif entry.ai_is_wrong then
    return nil, true
  end
  local total = #talk.question(S, exercise.page).ideas
  return { score = rating.score_question(entry.first_found, entry.best_found, total) }
end

local function keep(S, saved, err)
  if saved then
    S.profile = saved
  elseif not S.profile_error then
    S.profile_error = true -- say it once, it is not worth more
    vim.notify("newcode: " .. tostring(err), vim.log.levels.WARN)
  end
end

local function put(S, exercise, result)
  result.key, result.skill, result.level = key(S, exercise.id), exercise.skill, exercise.level
  result.at = os.date("!%Y-%m-%dT%H:%M:%SZ")
  keep(S, profile.put(result))
end

function M.open(S)
  if S.game then
    keep(S, profile.load())
    S.profile_before = S.profile
  end
end

---Something on this page changed: save what is solved now.
function M.sync(S, page)
  if not S.game then
    return
  end
  for _, exercise in ipairs(exercises(S, page)) do
    local result, wrong = measure(S, exercise)
    if result then
      put(S, exercise, result)
    elseif wrong then
      keep(S, profile.drop(key(S, exercise.id)))
    end
  end
end

---What an exercise changed in your rating, or nil.
---@return table? { label, rating, change } whole numbers
function M.result(S, id)
  if not S.game or not S.profile then
    return nil
  end
  local _, changes = rating.replay(S.profile.results, S.profile.known)
  local found = changes[key(S, id)]
  if not found then
    return nil
  end
  local after = math.floor(found.rating + 0.5)
  local before = math.floor(found.rating - found.change + 0.5)
  return { label = M.label(found.skill), rating = after, change = after - before }
end

---The story is approved: what you did not solve counts now, because until here you
---could still try. Returns a text with what this story gave you.
function M.approve(S)
  if not S.game then
    return ""
  end
  local parts, skills = {}, {}
  for _, page in ipairs(S.pages) do
    for _, exercise in ipairs(exercises(S, page)) do
      skills[exercise.skill] = true
      local result, wrong = measure(S, exercise)
      local entry = not exercise.turn and talk.answer(S, page)
      -- You answered, but the AI did not compare it. That is not a skip.
      if not result and not wrong and not entry then
        local turn = exercise.turn and S.record.turns[page.step.id] or {}
        local skipped = not help.has_tried(turn) or nil
        result = { score = turn.written_by == "ai" and rating.score_turn(turn) or 0, skipped = skipped }
      end
      if result then
        put(S, exercise, result)
        local got = M.result(S, exercise.id)
        parts[#parts + 1] = got and ("%s %d (%+d)"):format(got.label, got.rating, got.change) or nil
      end
    end
  end
  local text = #parts > 0 and ". Rating: " .. table.concat(parts, ", ") or ""
  for skill in vim.spairs(S.profile_before and S.profile and skills or {}) do
    local before, now = M.level(S.profile_before, skill), M.level(S.profile, skill)
    if now ~= before then
      text = ("%s. Next story: %s goes %s to level %d"):format(
        text,
        M.label(skill),
        now > before and "up" or "down",
        now
      )
    end
  end
  return text
end

return M
