-- :Newcode progress: your skills, your last results, your cards, and what you did in
-- this project. Pure: it builds lines, the view shows them.
local cards = require("newcode.cards")
local game = require("newcode.game")
local panel = require("newcode.panel")
local rating = require("newcode.rating")

local M = {}

M.WIDTH = 72
M.LAST = 10

---Text and spaces up to a width. "·" and accents are one column, backticks none.
local function pad(text, width)
  return text .. (" "):rep(math.max(1, width - vim.fn.strdisplaywidth((text:gsub("`", "")))))
end

---The change of a rating in whole points, like in the story.
local function change_of(found)
  local after = math.floor(found.rating + 0.5)
  local change = after - math.floor(found.rating - found.change + 0.5)
  if change == 0 then
    return "no change", "NewcodeMuted"
  end
  return ("%s %+d"):format(change > 0 and "▲" or "▼", change), change > 0 and "NewcodeDone" or "NewcodeWarn"
end

local function skills(page, saved)
  local all, list = rating.replay(saved.results, saved.known), {}
  for skill, start in pairs(saved.known or {}) do
    all[skill] = all[skill] or { rating = rating.LEVELS[start], count = 0 }
  end
  for skill, value in pairs(all) do
    list[#list + 1] = { skill = skill, label = game.label(skill), rating = value.rating, count = value.count }
  end
  table.sort(list, function(a, b)
    return a.label < b.label
  end)
  page:heading("Skills")
  if #list == 0 then
    page:add({ { "Nothing yet. Solve an exercise in a story.", "NewcodeMuted" } })
  end
  for _, item in ipairs(list) do
    local level, guess = game.level(saved, item.skill)
    page:add({
      { pad(item.label, 31) },
      { pad(tostring(math.floor(item.rating + 0.5)), 7), "NewcodeStrong" },
      { ("level %d"):format(level) },
      -- Nobody asked, and 4 results are not there yet to move the level.
      { guess and item.count < 4 and ", a guess" or "", "NewcodeMuted" },
    })
  end
end

---"levels · code" from the key of a result.
local function exercise_of(key)
  local story, exercise = key:match("([^#]+)#([^#]+)$")
  if not story then
    return key
  end
  return story .. " · " .. (exercise == "final" and "final" or exercise:match("^turn:") and "code" or "question")
end

---The day of a saved moment, in your time zone. It is saved in UTC.
local function day_of(at)
  local year, month, day, hour, min, sec = (at or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not year then
    return ""
  end
  -- os.time() reads the table as local time, so add the difference to UTC.
  local time = os.time({ year = year, month = month, day = day, hour = hour, min = min, sec = sec })
  return os.date("%m-%d", time + os.time() - os.time(os.date("!*t")))
end

local function results(page, saved)
  local _, changes = rating.replay(saved.results, saved.known)
  local list = {}
  for i, result in ipairs(saved.results) do
    list[#list + 1] = { result = result, index = i }
  end
  table.sort(list, function(a, b)
    local at_a, at_b = a.result.at or "", b.result.at or ""
    return at_a == at_b and a.index > b.index or at_a > at_b
  end)
  if #list > 0 then
    page:heading("Last results")
  end
  for i = 1, math.min(M.LAST, #list) do
    local result = list[i].result
    local text, hl = change_of(changes[result.key])
    page:add({
      { pad(day_of(result.at), 7), "NewcodeMuted" },
      { pad(game.label(result.skill), 24) },
      { pad(exercise_of(result.key), 28), "NewcodeMuted", raw = true },
      { text, hl },
      { result.skipped and "  skipped" or "", "NewcodeWarn" },
    })
  end
end

local function collection(page, saved, today)
  local list, gold, back = saved.cards or {}, 0, 0
  for _, card in ipairs(list) do
    gold = gold + (card.gold and 1 or 0)
    back = back + (cards.can_return(card) and cards.due(card) <= today and 1 or 0)
  end
  if #list == 0 then
    return
  end
  local heading = ("Cards  %d, %d gold"):format(#list, gold)
  page:heading(
    back > 0 and ("%s. %d come%s back in your next story"):format(heading, back, back == 1 and "s" or "") or heading
  )
  -- The newest first: the collection only grows.
  for i = #list, 1, -1 do
    local card = list[i]
    local when = ""
    if cards.can_return(card) then
      local due = cards.due(card)
      when = due <= today and "next story" or "back " .. due:sub(6, 10)
    end
    page:add({
      { card.gold and "★ " or "■ ", card.gold and "NewcodeGold" or "NewcodeHeading" },
      { pad(card.title, 46) },
      { pad((game.label(card.skill):gsub("^Code · ", "")), 12), "NewcodeMuted", raw = true },
      { when, "NewcodeMuted" },
    })
  end
end

local function joined(counts)
  local parts = {}
  for _, count in ipairs(counts) do
    if count[1] > 0 then
      parts[#parts + 1] = count[2]:format(count[1])
    end
  end
  return #parts > 0 and table.concat(parts, ", ") or "none"
end

local function answer_of(record, step)
  for _, entry in ipairs(record.questions) do
    if entry.from == "ai" and entry.step == step.id then
      return entry
    end
  end
end

---What you did in the stories of this project: the numbers come from record.json.
local function project(page, root, stories)
  page:heading("This project · " .. vim.fs.basename(root))
  if #stories == 0 then
    page:add({ { "No story yet.", "NewcodeMuted" } })
    return
  end
  local status, read, code = {}, { learn = 0, fast = 0 }, { you = 0, ai = 0, open = 0 }
  local answers = { answered = 0, total = 0, found = 0, ideas = 0 }
  local function count(question, entry)
    answers.total, answers.ideas = answers.total + 1, answers.ideas + #question.ideas
    if entry and entry.answer then
      answers.answered = answers.answered + 1
      -- An answer after you saw the right one can be a copy.
      local last = entry.after_answer and 0 or #(entry.ideas_found or {})
      answers.found = answers.found + math.max(entry.best_found or 0, last)
    end
  end
  for _, item in ipairs(stories) do
    local story, record = item.story, item.record
    status[record.status] = (status[record.status] or 0) + 1
    -- Fast means: not for learning. Its exercises do not count, for or against you.
    local fast = record.mode == "fast"
    read[fast and "fast" or "learn"] = read[fast and "fast" or "learn"] + 1
    for _, chapter in ipairs(fast and {} or story.chapters) do
      for _, step in ipairs(chapter.steps) do
        if step.your_turn then
          local turn = record.turns[step.id]
          local who = turn and (turn.written_by == "ai" and "ai" or turn.passed and "you") or "open"
          code[who] = code[who] + 1
        end
        if step.question then
          count(step.question, answer_of(record, step))
        end
      end
    end
    if not fast and story.final_question then
      count(story.final_question, record.final_question)
    end
  end
  local function row(name, value)
    page:add({ { pad(name, 13), "NewcodeStrong" }, { value, raw = true } })
  end
  row(
    "Stories",
    ("%d: %s"):format(
      #stories,
      joined({
        { status.approved or 0, "%d approved" },
        { status.sent_back or 0, "%d sent back" },
        { status.open or 0, "%d open" },
      })
    )
  )
  row("Read", joined({ { read.learn, "%d to learn" }, { read.fast, "%d fast" } }))
  row("Your code", joined({ { code.you, "%d by you" }, { code.ai, "%d by the AI" }, { code.open, "%d not done" } }))
  row(
    "Answers",
    answers.total == 0 and "none"
      or ("%d of %d questions, %d of %d ideas"):format(answers.answered, answers.total, answers.found, answers.ideas)
  )
end

---@param data table { profile?, error?, root?, stories, today }
---@return table page lines, marks, width
function M.build(data)
  local page = panel.page(M.WIDTH)
  page:add({ { "Your progress", "NewcodeTitle" } })
  local saved = data.profile
  if saved then
    skills(page, saved)
    results(page, saved)
    collection(page, saved, data.today)
  else
    page:blank()
    page:add({ { data.error, "NewcodeWarn", raw = true } })
  end
  if data.root then
    project(page, data.root, data.stories)
  end
  page:blank()
  page:add({
    { "Private: only on this computer. The AI that writes stories sees only your levels.", "NewcodeMuted" },
  })
  return page
end

return M
