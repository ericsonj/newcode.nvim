-- Swap "your turn": you choose other code of the change, and the AI writes the old one.
--
-- The code you choose is already there, written by the AI, so it is the solution.
-- Claude only prepares the goal and the hints, and it changes nothing. This module
-- edits the files, and proves with the tests that the exercise is real.
--
-- The swap lives in record.json, because story.json belongs to the AI.
local agent = require("newcode.agent")
local anchor = require("newcode.anchor")
local config = require("newcode.config")
local git = require("newcode.git")
local record_mod = require("newcode.record")
local runner = require("newcode.runner")

local M = {}

local MARK = "newcode: your turn"
local stubs = {
  typescript = 'throw new Error("%s")',
  php = "throw new \\LogicException('%s');",
  python = 'raise NotImplementedError("%s")',
  lua = 'error("%s")',
  go = 'panic("%s")',
  rust = 'todo!("%s")',
  java = 'throw new UnsupportedOperationException("%s");',
  cs = 'throw new NotImplementedException("%s");',
  ruby = 'raise NotImplementedError, "%s"',
}
for _, name in ipairs({ "javascript", "javascriptreact", "typescriptreact", "vue", "svelte" }) do
  stubs[name] = stubs.typescript
end
stubs.kotlin = 'throw NotImplementedError("%s")'

---Lines inside the function under the cursor, without its first and last line.
function M.function_body(buf, row)
  local ok, parser = pcall(vim.treesitter.get_parser, buf)
  if not ok or not parser then
    return nil
  end
  parser:parse()
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  local node = vim.treesitter.get_node({ bufnr = buf, pos = { row, #line:match("^%s*") } })
  while node do
    local kind = node:type()
    local body = (kind:find("function") or kind:find("method") or kind:find("closure")) and node:field("body")[1]
    if body then
      local from, _, to = body:range()
      local text = vim.trim(vim.api.nvim_buf_get_lines(buf, from, from + 1, false)[1] or "")
      local braces = vim.treesitter.get_node_text(body, buf):sub(1, 1) == "{"
      if braces then
        return from + 2, to
      elseif text ~= "" and to >= from then
        local _, _, end_row, end_col = body:range()
        return from + 1, end_col == 0 and end_row or end_row + 1
      end
    end
    node = node:parent()
  end
end

---True if the lines are complete: without them, the rest still makes sense.
function M.complete(buf, first, last)
  local lines = vim.api.nvim_buf_get_lines(buf, first - 1, last, false)
  -- Brackets that open must close, in order. Text in quotes does not count.
  local depth = 0
  for _, line in ipairs(lines) do
    local code = line:gsub("\\.", ""):gsub('"[^"]*"', ""):gsub("'[^']*'", ""):gsub("`[^`]*`", "")
    for char in code:gmatch("[%(%)%[%]{}]") do
      depth = depth + (char:find("[%(%[{]") and 1 or -1)
      if depth < 0 then
        return false
      end
    end
  end
  if depth ~= 0 then
    return false
  end
  local ok, parser = pcall(vim.treesitter.get_parser, buf)
  local tree = ok and parser and parser:parse()[1]
  if not tree then
    return true
  end
  -- With a parser: no part of the code may be half inside and half outside.
  while #lines > 0 and vim.trim(lines[#lines]) == "" do
    table.remove(lines)
  end
  local skip = 0
  while lines[skip + 1] and vim.trim(lines[skip + 1]) == "" do
    skip = skip + 1
  end
  if skip == #lines then
    return true
  end
  local top, bottom = first - 1 + skip, first - 2 + #lines
  local left, right = #lines[skip + 1]:match("^%s*"), #(lines[#lines]:gsub("%s+$", ""))
  local function before(row_a, col_a, row_b, col_b)
    return row_a < row_b or (row_a == row_b and col_a <= col_b)
  end
  local node = tree:root():descendant_for_range(top, left, bottom, right)
  if node then
    local sr, sc, er, ec = node:range()
    if sr == top and sc == left and er == bottom and ec == right then
      return true
    end
  end
  for child in (node and node:iter_children() or function() end) do
    local sr, sc, er, ec = child:range()
    local inside = before(top, left, sr, sc) and before(er, ec, bottom, right)
    local outside = before(er, ec, top, left) or before(bottom, right, sr, sc)
    -- A loose word of the language, like `end`, belongs to a block outside.
    local loose = inside and not child:named() and child:type() ~= ";" and child:type() ~= ","
    if loose or (not inside and not outside) then
      return false
    end
  end
  return true
end

---Step that explains all these lines.
local function step_at(S, lines, file, first, last)
  for _, step in ipairs(S.steps) do
    for _, entry in ipairs(step.code) do
      if entry.file == file and entry.side ~= "old" then
        local from, to = anchor.resolve(lines, entry)
        if from and from <= first and to >= last then
          return step
        end
      end
    end
  end
end

---Check a choice. Returns what start() needs, or nil and the reason.
function M.choose(S, buf, file, first, last)
  if not first or last < first then
    return nil, "put the cursor in a function, or select the lines you want to write"
  end
  local options = config.options.your_turn
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local body = vim.list_slice(lines, first, last)
  local _, words = table.concat(body, "\n"):gsub("%S+", "")
  if words == 0 then
    return nil, "there is no code here"
  elseif #body > options.max_lines or words > options.max_words then
    return nil,
      ("too long: %d lines and %d words. The limit is %d and %d. Select fewer lines"):format(
        #body,
        words,
        options.max_lines,
        options.max_words
      )
  end
  local function matches(patterns)
    return vim.iter(patterns):any(function(pattern)
      return vim.glob.to_lpeg(pattern):match(file) ~= nil
    end)
  end
  if matches(options.never) or (options.decide == "rules" and not matches(options.always)) then
    return nil, "your config gives no turn in " .. file
  end
  -- Only code that the AI wrote in this change.
  local new = {}
  for _, hunk in ipairs(git.hunks(git.split(S.source.old(file) or ""), lines)) do
    for i = hunk[3], hunk[3] + hunk[4] - 1 do
      new[i] = true
    end
  end
  for i = first, last do
    if vim.trim(lines[i]) ~= "" and not new[i] then
      return nil, "this code was here before the change"
    end
  end
  local step = step_at(S, lines, file, first, last)
  if not step then
    return nil, "no main step explains this code"
  end
  if not M.complete(buf, first, last) then
    return nil, "choose a complete block, like the body of a function"
  end
  if step.your_turn and (S.record.turns[step.id] or {}).passed then
    return nil, "you already wrote a part of this step"
  end
  local entry, err = anchor.around(lines, first, last)
  if not entry then
    return nil, err
  end
  entry.file = file
  local choice = { step = step, code = entry, body = body, buf = buf }
  for _, other in ipairs(S.steps) do
    if other.your_turn then
      local place = other.code[1]
      local from, to, inner = anchor.resolve(place.file == file and lines or {}, place)
      if from and first <= to and last > inner then
        return nil, "this is already your turn"
      end
    end
    -- Back to the turn that the story had: everything is ready for it.
    local before = other.turn_before
    if before and before.code[1].file == file then
      local _, to, inner = anchor.resolve(lines, before.code[1])
      if inner and first > inner and last < to then
        choice.back, choice.step = before, other
      end
    end
  end
  local stub = stubs[vim.bo[buf].filetype]
  if not stub and not choice.back then
    return nil, "swap does not know how to leave a function empty in " .. vim.bo[buf].filetype
  end
  choice.level = S.level(file)
  choice.stub = stub and body[1]:match("^%s*") .. stub:format(MARK)
  return choice
end

---Put the saved swaps over the story, in memory.
---record.swap = { from = ids of turns the AI wrote, turns = { { to, code, turn } } }
function M.apply(story, record)
  local swap = record.swap
  if type(swap) ~= "table" or type(swap.from) ~= "table" or type(swap.turns) ~= "table" then
    record.swap = nil
    return
  end
  local steps = {}
  for _, chapter in ipairs(story.chapters) do
    for _, step in ipairs(chapter.steps) do
      steps[step.id] = step
    end
  end
  for _, id in ipairs(swap.from) do
    local step = steps[id]
    if step and step.your_turn then
      step.turn_before = { your_turn = step.your_turn, code = step.code }
      step.your_turn = nil
    end
  end
  -- The card of a turn goes with the developer to the new place.
  local card
  for _, id in ipairs(swap.from) do
    local before = steps[id] and steps[id].turn_before
    card = card or (before and before.your_turn.card)
  end
  for _, item in ipairs(swap.turns) do
    local step = steps[item.to]
    if step and type(item.turn) == "table" and type(item.code) == "table" then
      item.turn.card = item.turn.card or card
      step.code_before = step.code
      step.your_turn = item.turn
      step.code = vim.list_extend({ item.code }, step.code)
    end
  end
end

---Change the saved swaps, and show the result in the story.
local function update(S, change)
  for _, step in ipairs(S.steps) do
    if step.code_before then
      step.your_turn, step.code, step.code_before = nil, step.code_before, nil
    end
    if step.turn_before then
      step.your_turn, step.turn_before = step.turn_before.your_turn, nil
    end
  end
  local swap = S.record.swap or { from = {}, turns = {} }
  change(swap)
  S.record.swap = (#swap.from > 0 or #swap.turns > 0) and swap or nil
  M.apply(S.story, S.record)
  record_mod.save(S.record_path, S.record)
end

local function load(S, file)
  local path = git.path(S.root, file)
  local buf = path and vim.uv.fs_stat(path) and vim.fn.bufadd(path)
  if buf then
    vim.fn.bufload(buf)
  end
  return buf
end

---The lines between from and to, or nil.
function M.body_of(S, place)
  local buf = load(S, place.file)
  local lines = buf and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or {}
  local _, last, inner = anchor.resolve(lines, place)
  return inner and vim.list_slice(lines, inner + 1, last - 1)
end

---Replace the lines between from and to, and save the file.
function M.write_body(S, place, body)
  local buf = load(S, place.file)
  if not buf then
    return false
  end
  local _, last, inner = anchor.resolve(vim.api.nvim_buf_get_lines(buf, 0, -1, false), place)
  if not inner then
    return false
  end
  vim.api.nvim_buf_set_lines(buf, inner, last - 1, false, body)
  -- Without autocommands: no formatter may change the code between two checks.
  return pcall(vim.api.nvim_buf_call, buf, function()
    vim.cmd("silent noautocmd write")
  end)
end

local function run(S, file, on_done)
  runner.stop()
  runner.run({
    root = S.root,
    file = file,
    rules = config.options.tests,
    timeout = config.options.test_timeout,
  }, function(res)
    on_done(res.results or {})
  end)
end

---Turns that the developer has not finished. The AI writes them.
function M.open_turns(S)
  return vim.tbl_filter(function(step)
    return step.your_turn and not (S.record.turns[step.id] or {}).passed
  end, S.steps)
end

---A file with changes that are not saved would be overwritten.
function M.unsaved(S, choice)
  local files = choice and { [choice.code.file] = true } or {}
  for _, step in ipairs(M.open_turns(S)) do
    files[step.code[1].file] = true
  end
  for file in pairs(files) do
    local buf = vim.fn.bufnr("^" .. vim.fn.escape(git.path(S.root, file) or "", "\\*?[]{},") .. "$")
    if buf ~= -1 and vim.bo[buf].modified then
      return file
    end
  end
end

---@param on_done function (step?, message) step: where the new turn is
function M.start(S, choice, on_done)
  local blocked = M.unsaved(S, choice)
  if blocked then
    return on_done(nil, "save or undo " .. blocked .. " first")
  end

  ---The AI writes the turns that are still open. Returns their ids and what was there.
  local function solve_old()
    local ids, before = {}, {}
    for _, step in ipairs(M.open_turns(S)) do
      local place = step.code[1]
      local now = M.body_of(S, place)
      if not now or not M.write_body(S, place, step.your_turn.solution) then
        return nil, "the place of the old turn was not found in " .. place.file
      end
      ids[#ids + 1], before[#before + 1] = step.id, { place = place, body = now }
    end
    return ids, before
  end

  ---Save which turns are closed and which one is new.
  local function commit(ids, item)
    for _, id in ipairs(ids) do
      S.record.turns[id], S.runs[id] = nil, nil
    end
    S.runs[choice.step.id] = nil
    record_mod.set(S.record, choice.step, "todo")
    update(S, function(swap)
      -- An unfinished turn that came from a swap disappears. One of the story
      -- stays in `from`, so it can come back.
      local swapped = {}
      swap.turns = vim.tbl_filter(function(other)
        swapped[other.to] = vim.list_contains(ids, other.to)
        return not swapped[other.to]
      end, swap.turns)
      for _, id in ipairs(ids) do
        if not swapped[id] and not vim.list_contains(swap.from, id) then
          swap.from[#swap.from + 1] = id
        end
      end
      if item then
        swap.turns[#swap.turns + 1] = item
      else
        swap.from = vim.tbl_filter(function(id)
          return id ~= choice.step.id
        end, swap.from)
      end
    end)
  end

  if choice.back then
    local ids, err = solve_old()
    if not ids then
      return on_done(nil, err)
    end
    commit(ids)
    M.write_body(S, choice.back.code[1], { choice.back.your_turn.stub or choice.stub })
    return on_done(choice.step, "this is your turn again")
  end

  agent.prepare(S.root, S.story, choice, function(made)
    if made.error then
      return on_done(nil, made.error)
    end
    blocked = M.unsaved(S, choice)
    if blocked or not vim.deep_equal(M.body_of(S, choice.code), choice.body) then
      return on_done(nil, "the code changed while the AI was working. Try again")
    end
    local ids, before = solve_old()
    if not ids then
      return on_done(nil, before)
    end
    local turn = {
      goal = made.goal,
      given = made.given,
      examples = made.examples,
      pseudo = made.pseudo,
      level = choice.level,
      stub = choice.stub,
      hints = made.hints,
      gaps = made.gaps,
      solution = choice.body,
      compare = made.compare,
    }
    ---The record is saved before the function is empty. So if Neovim stops here,
    ---nobody finds an empty function without an explanation.
    local function empty(tests)
      if #tests > 0 then
        turn.checks = { file = made.test_file, tests = tests }
      end
      commit(ids, { to = choice.step.id, code = choice.code, turn = turn })
      return M.write_body(S, choice.code, { choice.stub })
    end
    local function ready()
      local count = turn.checks and #turn.checks.tests or 0
      on_done(
        choice.step,
        count > 0 and ("your new turn is ready, with %d check%s"):format(count, count == 1 and "" or "s")
          or "your new turn is ready, but no test proves it"
      )
    end

    local text = made.test_file ~= "" and git.disk_text(S.root, made.test_file)
    if not text or #made.tests == 0 then
      empty({})
      return ready()
    end
    -- A test counts only if it passes with the code and stops passing without it.
    run(S, made.test_file, function(with)
      if S.closed then
        for _, old in ipairs(before) do
          M.write_body(S, old.place, old.body)
        end
        return on_done(nil, "the story was closed")
      end
      empty(vim.tbl_filter(function(name)
        return (with[name] or {}).state == "pass"
      end, made.tests))
      if not turn.checks then
        return ready()
      end
      run(S, made.test_file, function(without)
        if not S.closed then
          turn.checks.tests = vim.tbl_filter(function(name)
            return (without[name] or {}).state ~= "pass"
          end, turn.checks.tests)
          if #turn.checks.tests == 0 then
            turn.checks = nil
          end
        end
        ready()
      end)
    end)
  end)
end

return M
