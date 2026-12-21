-- Discovery cards: a short piece of extra knowledge that opens when you solve an
-- exercise. Pure: lists and text in, lists and text out.
local M = {}

M.WORDS = 40

---The first card that is still closed, in the order of the story. It is what pulls you
---to the next exercise.
---@param list table[] { open, gold, number?, ... }
function M.next_closed(list)
  for _, card in ipairs(list) do
    if not card.open then
      return card
    end
  end
end

---@return table { open, total, gold } gold: is the gold card open? nil without one
function M.summary(list)
  local summary = { open = 0, total = #list }
  for _, card in ipairs(list) do
    summary.open = summary.open + (card.open and 1 or 0)
    if card.gold then
      summary.gold = card.open
    end
  end
  return summary
end

---Symbol in the list of steps. A closed gold card looks like the others: not knowing
---where it is makes every exercise interesting.
function M.symbol(card)
  return card.open and (card.gold and "★" or "■") or "□"
end

local function width_of(text)
  return vim.fn.strdisplaywidth((text:gsub("`", "")))
end

---Lines of at most `width`. Code in backticks stays in one piece.
function M.wrap(text, width)
  local words, lines, line = {}, {}, ""
  for word in
    text
      :gsub("`[^`]*`", function(code)
        return (code:gsub(" ", "\1"))
      end)
      :gmatch("%S+")
  do
    words[#words + 1] = (word:gsub("\1", " "))
  end
  for _, word in ipairs(words) do
    local longer = line == "" and word or line .. " " .. word
    if line ~= "" and width_of(longer) > width then
      lines[#lines + 1], line = line, word
    else
      line = longer
    end
  end
  lines[#lines + 1] = line
  return lines
end

---A card as lines of { text, highlight } parts, with a border.
function M.box(card, width)
  local hl = card.gold and "NewcodeGold" or "NewcodeHeading"
  local inner = width - 4
  local name = (card.gold and "★ Gold card" or "■ Card") .. " · " .. card.label
  local box = { { { "╭─ " .. name .. " " .. ("─"):rep(math.max(1, width - 5 - width_of(name))) .. "╮", hl } } }
  local function add(text, text_hl)
    local space = (" "):rep(math.max(0, inner - width_of(text)))
    box[#box + 1] = { { "│ ", hl }, { text, text_hl }, { space .. " │", hl } }
  end
  for _, line in ipairs(M.wrap(card.title, inner)) do
    add(line, "NewcodeStrong")
  end
  for _, line in ipairs(M.wrap(card.text, inner)) do
    add(line)
  end
  box[#box + 1] = { { "╰" .. ("─"):rep(width - 2) .. "╯", hl } }
  return box
end

---Problems of the cards of a story, for the AI that writes it.
---@param exercises table[] { name, card? }
function M.problems(exercises)
  local problems, with, gold = {}, 0, 0
  for _, exercise in ipairs(exercises) do
    local card = exercise.card
    if card then
      with, gold = with + 1, gold + (card.gold and 1 or 0)
      local _, words = card.text:gsub("%S+", "")
      if words > M.WORDS then
        problems[#problems + 1] = ("The card of %s has %d words. The limit is %d"):format(exercise.name, words, M.WORDS)
      end
    end
  end
  if with == 0 then
    return problems, #exercises > 0 and "Advice: this story has no cards." or nil
  end
  for _, exercise in ipairs(exercises) do
    if not exercise.card then
      problems[#problems + 1] = ("%s has no card"):format(exercise.name)
    end
  end
  if gold ~= 1 then
    problems[#problems + 1] = ("%d cards are gold. It must be exactly one"):format(gold)
  end
  return problems
end

return M
