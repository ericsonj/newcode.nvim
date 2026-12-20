-- Compares the story with the real change. No AI here, on purpose.
local anchor = require("newcode.anchor")
local git = require("newcode.git")
local spaces = require("newcode.spaces")
local story_mod = require("newcode.story")

local M = {}

local function count(text, find)
  local total, at = 0, 1
  while find ~= "" do
    local first, last = text:find(find, at, true)
    if not first then
      break
    end
    total, at = total + 1, last + 1
  end
  return total
end

local function amount(n, word)
  return ("%d %s%s"):format(n, word, n == 1 and "" or "s")
end

---True if a test file has a test with this name. Some tools, like RSpec, put the
---name of the group before it. Then the end of the name is a text in quotes.
function M.names_test(text, name)
  if text:find(name, 1, true) then
    return true
  end
  for at in name:gmatch("%s+()") do
    local part = name:sub(at)
    if text:find('"' .. part .. '"', 1, true) or text:find("'" .. part .. "'", 1, true) then
      return true
    end
  end
  return false
end

---@param source table changed: string[], old(file): string?, new(file): string?
---@return table[] problems { text, file?, lnum? }
---@return table[] only_spaces the same fields. The story does not need to explain these.
function M.run(story, source, opts)
  local problems, only_spaces = {}, {}
  local claimed = { old = {}, new = {} } -- [side][file] = { [line] = true, whole = bool }
  local function globs(list)
    return vim.tbl_map(vim.glob.to_lpeg, list or {})
  end
  local function matches(patterns, file)
    return vim.iter(patterns):any(function(pattern)
      return pattern:match(file) ~= nil
    end)
  end
  local protected = globs(opts.always_main)
  local always, never = globs(opts.your_turn.always), globs(opts.your_turn.never)
  local turn_in_always = false

  local function report(text, file, lnum)
    problems[#problems + 1] = { text = text, file = file, lnum = lnum }
  end

  local function claim(entry, where)
    local side = entry.side or "new"
    if not source.allowed(entry.file) then
      return report(("%s: file is outside the repository: %s"):format(where, entry.file))
    end
    local text = source[side](entry.file)
    if not text then
      return report(("%s: file does not exist: %s"):format(where, entry.file))
    end
    local first, last = anchor.resolve(git.split(text), entry)
    if not first then
      return report(("%s: code %s"):format(where, last), side == "new" and entry.file or nil)
    end
    local lines = claimed[side][entry.file] or {}
    claimed[side][entry.file] = lines
    lines.whole = lines.whole or not entry.from -- also marks an empty file as explained
    for i = first, last do
      lines[i] = true
    end
  end

  -- 1. What the story explains.
  local ids = {}
  for _, step in ipairs(story_mod.steps(story)) do
    local where = ("Step %q"):format(step.title)
    if ids[step.id] then
      report(("%s: id is used twice: %s"):format(where, step.id))
    end
    ids[step.id] = true
    for _, entry in ipairs(step.code) do
      claim(entry, where)
    end
    local turn = step.your_turn
    if turn then
      local solution = table.concat(turn.solution, "\n")
      local _, words = solution:gsub("%S+", "")
      if #turn.solution > opts.your_turn.max_lines or words > opts.your_turn.max_words then
        report(("%s: your turn is too long: %d lines, %d words"):format(where, #turn.solution, words))
      end
      -- The plugin writes between from and to, so only the stub may be there.
      local place = step.code[1]
      turn_in_always = turn_in_always or matches(always, place.file)
      if matches(never, place.file) then
        report(("%s: the config gives no turn in this path: %s"):format(where, place.file), place.file)
      elseif opts.your_turn.decide == "rules" and not matches(always, place.file) then
        report(("%s: the config gives a turn only in `always` paths: %s"):format(where, place.file), place.file)
      end
      local text_now = source.allowed(place.file) and source.new(place.file)
      local now = git.split(text_now or "")
      local stub = turn.stub and vim.fn.index(now, turn.stub) + 1 or 0
      local from, to, inner = anchor.resolve(now, place)
      if stub > 0 and from and (stub ~= inner + 1 or stub ~= to - 1) then
        report(("%s: from and to must be the lines just before and after the stub"):format(where), place.file, stub)
      end
      for _, gap in ipairs(turn.gaps or {}) do
        local found = count(solution, gap.find)
        if found ~= 1 then
          report(("%s: gap %q must appear once, found %d"):format(where, gap.find, found))
        end
      end
      if turn.checks then
        local file = turn.checks.file
        local text = source.allowed(file) and source.new(file)
        if not text then
          report(("%s: test file does not exist: %s"):format(where, file))
        end
        for _, name in ipairs(text and turn.checks.tests or {}) do
          if not M.names_test(text, name) then
            report(("%s: test not found: %s"):format(where, name), file, 1)
          end
        end
      end
    end
  end
  for _, chapter in ipairs(story.chapters) do
    for _, detail in ipairs(chapter.details or {}) do
      local where = ("Detail %q"):format(detail.summary)
      for _, entry in ipairs(detail.code) do
        if matches(protected, entry.file) then
          report(("%s: protected path must be a main step: %s"):format(where, entry.file), entry.file)
        end
        claim(entry, where)
      end
    end
  end

  -- 2. Links between the parts of the story.
  local function known(step, where)
    if step and not ids[step] then
      report(("%s points to a step that does not exist: %s"):format(where, step))
    end
  end
  local map = story.overview.map
  if map then
    local nodes = {}
    for _, node in ipairs(map.nodes) do
      nodes[node.id] = true
      known(node.step, "Map")
    end
    for _, edge in ipairs(map.edges) do
      if #edge ~= 2 or not nodes[edge[1]] or not nodes[edge[2]] then
        report("Map: an arrow points to a box that does not exist: " .. table.concat(edge, " -> "))
      end
    end
  end
  for _, idea in ipairs(story.final_question and story.final_question.ideas or {}) do
    known(idea.step, "Final question")
  end

  -- In fast mode the developer chose to have no turn at all.
  if not turn_in_always and not story.hidden then
    for _, file in ipairs(source.changed) do
      if matches(always, file) and not matches(never, file) and source.new(file) then
        report(("The config always gives a turn here, but the story has none: %s"):format(file), file, 1)
        break
      end
    end
  end

  -- 3. What the change has and the story does not explain.
  for _, file in ipairs(source.changed) do
    local old_text, new_text = source.old(file), source.new(file)
    local new_claim, old_claim = claimed.new[file] or {}, claimed.old[file] or {}
    local binary = (old_text or ""):find("\0", 1, true) or (new_text or ""):find("\0", 1, true)
    local old, new = git.split(old_text or ""), git.split(new_text or "")
    local hunks = binary and {} or git.hunks(old, new)
    if #hunks == 0 and next(new_claim) == nil and next(old_claim) == nil then
      -- Binary file, empty file, or a change of permissions.
      report(("Not in the story: %s"):format(file), file, 1)
    end
    ---The lines of a block that the story does not explain. A block that only
    ---deletes has no new lines, so there the old lines count.
    local function unexplained(hunk)
      local os, on, ns, nn = unpack(hunk)
      local lines, start, total, claims = new, ns, nn, new_claim
      if nn == 0 then
        lines, start, total, claims = old, os, on, old_claim
      end
      local found = {}
      for i = start, start + total - 1 do
        if vim.trim(lines[i] or "") ~= "" and not claims[i] then
          found[#found + 1] = i
        end
      end
      return found
    end
    local left = vim.tbl_filter(function(hunk)
      return #unexplained(hunk) > 0
    end, hunks)
    if #left > 0 then
      local real, spaced = spaces.split(old, new, hunks, left)
      for _, hunk in ipairs(real) do
        local missing, deleted = unexplained(hunk), hunk[4] == 0
        if #missing > 0 then
          local text = ("Not in the story: %s, %s:%d"):format(
            amount(#missing, deleted and "deleted line" or "line"),
            file,
            missing[1]
          )
          report(text, file, deleted and math.max(hunk[3], 1) or missing[1])
        end
      end
      spaced = vim.tbl_filter(function(i)
        return vim.trim(new[i]) ~= "" and not new_claim[i]
      end, spaced)
      if #spaced > 0 then
        only_spaces[#only_spaces + 1] = {
          text = ("Only spaces changed: %s, %s:%d"):format(amount(#spaced, "line"), file, spaced[1]),
          file = file,
          lnum = spaced[1],
        }
      end
    end
  end
  return problems, only_spaces
end

---Reads the change from git. Base files are cached, because a commit never changes.
function M.source(root, base, cache)
  local changed, err = git.changed_files(root, base)
  if not changed then
    return nil, err
  end
  return {
    changed = changed,
    allowed = function(file)
      return git.path(root, file) ~= nil
    end,
    old = function(file)
      if cache[file] == nil then
        cache[file] = git.base_text(root, base, file) or false
      end
      return cache[file] or nil
    end,
    new = function(file)
      return git.disk_text(root, file)
    end,
  }
end

return M
