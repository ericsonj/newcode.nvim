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
      entry.first_found = entry.first_found or #res.found
      entry.best_found = math.max(entry.best_found or 0, #res.found)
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
