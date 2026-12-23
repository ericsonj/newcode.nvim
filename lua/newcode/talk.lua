-- Questions in both directions, and the final question.
local agent = require("newcode.agent")
local git = require("newcode.git")
local record_mod = require("newcode.record")

local M = {}

---The question of the AI on a page, or nil.
function M.question(S, page)
  if page.kind == "final" then
    return S.story.final_question
  end
  return page.step and page.step.question
end

---What the developer answered on a page, or nil.
function M.answer(S, page)
  if page.kind == "final" then
    return S.record.final_question
  end
  for _, entry in ipairs(S.record.questions) do
    if page.step and entry.from == "ai" and entry.step == page.step.id then
      return entry
    end
  end
end

---The name of a question in the record.
function M.id(page)
  return page.step and "question:" .. page.step.id or "final"
end

---The pages with a question of the AI, in the order of the story.
function M.pages(S)
  return vim.tbl_filter(function(page)
    return M.question(S, page) ~= nil
  end, S.pages)
end

---When the developer saw the answer of a question, or nil. If the AI writes another
---question in its place, that is a new one.
---@return table? seen at, ask, tries (before seeing it)
function M.seen(S, page)
  local seen = type(S.record.seen) == "table" and S.record.seen[M.id(page)]
  return type(seen) == "table" and seen.ask == M.question(S, page).ask and seen or nil
end

---Can the developer read all the ideas now? Without AI they compare with them, so then
---they are open after one answer.
function M.is_open(S, page)
  local entry = M.answer(S, page)
  return M.seen(S, page) ~= nil or (entry ~= nil and entry.compared_by == "developer")
end

---Did an answer of the developer have every idea? Then there is nothing to show.
function M.is_complete(S, page)
  local entry = M.answer(S, page)
  return entry ~= nil and #(entry.ideas_found or {}) >= #M.question(S, page).ideas
end

---How many tries are left before a step shows the answer. Nil: it never does.
function M.tries_left(S, page)
  local entry, needed = M.answer(S, page), tonumber(S.answer_after)
  return needed and math.max(0, needed - (entry and tonumber(entry.tries) or 0))
end

---Show the answer of a question. The record keeps it, because from now on a good answer
---can be a copy.
function M.show(S, page)
  local entry = M.answer(S, page)
  if M.seen(S, page) or (entry and S.waiting[entry]) then
    return false
  end
  S.record.seen = type(S.record.seen) == "table" and S.record.seen or {}
  S.record.seen[M.id(page)] = {
    at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    ask = M.question(S, page).ask,
    tries = entry and tonumber(entry.tries) or 0,
  }
  return true
end

---The page with the answers shows every question that you tried. The others wait there
---until you ask, so you can still go back and try.
---@return boolean changed
function M.show_tried(S)
  local changed = false
  for _, page in ipairs(M.pages(S)) do
    if M.answer(S, page) and not M.is_open(S, page) and not M.is_complete(S, page) then
      changed = M.show(S, page) or changed
    end
  end
  return changed
end

---How many ideas count for the rating after a new answer: never fewer than before. An
---answer that you wrote after you saw the right one changes nothing.
---@param before integer ideas of your best answer until now
---@param found integer ideas of the new answer
---@param seen boolean you saw the right answer before you wrote the new one
function M.best(before, found, seen)
  if seen then
    return before
  end
  return math.max(before, found)
end

---Questions of the developer on a page.
function M.asked(S, page)
  local id = page.step and page.step.id or page.kind
  return vim.tbl_filter(function(entry)
    return entry.from == "developer" and entry.step == id
  end, S.record.questions)
end

---Save an answer, and let the AI compare it with the ideas. Without AI, or when
---it fails, the developer compares.
function M.reply(S, page, text, update)
  local question, old = M.question(S, page), M.answer(S, page)
  local entry = { answer = text, tries = (old and tonumber(old.tries) or 0) + 1, ideas_found = {} }
  -- How many ideas the first and the best answer had, because the new one replaces it.
  if old and old.compared_by == "ai" then
    entry.first_found = old.first_found or #old.ideas_found
    entry.best_found = old.best_found or #old.ideas_found
  end
  if old then
    -- Every try stays in the record. If the AI understood one badly, you can see it.
    local last = { answer = old.answer, ideas_found = old.ideas_found, feedback = old.feedback }
    entry.earlier = vim.list_extend(vim.deepcopy(old.earlier or {}), { last })
  end
  entry.after_answer = M.seen(S, page) and true or nil
  if page.kind == "final" then
    S.record.final_question = entry
  else
    entry.step, entry.from, entry.ask = page.step.id, "ai", question.ask
    for i, other in ipairs(S.record.questions) do
      if other == old then
        table.remove(S.record.questions, i)
        break
      end
    end
    table.insert(S.record.questions, entry)
  end
  if not agent.available() then
    entry.compared_by = "developer"
    return update()
  end
  S.waiting[entry] = true
  update()
  agent.judge(S.root, question, text, function(res)
    S.waiting[entry] = nil
    if res.error then
      S.errors[entry] = res.error
      entry.compared_by = "developer"
    else
      entry.ideas_found, entry.feedback, entry.compared_by = res.found, res.feedback, "ai"
      if not entry.after_answer then
        entry.first_found = entry.first_found or #res.found
      end
      entry.best_found = M.best(entry.best_found or 0, #res.found, entry.after_answer == true)
    end
    update()
  end)
end

---Without AI: mark an idea as found, or not.
function M.toggle(entry, id)
  for i, found in ipairs(entry.ideas_found) do
    if found == id then
      return table.remove(entry.ideas_found, i)
    end
  end
  table.insert(entry.ideas_found, id)
end

local function send(S, page, entry, update)
  S.errors[entry], S.waiting[entry] = nil, true
  update()
  local step = page.step
  local files = {}
  for _, place in ipairs(step and step.code or {}) do
    if git.path(S.root, place.file) and not vim.fs.basename(place.file):match("^%.env") then
      files[place.file] = true
    end
  end
  local turn = step and step.your_turn and S.record.turns[step.id] or {}
  agent.ask(S.root, {
    question = entry.ask,
    story = S.story,
    step = step,
    diff = git.diff(S.root, S.story.base, vim.tbl_keys(files), 12000),
    turn_open = step ~= nil and step.your_turn ~= nil and not turn.passed,
    versions = turn.passed and S.versions(step) or nil,
  }, function(res)
    S.waiting[entry] = nil
    entry.answer = res.text
    S.errors[entry] = res.error
    update()
  end)
end

---Ask the AI about a page.
function M.ask(S, page, text, update)
  local entry = { step = page.step and page.step.id or page.kind, from = "developer", ask = text }
  table.insert(S.record.questions, entry)
  send(S, page, entry, update)
end

function M.retry(S, page, entry, update)
  if not S.waiting[entry] then
    send(S, page, entry, update)
  end
end

---How many questions of the AI are answered, and how many there are.
function M.count(S)
  local answered, total = 0, 0
  for _, page in ipairs(S.pages) do
    if page.step and page.step.question then
      total = total + 1
      answered = answered + (M.answer(S, page) and 1 or 0)
    end
  end
  return answered, total
end

---Steps that the developer did not understand, with the reason.
function M.open_steps(S)
  local words = { todo = "not read", skipped = "skipped", changed = "changed, not read again", fail = "checks fail" }
  local list = {}
  for i, page in ipairs(S.pages) do
    local reason = page.step and words[record_mod.look(S.record, page.step)]
    if reason then
      list[#list + 1] = { index = i, number = i - 1, step = page.step, reason = reason }
    end
  end
  return list
end

return M
