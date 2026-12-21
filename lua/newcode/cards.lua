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

-- An open card comes back after more and more days, while you still know it: the boxes
-- of Leitner. A right answer moves the card to the next box, a wrong one to the first.
M.DAYS = { 2, 7, 21, 60 }

---A date some days later. Dates are "YYYY-MM-DD", in your time zone.
function M.add_days(date, days)
  local year, month, day = date:match("^(%d+)-(%d+)-(%d+)")
  -- Noon, so a change to summer time never moves the day. os.time() also turns
  -- day 33 into the right day of the next month.
  local time = os.time({ year = tonumber(year), month = tonumber(month), day = tonumber(day) + days, hour = 12 })
  return os.date("%Y-%m-%d", time)
end

---The day a card comes back. A new card waits as long as the first box says.
function M.due(card)
  return card.due or M.add_days(card.at:sub(1, 10), M.DAYS[1])
end

local function is_date(value)
  return type(value) == "string" and value:match("^%d%d%d%d%-%d%d%-%d%d") ~= nil
end

---Only a card with a complete question can come back. Anybody can change the profile,
---so a wrong value must never break the story.
function M.can_return(card)
  local review = type(card) == "table" and card.review
  return type(review) == "table"
    and type(review.ask) == "string"
    and vim.islist(review.answers)
    and #review.answers == 3
    and vim.iter(review.answers):all(function(answer)
      return type(answer) == "string"
    end)
    and vim.list_contains({ 1, 2, 3 }, review.right)
    and is_date(card.at)
    and (card.due == nil or is_date(card.due))
    and (card.box == nil or vim.list_contains({ 1, 2, 3, 4 }, card.box))
end

---The card that waited longest, of the ones that are due. Only one: more would be
---homework.
---@param today string "YYYY-MM-DD"
function M.pick(list, today)
  local found
  for _, card in ipairs(list or {}) do
    if M.can_return(card) and M.due(card) <= today and (not found or M.due(card) < M.due(found)) then
      found = card
    end
  end
  return found
end

---The next box of a card. Right moves it one box further, up to the last one. Wrong
---puts it back in the first box, so it comes back soon.
---@param box integer the box now, 1 for a new card
function M.next_box(box, right)
  if not right then
    return 1
  end
  return math.min(box + 1, #M.DAYS)
end

---What changes in a card of the collection after an answer.
---@return table { box, due }
function M.answer(card, right, today)
  local box = M.next_box(card.box or 1, right)
  return { box = box, due = M.add_days(today, M.DAYS[box]) }
end

---The answers in another order for each card and day, and the same order at every
---redraw. The AI often puts the right answer first.
---@return integer[] the numbers of the answers, in the order they are shown
function M.order(card, today)
  local sum = 0
  for i = 1, #card.key do
    sum = sum + card.key:byte(i)
  end
  for i = 1, #today do
    sum = sum + today:byte(i)
  end
  local order = {}
  for i = 0, 2 do
    order[#order + 1] = (sum + i) % 3 + 1
  end
  return order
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
