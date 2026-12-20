-- record.json: what the developer understood. Only the plugin writes it.
local M = {}

function M.load(path, story)
  local record = { version = 1, story = story.id, revision = story.revision, status = "open" }
  record.steps, record.turns, record.questions = vim.empty_dict(), vim.empty_dict(), {}
  local handle = io.open(path, "rb")
  if not handle then
    return record
  end
  local text = handle:read("*a")
  handle:close()
  local ok, data = pcall(vim.json.decode, text)
  if not ok or type(data) ~= "table" or type(data.steps) ~= "table" then
    return nil, "record.json is damaged: " .. path
  end
  -- Keep the fields this version does not use, such as turns and questions.
  -- A new revision from the AI opens the session again.
  if (tonumber(data.revision) or 0) < story.revision then
    data.status = "open"
  end
  data.revision = story.revision
  if type(data.questions) ~= "table" then
    data.questions = {}
  end
  if type(data.turns) ~= "table" or next(data.turns) == nil then
    data.turns = vim.empty_dict()
  end
  return data
end

---Tests of a "your turn" step, or nil.
function M.tests(step)
  local checks = step.your_turn and step.your_turn.checks
  return checks and #checks.tests > 0 and checks.tests or nil
end

---"todo", "understood", "skipped", or "changed" when the AI revised the step.
---Code that you write is understood only after its checks pass.
function M.state(record, step)
  local saved = record.steps[step.id]
  if type(saved) ~= "table" then
    return "todo"
  end
  if saved.state ~= "todo" and (tonumber(saved.revision) or 0) < step.revision then
    return "changed"
  end
  if saved.state == "understood" and M.tests(step) and not (record.turns[step.id] or {}).passed then
    return "todo"
  end
  return saved.state
end

---Like state, and "fail" when the last run of the checks did not pass.
function M.look(record, step)
  local state = M.state(record, step)
  local turn = record.turns[step.id]
  return (turn and M.tests(step) and turn.passed == false and state ~= "skipped") and "fail" or state
end

---Who writes the code of a "your turn" step: "you", "AI", or nil for other steps.
function M.owner(record, step)
  if step.your_turn then
    local turn = record.turns[step.id]
    return turn and turn.written_by == "ai" and "AI" or "you"
  end
end

local function turn_of(record, step)
  local turn = record.turns[step.id] or { written_by = "developer", help = "body", failed_runs = 0 }
  record.turns[step.id] = turn
  return turn
end

---Save how much help was used.
function M.set_help(record, step, rung, hints)
  local turn = turn_of(record, step)
  turn.help, turn.hints = rung, hints
  turn.written_by = rung == "ai" and "ai" or turn.written_by
end

---Number of steps that are still open, and that were skipped.
function M.count(record, steps)
  local open, skipped = 0, 0
  for _, step in ipairs(steps) do
    local state = M.state(record, step)
    skipped = skipped + (state == "skipped" and 1 or 0)
    open = open + ((state == "todo" or state == "changed") and 1 or 0)
  end
  return open, skipped
end

local DECIDED = { approved = "approved", sent_back = "sent back to the AI" }

---Where the developer is in a story, in a few words, for the list of stories.
function M.status(record, steps)
  if DECIDED[record.status] then
    return DECIDED[record.status]
  end
  local open, skipped = M.count(record, steps)
  local text = ("%d of %d steps understood"):format(#steps - open - skipped, #steps)
  return skipped > 0 and ("%s, %d skipped"):format(text, skipped) or text
end

---Save which version the developer keeps: "developer" or "ai", and why.
function M.set_kept(record, step, kept, note)
  local turn = turn_of(record, step)
  turn.kept, turn.note = kept, note ~= "" and note or nil
end

---The checks ran, or wanted to run, with code of the developer.
function M.add_try(record, step)
  local turn = turn_of(record, step)
  turn.tries = (tonumber(turn.tries) or 0) + 1
end

---Keep code that is not finished while the story is read fast, or forget it with nil.
function M.set_draft(record, step, lines)
  turn_of(record, step).draft = lines
end

---Save the result of a run of the checks. Only a try can be a failed run: saving the
---empty function is not one.
function M.set_turn(record, step, failing, is_try)
  local turn = turn_of(record, step)
  turn.passed = #failing == 0
  turn.failing = failing
  turn.failed_runs = (tonumber(turn.failed_runs) or 0) + ((is_try and not turn.passed) and 1 or 0)
end

---No check ran, so there is no failed run. But an old result is not valid now.
function M.forget_run(record, step)
  local turn = record.turns[step.id]
  if turn then
    turn.passed, turn.failing = nil, nil
  end
end

function M.set(record, step, state)
  record.steps[step.id] = { state = state, revision = step.revision }
end

---Write to a temporary file first, so a crash never leaves half a record.
function M.save(path, record)
  local tmp = path .. ".tmp"
  local handle, err = io.open(tmp, "wb")
  if not handle then
    return false, err
  end
  handle:write(vim.json.encode(record, { indent = "  ", sort_keys = true }), "\n")
  handle:close()
  local ok, rename_err = vim.uv.fs_rename(tmp, path)
  return ok ~= nil and ok, rename_err
end

return M
