-- Loads story.json and checks its shape. See StoryFormat.md.
local M = {}

---Read a field and collect an error if it has the wrong type.
local function field(errors, owner, key, kind, path, optional)
  local value = owner[key]
  if value == nil and optional then
    return nil
  end
  local ok
  if kind == "list" then
    ok = type(value) == "table" and vim.islist(value)
  elseif kind == "table" then
    ok = type(value) == "table" and (next(value) == nil or not vim.islist(value))
  else
    ok = type(value) == kind
  end
  if not ok then
    errors[#errors + 1] = ("%s%s must be a %s"):format(path, key, kind)
    return nil
  end
  return value
end

local function strings(errors, list, path)
  for i, value in ipairs(list or {}) do
    if type(value) ~= "string" then
      errors[#errors + 1] = ("%s[%d] must be a string"):format(path, i)
    end
  end
end

---Call fn for each item of a list of tables.
local function each(errors, list, path, fn)
  for i, item in ipairs(list or {}) do
    local at = ("%s[%d]"):format(path, i)
    if type(item) == "table" then
      fn(item, at .. ".")
    else
      errors[#errors + 1] = at .. " must be a table"
    end
  end
end

local function code(errors, owner, path)
  each(errors, field(errors, owner, "code", "list", path), path .. "code", function(entry, at)
    field(errors, entry, "file", "string", at)
    field(errors, entry, "from", "string", at, true)
    field(errors, entry, "to", "string", at, true)
    field(errors, entry, "note", "string", at, true)
    if entry.side ~= nil and entry.side ~= "old" and entry.side ~= "new" then
      errors[#errors + 1] = at .. 'side must be "old" or "new"'
    end
    if entry.to and not entry.from then
      errors[#errors + 1] = at .. "to needs from"
    end
  end)
end

local function level(errors, owner, at)
  local value = owner.level
  if value ~= nil and not vim.list_contains({ 1, 2, 3, 4, 5 }, value) then
    errors[#errors + 1] = at .. "level must be a number from 1 to 5"
  end
end

---A discovery card, with the question that asks for it again some days later.
local function card(errors, owner, at)
  local value = field(errors, owner, "card", "table", at, true)
  if not value then
    return
  end
  field(errors, value, "title", "string", at .. "card.")
  field(errors, value, "text", "string", at .. "card.")
  field(errors, value, "gold", "boolean", at .. "card.", true)
  local review = field(errors, value, "review", "table", at .. "card.")
  if review then
    field(errors, review, "ask", "string", at .. "card.review.")
    local answers = field(errors, review, "answers", "list", at .. "card.review.")
    strings(errors, answers, at .. "card.review.answers")
    if answers and (#answers ~= 3 or not vim.list_contains({ 1, 2, 3 }, review.right)) then
      errors[#errors + 1] = at .. "card.review needs 3 answers, and right must be 1, 2 or 3"
    end
  end
end

---A question with the ideas that a good answer contains.
local function question(errors, owner, key, path)
  local value = field(errors, owner, key, "table", path, true)
  if not value then
    return
  end
  local at, seen = path .. key .. ".", {}
  field(errors, value, "ask", "string", at)
  level(errors, value, at)
  card(errors, value, at)
  if value.kind ~= nil and value.kind ~= "technical" and value.kind ~= "business" then
    errors[#errors + 1] = at .. 'kind must be "technical" or "business"'
  end
  local ideas = field(errors, value, "ideas", "list", at)
  if ideas and #ideas == 0 then
    errors[#errors + 1] = at .. "ideas is empty"
  end
  each(errors, ideas, at .. "ideas", function(idea, idea_at)
    local id = field(errors, idea, "id", "string", idea_at)
    field(errors, idea, "text", "string", idea_at)
    field(errors, idea, "step", "string", idea_at, true)
    if id and seen[id] then
      errors[#errors + 1] = idea_at .. "id is used twice: " .. id
    end
    seen[id or ""] = true
  end)
end

local function step_fields(errors, step, at)
  question(errors, step, "question", at)
  field(errors, step, "id", "string", at)
  field(errors, step, "title", "string", at)
  field(errors, step, "text", "string", at)
  field(errors, step, "revision", "number", at)
  code(errors, step, at)
  local concept = field(errors, step, "concept", "table", at, true)
  if concept then
    field(errors, concept, "title", "string", at .. "concept.")
    field(errors, concept, "text", "string", at .. "concept.")
  end
  local turn = field(errors, step, "your_turn", "table", at, true)
  if turn then
    local path = at .. "your_turn."
    field(errors, turn, "goal", "string", path)
    level(errors, turn, path)
    card(errors, turn, path)
    each(errors, field(errors, turn, "syntax", "list", path, true), path .. "syntax", function(note, note_at)
      field(errors, note, "code", "string", note_at)
      field(errors, note, "means", "string", note_at)
    end)
    each(errors, field(errors, turn, "given", "list", path, true), path .. "given", function(value, value_at)
      field(errors, value, "name", "string", value_at)
      field(errors, value, "means", "string", value_at)
    end)
    each(errors, field(errors, turn, "examples", "list", path, true), path .. "examples", function(value, value_at)
      field(errors, value, "input", "string", value_at)
      field(errors, value, "result", "string", value_at)
    end)
    strings(errors, field(errors, turn, "pseudo", "list", path, true), path .. "pseudo")
    strings(errors, field(errors, turn, "solution", "list", path), path .. "solution")
    strings(errors, field(errors, turn, "hints", "list", path, true), path .. "hints")
    field(errors, turn, "stub", "string", path, true)
    local place = step.code and step.code[1]
    if type(place) ~= "table" or not (place.from and place.to) or place.side == "old" then
      errors[#errors + 1] = at .. "code[1] must have from and to: the lines before and after the code you write"
    end
    each(errors, field(errors, turn, "gaps", "list", path, true), path .. "gaps", function(gap, gap_at)
      field(errors, gap, "find", "string", gap_at)
      field(errors, gap, "ask", "string", gap_at)
    end)
    local checks = field(errors, turn, "checks", "table", path, true)
    if checks then
      field(errors, checks, "file", "string", path .. "checks.")
      strings(errors, field(errors, checks, "tests", "list", path .. "checks."), path .. "checks.tests")
    end
  end
end

---List of shape errors. Empty when the story is safe to show.
function M.validate(story)
  local errors = {}
  if type(story) ~= "table" or (vim.islist(story) and #story > 0) then
    return { "the story must be a JSON object" }
  end
  if story.version ~= 1 then
    errors[#errors + 1] = "version must be 1"
  end
  field(errors, story, "id", "string", "")
  field(errors, story, "title", "string", "")
  field(errors, story, "revision", "number", "")
  local base = field(errors, story, "base", "string", "")
  -- base goes to git as an argument, so only a commit hash is accepted.
  if base and not (base:match("^%x+$") and #base >= 4 and #base <= 64) then
    errors[#errors + 1] = "base must be a commit hash"
  end

  local overview = field(errors, story, "overview", "table", "")
  if overview then
    field(errors, overview, "summary", "string", "overview.")
    each(errors, field(errors, overview, "decisions", "list", "overview.", true), "overview.decisions", function(d, at)
      field(errors, d, "title", "string", at)
      field(errors, d, "why", "string", at)
    end)
    strings(errors, field(errors, overview, "watch_out", "list", "overview.", true), "overview.watch_out")
    local map = field(errors, overview, "map", "table", "overview.", true)
    if map then
      local nodes = field(errors, map, "nodes", "list", "overview.map.")
      if nodes and #nodes == 0 then
        errors[#errors + 1] = "overview.map.nodes is empty"
      end
      each(errors, nodes, "overview.map.nodes", function(node, at)
        field(errors, node, "id", "string", at)
        field(errors, node, "label", "string", at)
        field(errors, node, "step", "string", at, true)
      end)
      each(errors, field(errors, map, "edges", "list", "overview.map."), "overview.map.edges", function(edge, at)
        strings(errors, edge, at)
      end)
    end
  end

  local steps = 0
  each(errors, field(errors, story, "chapters", "list", ""), "chapters", function(chapter, at)
    field(errors, chapter, "title", "string", at)
    each(errors, field(errors, chapter, "steps", "list", at), at .. "steps", function(step, step_at)
      steps = steps + 1
      step_fields(errors, step, step_at)
    end)
    each(errors, field(errors, chapter, "details", "list", at, true), at .. "details", function(detail, detail_at)
      field(errors, detail, "summary", "string", detail_at)
      code(errors, detail, detail_at)
    end)
  end)
  if #errors == 0 and steps == 0 then
    errors[#errors + 1] = "the story has no steps"
  end

  question(errors, story, "final_question", "")
  strings(errors, field(errors, story, "follow_ups", "list", "", true), "follow_ups")
  return errors
end

---Steps of every chapter, in story order.
function M.steps(story)
  local list = {}
  for _, chapter in ipairs(story.chapters) do
    vim.list_extend(list, chapter.steps)
  end
  return list
end

---Read a story. Returns nil and a list of errors if it cannot be shown.
function M.load(path)
  local handle, err = io.open(path, "rb")
  if not handle then
    return nil, { err }
  end
  local text = handle:read("*a")
  handle:close()
  local ok, story = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok then
    return nil, { "not valid JSON: " .. tostring(story) }
  end
  local errors = M.validate(story)
  if #errors > 0 then
    return nil, errors
  end
  return story
end

return M
