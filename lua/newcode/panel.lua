-- Text of the story panel. Pure: it builds lines, the view shows them.
local cards = require("newcode.cards")
local help = require("newcode.help")
local level_mod = require("newcode.level")
local mode = require("newcode.mode")
local record_mod = require("newcode.record")
local talk = require("newcode.talk")

local M = {}

local icons = {
  todo = { "○", "NewcodeMuted" },
  understood = { "✓", "NewcodeDone" },
  skipped = { "○", "NewcodeWarn" },
  changed = { "↻", "NewcodeWarn" },
  running = { "…", "NewcodeMuted" },
  pass = { "✓", "NewcodeDone" },
  fail = { "✗", "NewcodeFail" },
  missing = { "?", "NewcodeWarn" },
}

local kept_words = { developer = "You kept your version.", ai = "You took the AI version." }

---@class newcode.Page
local Page = {}
Page.__index = Page

---Add a line from { text, highlight } parts. `code` in text gets its own color, and
---becomes a link when the `link` function of the part says that it goes somewhere.
function Page:add(parts, target)
  local line, row = "", #self.lines
  for _, part in ipairs(type(parts) == "string" and { { parts } } or parts) do
    local plain = part.raw
    for i, piece in ipairs(plain and { part[1] } or vim.split(part[1], "`", { plain = true })) do
      local is_code = not plain and i % 2 == 0
      local hl = is_code and "NewcodeCode" or part[2] or "NewcodeText"
      if piece ~= "" then
        if is_code and part.link and part.link(piece) then
          hl = "NewcodeLink"
          self.links[#self.links + 1] = { row = row, from = #line, to = #line + #piece, name = piece }
        end
        self.marks[#self.marks + 1] = { row = row, from = #line, to = #line + #piece, hl = hl }
      end
      line = line .. piece
    end
  end
  self.lines[#self.lines + 1] = line
  self.targets[#self.lines] = target
end

function Page:text(text, hl, target, link)
  for line in vim.gsplit(text, "\n", { plain = true }) do
    self:add({ { line, hl, link = link } }, target)
  end
end

function Page:blank()
  if self.lines[#self.lines] ~= "" then
    self:add("")
  end
end

function Page:heading(text)
  self:blank()
  self:add({ { text, "NewcodeHeading" } })
end

---An empty page. Other screens use it too, so all text looks the same.
function M.page(width)
  return setmetatable({ lines = {}, marks = {}, links = {}, targets = {}, cursor = 1, width = width }, Page)
end

---The symbols of the cards of a page, at the right side of its line.
local function with_cards(page, state, index, parts)
  local symbols, gold = {}, false
  for _, card in ipairs(state.cards()) do
    if card.page == index then
      symbols[#symbols + 1], gold = cards.symbol(card), gold or (card.open and card.gold)
    end
  end
  if #symbols > 0 then
    local used = 0
    for _, part in ipairs(parts) do
      used = used + vim.fn.strdisplaywidth((part[1]:gsub("`", "")))
    end
    local text = table.concat(symbols, " ")
    local space = (" "):rep(math.max(2, page.width - used - vim.fn.strdisplaywidth(text) - 1))
    parts[#parts + 1] = { space .. text, gold and "NewcodeGold" or "NewcodeHeading" }
  end
  return parts
end

---A line that does something when you press <cr> on it.
local function action(page, text, target)
  page:add({ { "→ ", "NewcodeKey" }, { text, "NewcodeStrong", raw = true } }, target)
  page.first_action, page.last_action = page.first_action or #page.lines, #page.lines
end

local function step_list(page, state)
  local number, only = 0, #state.story.chapters == 1
  local at = state.pages[state.index]
  for c, chapter in ipairs(state.story.chapters) do
    local open = only or at.chapter == c
    local done = 0
    for _, step in ipairs(chapter.steps) do
      done = done + (record_mod.state(state.record, step) == "understood" and 1 or 0)
    end
    if not only then
      local count = #chapter.steps == 0 and "details only" or ("%d of %d"):format(done, #chapter.steps)
      page:add(
        { { ("%d. %s  "):format(c, chapter.title), open and "NewcodeTitle" or nil }, { count, "NewcodeMuted" } },
        {
          chapter = c,
        }
      )
    end
    for _, step in ipairs(chapter.steps) do
      number = number + 1
      if open then
        local current = at.step == step
        local look = record_mod.look(state.record, step)
        local icon = icons[look] or icons.todo
        local owner = record_mod.owner(state.record, step)
        page:add(
          with_cards(page, state, number + 1, {
            { current and "▶ " or "  ", "NewcodeCurrent" },
            { icon[1] .. " ", icon[2] },
            { ("%d  %s"):format(number, step.title), current and "NewcodeCurrent" or nil },
            { owner and "  " .. owner or "", "NewcodeYou" },
            { look == "skipped" and "  skipped" or "", "NewcodeWarn" },
          }),
          { step = step }
        )
        if current then
          page.cursor = #page.lines
        end
      end
    end
    local details = chapter.details or {}
    if open and #details > 0 then
      local shown = state.details[c]
      local label = ("  %s %d detail%s, optional"):format(shown and "-" or "+", #details, #details == 1 and "" or "s")
      page:add({ { label, "NewcodeMuted" } }, { details = c })
      for _, detail in ipairs(shown and details or {}) do
        page:add({ { "      " .. detail.summary, "NewcodeMuted" } }, { code = detail.code[1] })
      end
    end
  end
end

---The end of the story, always visible, so the way is clear from the start.
local function ending(page, state)
  for i, entry in ipairs(state.pages) do
    local title, done
    if entry.kind == "final" then
      title, done = "Final question", state.record.final_question ~= nil
    elseif entry.kind == "answers" then
      title, done =
        "Answers", vim.iter(talk.pages(state)):all(function(at)
          return talk.is_open(state, at) or talk.is_complete(state, at)
        end)
    elseif entry.kind == "approve" then
      title, done = "Approve", state.record.status == "approved"
    end
    if title then
      local current, icon = i == state.index, icons[done and "understood" or "todo"]
      page:add(
        with_cards(page, state, i, {
          { current and "▶ " or "  ", "NewcodeCurrent" },
          { icon[1] .. " ", icon[2] },
          { title, current and "NewcodeCurrent" or nil },
        }),
        { page = i }
      )
      if current then
        page.cursor = #page.lines
      end
    end
  end
end

---The card of an exercise, when it is open, and where the next closed one is.
local function card_of(page, state, id)
  local list = state.cards()
  for _, card in ipairs(list) do
    if card.id == id and card.open then
      page:blank()
      for _, parts in ipairs(cards.box(card, page.width - 1)) do
        page:add(parts)
      end
      local following = cards.next_closed(list)
      if following then
        local where = following.number and ("Step %d"):format(following.number) or "The final question"
        page:add({ { "Next  ", "NewcodeKey" }, { where .. " has a closed card □" } }, { page = following.page })
      end
    end
  end
end

---What an exercise changed in your rating, at the moment you solve it.
local function reward(page, state, id, title, hl)
  local got = state.result(id)
  if not got then
    return
  end
  local up = got.change > 0
  local change = ("%s %+d"):format(up and "▲" or "▼", got.change)
  page:blank()
  page:add({ { title, hl } })
  page:add({
    { got.label .. "  " },
    { tostring(got.rating), "NewcodeStrong" },
    { "  " .. (got.change == 0 and "no change" or change), up and "NewcodeDone" or "NewcodeWarn" },
  })
end

---The main ideas of a question. A missing one shows only where to read, until the
---answer is open.
---@param fixed boolean? you cannot mark ideas here
local function idea_list(page, state, at, fixed)
  local question, entry = talk.question(state, at), talk.answer(state, at)
  local found = entry and entry.ideas_found or {}
  local by_hand = entry and entry.compared_by == "developer" and not fixed
  local open = talk.is_open(state, at)
  for _, idea in ipairs(question.ideas) do
    local has = vim.list_contains(found, idea.id)
    local icon = icons[has and "understood" or "todo"]
    local number = idea.step and state.number(idea.step)
    local target = number and { page = number + 1 } or nil
    if has or open then
      local where = open and number and not by_hand and ("  step %d"):format(number) or ""
      page:add(
        { { icon[1] .. " ", icon[2] }, { idea.text }, { where, "NewcodeLink" } },
        by_hand and { idea = idea.id, entry = entry } or open and target or nil
      )
    else
      local text = "One idea is missing." .. (number and (" Read step %d again."):format(number) or "")
      page:add({ { "○ ", "NewcodeWarn" }, { text, "NewcodeWarn" } }, target)
    end
  end
end

---The way to the right answer, or how many tries are left before it opens.
local function show_option(page, state, at)
  local entry, left = talk.answer(state, at), talk.tries_left(state, at)
  if not left or talk.is_open(state, at) or talk.is_complete(state, at) or (entry and state.waiting[entry]) then
    return
  elseif left > 0 then
    local more = entry and "more " or ""
    local text = ("The answer opens after %d %s%s."):format(left, more, left == 1 and "try" or "tries")
    page:add({ { text, "NewcodeMuted" } })
  else
    action(page, "Show the answer. Then new answers do not count", { act = "show" })
  end
end

---A question of the AI, the answer, and what is missing in it.
local function dialog(page, state, at)
  local question, entry = talk.question(state, at), talk.answer(state, at)
  if not entry then
    if at.step and state.keys.reply then
      page:add({ { state.keys.reply, "NewcodeKey", raw = true }, { "  answer in your own words", "NewcodeMuted" } })
    end
    if talk.is_open(state, at) then
      page:blank()
      page:add({ { "The answer", "NewcodeHeading" } })
      idea_list(page, state, at)
    elseif at.step then
      show_option(page, state, at)
    end
    return
  end
  page:blank()
  page:add({ { "You", "NewcodeYou" } })
  page:text(entry.answer)
  page:blank()
  if state.waiting[entry] then
    return page:add({ { "… the AI reads your answer", "NewcodeMuted" } })
  end
  local found = entry.ideas_found or {}
  local by_hand = entry.compared_by == "developer"
  if state.errors[entry] then
    page:add({ { "The AI did not answer: " .. state.errors[entry], "NewcodeWarn", raw = true } })
  end
  if by_hand then
    page:add({ { "Compare it yourself. <cr> marks an idea that you had:", "NewcodeMuted", raw = true } })
  else
    page:add({ { "AI", "NewcodeHeading" } })
    page:add(("You have %d of %d main ideas."):format(#found, #question.ideas))
  end
  idea_list(page, state, at)
  if entry.feedback and entry.feedback ~= "" then
    page:blank()
    page:text(entry.feedback)
  end
  local part = (entry.best_found or 0) / #question.ideas
  local title = part == 1 and "✓ Solved" or part >= 0.5 and "Half right" or "Not yet. Try again"
  if entry.after_answer then
    page:blank()
    page:add({ { "You saw the answer before, so this one does not count.", "NewcodeMuted" } })
  else
    reward(page, state, talk.id(at), title, part == 1 and "NewcodeDone" or "NewcodeWarn")
  end
  card_of(page, state, talk.id(at))
  if at.step and entry.ai_is_wrong then
    page:heading("Your note: the AI is wrong")
    page:text(entry.ai_is_wrong)
  elseif at.step and entry.compared_by == "ai" and part < 1 then
    page:blank()
    action(page, "The AI is wrong, add a note", { act = "note" })
  end
  if at.step then
    show_option(page, state, at)
  end
end

---Questions of the developer, with the answers of the AI.
local function asked(page, state, at)
  local list = talk.asked(state, at)
  if #list == 0 then
    return
  end
  page:heading("You asked")
  for i, entry in ipairs(list) do
    if i > 1 then
      page:blank()
    end
    page.ask = { #page.lines + 1 }
    page:text(entry.ask, "NewcodeYou")
    if state.waiting[entry] then
      page:add({ { "… the AI reads the code", "NewcodeMuted" } })
    elseif entry.answer then
      page:text(entry.answer)
    else
      local why = state.errors[entry] or "no answer yet"
      page:add({ { why .. ". <cr> asks again", "NewcodeWarn", raw = true } }, { retry = entry })
    end
    page.ask[2] = #page.lines
  end
end

local function final_page(page, state, at)
  page.at_choices = true
  page:add({ { "Final question, in your own words", "NewcodeMuted" } })
  page:blank()
  page:text(talk.question(state, at).ask, "NewcodeTitle")
  page:blank()
  dialog(page, state, at)
  local entry = talk.answer(state, at)
  if entry and entry.ai_is_wrong then
    page:heading("Your note: the AI is wrong")
    page:text(entry.ai_is_wrong)
  end
  page:blank()
  if not entry then
    action(page, "Answer", { act = "reply" })
  elseif not state.waiting[entry] then
    action(page, "Change my answer", { act = "reply" })
    if entry.compared_by == "ai" then
      action(page, "The AI is wrong, add a note", { act = "note" })
    end
  end
  show_option(page, state, at)
  action(page, "See the answers of this story", { act = "next" })
  page:add({
    { "This never blocks you. After you see an answer, a new one does not change your rating.", "NewcodeMuted" },
  })
end

---Every question with the right answer, so no story ends with an open question.
local function answers_page(page, state)
  page:add({ { "The answers", "NewcodeTitle" } })
  for i, at in ipairs(state.pages) do
    local question = talk.question(state, at)
    if question then
      local entry, first = talk.answer(state, at), #page.lines + 2
      page:blank()
      local title = at.step and ("%d  %s"):format(i - 1, at.step.title) or "Final question"
      page:add({ { title, "NewcodeLink" } }, { page = i })
      page:text(question.ask)
      page:blank()
      if entry then
        page:add({ { "You  ", "NewcodeYou" }, { (entry.answer:gsub("\n", " ")) } })
      else
        page:add({ { "You did not answer it.", "NewcodeMuted" } })
      end
      if entry and state.waiting[entry] then
        page:add({ { "… the AI reads your answer", "NewcodeMuted" } })
      elseif talk.is_open(state, at) or talk.is_complete(state, at) then
        idea_list(page, state, at, true)
      else
        action(page, "Show the answer", { show = i })
      end
      if state.last_shown == i then
        page.shown = { first, #page.lines }
      end
    end
  end
  page:blank()
  action(page, "Go to approve", { act = "next" })
end

local function row(page, name, value, hl)
  page:add({ { name .. (" "):rep(math.max(1, 16 - #name)), "NewcodeMuted" }, { value, hl } })
end

local function approve_page(page, state)
  page.at_choices = true
  local record, open = state.record, talk.open_steps(state)
  local steps = state.steps
  if record.status == "approved" then
    page:add({ { "You approved this change", "NewcodeDone" } })
    page:text((record.approved_at or ""):gsub("T.*", ""), "NewcodeMuted")
  elseif #open == 0 then
    page:add({ { "You know this change. Approve it?", "NewcodeTitle" } })
  else
    page:add({ { ("Approve with %d step%s not understood?"):format(#open, #open == 1 and "" or "s"), "NewcodeTitle" } })
  end
  page:blank()
  page:text(state.story.overview.summary)

  page:heading("The record will say")
  row(
    page,
    "Main steps",
    ("%d of %d understood"):format(#steps - #open, #steps),
    #open == 0 and "NewcodeDone" or "NewcodeWarn"
  )
  if record.mode == "fast" then
    row(page, "Reading", "fast, without exercises", "NewcodeWarn")
  end
  for _, item in ipairs(open) do
    page:add(
      { { ("  %d  %s: %s"):format(item.number, item.step.title, item.reason), "NewcodeWarn" } },
      { page = item.index }
    )
  end
  for _, step in ipairs(steps) do
    if step.your_turn then
      local turn = record.turns[step.id]
      local runs = turn and tonumber(turn.failed_runs) or 0
      local value = not turn and "nothing written or checked yet"
        or ("%s, help: %s, %d failed run%s"):format(
          turn.written_by == "ai" and "written by the AI" or "written by you",
          turn.help == "body" and "none" or turn.help or "none",
          runs,
          runs == 1 and "" or "s"
        )
      row(page, "Your turn", value, turn and turn.passed and turn.written_by ~= "ai" and "NewcodeDone" or "NewcodeWarn")
      if turn and turn.kept then
        row(page, "", kept_words[turn.kept])
      end
    end
  end
  local answered, total = talk.count(state)
  if total > 0 then
    row(
      page,
      "Questions",
      ("%d of %d answered"):format(answered, total),
      answered == total and "NewcodeDone" or "NewcodeWarn"
    )
  end
  local final = state.story.final_question
  if final then
    local entry = record.final_question
    local found = entry and (entry.after_answer and entry.best_found or #(entry.ideas_found or {}))
    local value = entry and ("%d of %d ideas"):format(found or 0, #final.ideas) or "not answered"
    row(page, "Final question", value, entry and "NewcodeDone" or "NewcodeWarn")
  end
  local seen = #vim.tbl_filter(function(at)
    return talk.seen(state, at) ~= nil
  end, talk.pages(state))
  if seen > 0 then
    row(page, "Answers seen", ("%d of %d"):format(seen, #talk.pages(state)))
  end
  local summary = cards.summary(state.cards())
  if summary.total > 0 then
    local gold = summary.gold and ", the gold one too" or summary.gold == false and ", the gold one is closed" or ""
    local value = ("%d of %d open%s"):format(summary.open, summary.total, gold)
    row(page, "Cards", value, summary.open == summary.total and "NewcodeDone" or nil)
  end
  if #state.problems > 0 then
    row(page, "Not explained", ("%d, see :Newcode check"):format(#state.problems), "NewcodeFail")
  end
  if #(state.story.follow_ups or {}) > 0 then
    page:heading("Follow-up, not in this change")
    for _, text in ipairs(state.story.follow_ups) do
      page:text(text)
    end
  end

  page:blank()
  if open[1] then
    action(page, ("Read step %d"):format(open[1].number), { page = open[1].index })
  end
  local files = #state.unstaged
  local anyway = (#open > 0 or #state.problems > 0) and " anyway" or ""
  if files > 0 then
    action(
      page,
      ("Approve%s, and stage %d file%s in git"):format(anyway, files, files == 1 and "" or "s"),
      { act = "approve_stage" }
    )
  end
  action(page, ("Approve%s%s"):format(anyway, files > 0 and ", without git" or ""), { act = "approve" })
  action(page, "Send back to the AI", { act = "send_back" })
  action(page, "Not now", { act = "close" })
end

---The first decision of a story: learn with exercises, or read it fast.
local function reading(page, state)
  local record = state.record
  if state.must_choose() then
    local turns, questions = mode.count(state.story)
    local parts = {}
    if turns > 0 then
      parts[#parts + 1] = ("write %d part%s"):format(turns, turns == 1 and "" or "s")
    end
    if questions > 0 then
      parts[#parts + 1] = ("answer %d question%s"):format(questions, questions == 1 and "" or "s")
    end
    page.at_choices = true
    page:add({ { "How do you want to read this change?", "NewcodeHeading" } })
    action(page, "Learn: " .. table.concat(parts, " and "), { act = "learn" })
    action(page, "Fast: only read, nothing counts", { act = "fast" })
    page:blank()
  elseif record.mode == "fast" and record.status ~= "approved" then
    page:add({ { "You read it fast. The AI wrote your part.", "NewcodeMuted" } })
    action(page, "Change to learn", { act = "learn" })
    page:blank()
  end
end

---An old card comes back with its question. Not answering it costs nothing.
local function returning(page, state)
  local review = state.review
  if not review or state.record.mode == "fast" then
    return
  end
  local card, answered = review.card, review.answered
  page.review = { #page.lines + 1 }
  page:add({ { "A card comes back", "NewcodeHeading" }, { " · " .. card.label, "NewcodeMuted" } })
  if not answered then
    page:text(card.review.ask)
    for choice, number in ipairs(review.order) do
      action(page, card.review.answers[number], { review = choice })
    end
    page:add({ { "Not now? Nothing changes.", "NewcodeMuted" } })
  elseif answered.right then
    page:add({ { "✓ Right. ", "NewcodeDone" }, { ("It comes back in %d days."):format(answered.days) } })
  else
    page:add({ { "✗ Not this one. ", "NewcodeWarn" }, { ("It comes back in %d days."):format(answered.days) } })
    page:add({ { "The right answer: " }, { card.review.answers[card.review.right], "NewcodeStrong", raw = true } })
    for _, parts in ipairs(cards.box(card, page.width - 1)) do
      page:add(parts)
    end
  end
  page.review[2] = #page.lines
  page:blank()
end

local function overview(page, state)
  local record = state.record
  if record.status == "approved" then
    page:add({ { "Approved on " .. (record.approved_at or ""):gsub("T.*", ""), "NewcodeDone" } })
    page:blank()
  elseif record.status == "sent_back" then
    page:add({ { "Sent back. Waiting for a new version from the AI.", "NewcodeWarn" } })
    page:blank()
  end
  reading(page, state)
  returning(page, state)
  local summary = cards.summary(state.cards())
  local closed = summary.total - summary.open
  if closed > 0 then
    local text = ("%d closed card%s □"):format(closed, closed == 1 and "" or "s")
    page:add({ { text .. (summary.gold == false and ", and 1 of them is gold" or ""), "NewcodeMuted" } })
    page:blank()
  end
  local view = state.story.overview
  page:add({ { "The global view", "NewcodeTitle" } })
  page:blank()
  page:text(view.summary)
  if #(view.decisions or {}) > 0 then
    page:heading("Decisions")
    for _, decision in ipairs(view.decisions) do
      page:add({ { decision.title, "NewcodeStrong" } })
      page:text(decision.why)
    end
  end
  if #(view.watch_out or {}) > 0 then
    page:heading("Watch out")
    for _, text in ipairs(view.watch_out) do
      page:text(text)
    end
  end
  if #state.problems > 0 then
    page:heading(("Problems in this story: %d"):format(#state.problems))
    for _, problem in ipairs(state.problems) do
      page:add({ { problem.text, "NewcodeWarn", raw = true } }, problem.file and { problem = problem } or nil)
    end
  end
  if #state.only_spaces > 0 then
    page:blank()
    for _, found in ipairs(state.only_spaces) do
      page:add({ { found.text, "NewcodeMuted", raw = true } }, { problem = found })
    end
  end
end

---Your version and the AI version, after your checks pass.
local function compare(page, state, step, turn)
  if not state.compare then
    local text = kept_words[turn.kept]
    if text then
      page:add({ { text, "NewcodeMuted" }, { turn.note and " " .. turn.note or "", "NewcodeMuted" } })
    elseif state.keys.compare then
      page:add({ { state.keys.compare, "NewcodeKey", raw = true }, { "  compare with the AI version", "NewcodeMuted" } })
    end
    return
  end
  page:heading("Compare with the AI version")
  page.compare = { #page.lines }
  if state.compare.same then
    page:text("It is the same as yours.")
    action(page, "Close", { act = "compare_close" })
  else
    page:text("Both pass the checks. Below your code you see the AI version.")
    if step.your_turn.compare then
      page:blank()
      page:text(step.your_turn.compare)
    end
    page:blank()
    action(page, "Keep mine", { act = "keep" })
    action(page, "Take the AI version", { act = "take" })
    if state.agent then
      action(page, "Discuss it first", { act = "ask" })
    end
  end
  page.compare[2] = #page.lines
end

local function set_up(page, state)
  if state.can_allow() then
    action(page, "See the commands of this project and allow them", { act = "allow" })
  else
    action(page, "Show a prompt for your AI agent to set up the tests", { act = "setup" })
  end
end

local function checks(page, state, step)
  local run = state.checks(step)
  if not run then
    page:add({ { "This step has no checks. Nothing verifies your code.", "NewcodeWarn" } })
    if not state.can_verify(step) then
      set_up(page, state)
    end
    return
  end
  page:heading("Checks")
  for _, item in ipairs(run.items) do
    local icon = icons[item.state]
    page:add({ { icon[1] .. " ", icon[2] }, { item.name, raw = true } }, { output = step })
    if item.state == "fail" and item.expected and item.actual then
      page:add({ { ("  expected %s, got %s"):format(item.expected, item.actual), "NewcodeMuted", raw = true } })
    elseif item.state == "fail" and item.message and item.message ~= "" then
      page:add({ { "  " .. item.message, "NewcodeMuted", raw = true } })
    elseif item.state == "missing" then
      page:add({ { "  this test did not run", "NewcodeMuted" } })
    end
  end
  local keys = state.keys
  local skip = keys.skip and (", or skip with " .. keys.skip) or ""
  if run.error then
    page:add({ { run.error, "NewcodeWarn", raw = true } })
    if run.no_command then
      set_up(page, state)
    end
    if run.output then
      page:add({ { "<cr> on a check shows the output.", "NewcodeMuted", raw = true } })
    end
  elseif run.state == "todo" then
    page:add({ { "Write your part and save the file to run them.", "NewcodeMuted" } })
  elseif run.state == "fail" then
    page:add({
      { "Fix your code and save" .. skip .. ". <cr> on a check shows the output.", "NewcodeMuted", raw = true },
    })
  elseif run.state == "pass" and keys.done then
    page:add({ { "All checks pass. Press " .. keys.done .. ".", "NewcodeDone", raw = true } })
    reward(page, state, "turn:" .. step.id, "✓ Solved", "NewcodeDone")
    card_of(page, state, "turn:" .. step.id)
  end
  local turn = state.record.turns[step.id]
  if turn and turn.passed and turn.written_by ~= "ai" then
    compare(page, state, step, turn)
  end
end

---Help used so far, and what the next help does.
local function ladder(page, state, step)
  local turn = state.record.turns[step.id]
  local rung, hints = help.used(turn)
  page:heading("Help")
  for i = 1, hints do
    page:text(("Hint %d: %s"):format(i, step.your_turn.hints[i] or ""))
  end
  if rung == "gaps" then
    for _, gap in ipairs(help.gaps(step.your_turn)) do
      page:add({ { gap.mark .. "  ", "NewcodeWarn", raw = true }, { gap.ask } })
    end
    page:add({ { "<Tab> jumps to the next gap.", "NewcodeMuted", raw = true } })
  elseif rung == "ai" then
    page:add({ { "The AI wrote this step.", "NewcodeWarn" } })
  end
  local more = help.next(step, turn)
  if more and state.keys.help and not (turn and turn.passed) then
    page:add({ { state.keys.help, "NewcodeKey", raw = true }, { "  " .. more.text .. ".", "NewcodeMuted" } })
  end
end

local function level(exercise)
  return exercise.level and " · level " .. exercise.level or ""
end

---Where the code of the step is. Right below the text, so you see at once where to go.
local function code_list(page, state, step)
  if #step.code == 0 then
    return
  end
  page:blank()
  page:add({ { "Code  ", "NewcodeHeading" }, { "<cr> go there   p only show it", "NewcodeMuted", raw = true } })
  for _, place in ipairs(state.places(step)) do
    local target = { code = place.entry }
    page:add({ { place.label, place.error and "NewcodeWarn" or "NewcodeLink", raw = true } }, target)
    if place.entry.note then
      page:add({ { "  " .. place.entry.note, "NewcodeMuted" } }, target)
    end
  end
end

---Names and what they mean, in two columns.
local function columns(page, title, list, name)
  if #(list or {}) > 0 then
    page:heading(title)
    for _, item in ipairs(list) do
      local gap = (" "):rep(math.max(2, 16 - vim.fn.strdisplaywidth(item[name])))
      page:add({ { item[name], "NewcodeCode", raw = true }, { gap .. item.means, raw = true } })
    end
  end
end

---What to write: the goal, the values you have, examples, and for easy ones the plan.
local function exercise(page, turn, link)
  page:heading("Your turn" .. level(turn))
  page:text(turn.goal, nil, nil, link)
  columns(page, "You have", turn.given, "name")
  if #(turn.examples or {}) > 0 then
    page:heading("Examples")
    for _, example in ipairs(turn.examples) do
      page:add({
        { example.input, raw = true },
        { "  →  ", "NewcodeMuted" },
        { example.result, "NewcodeStrong", raw = true },
      })
    end
  end
  if #(turn.pseudo or {}) > 0 and level_mod.shows_plan(turn.level) then
    page:heading("The plan, in words")
    for _, line in ipairs(turn.pseudo) do
      page:add({ { line, raw = true } })
    end
  end
  columns(page, "Syntax, free notes", turn.syntax, "code")
end

local function step_page(page, state, step)
  local function link(name)
    return state.link(step, name)
  end
  page:add({ { step.title, "NewcodeTitle" } })
  if record_mod.state(state.record, step) == "changed" then
    page:add({ { "The AI changed this step. Read it again.", "NewcodeWarn" } })
  end
  page:blank()
  page:text(step.text, nil, nil, link)
  code_list(page, state, step)
  if step.turn_before and not step.your_turn then
    page:blank()
    page:add({ { "You swapped this turn, so the AI wrote this part.", "NewcodeWarn" } })
  end
  if step.concept then
    page:heading("Concept: " .. step.concept.title)
    page:text(step.concept.text, nil, nil, link)
  end
  if step.your_turn then
    exercise(page, step.your_turn, link)
    page.turn = { #page.lines + 1 }
    checks(page, state, step)
    page.turn[2] = #page.lines
    ladder(page, state, step)
  end
  local at = state.pages[state.index]
  if step.question then
    page:heading("Question" .. (step.question.kind == "business" and " · business" or "") .. level(step.question))
    page.reply = { #page.lines }
    page:text(step.question.ask)
    dialog(page, state, at)
    page.reply[2] = #page.lines
  end
  asked(page, state, at)
end

---Short summary when no step is open, or nil.
function M.finished(state)
  local open, skipped = record_mod.count(state.record, state.steps)
  local total = #state.steps
  if open > 0 then
    return nil
  elseif skipped > 0 then
    return { ("  %d understood, %d skipped"):format(total - skipped, skipped), "NewcodeWarn" }
  end
  return { ("  ✓ all %d understood"):format(total), "NewcodeDone" }
end

local function position(state, at)
  if at.step then
    return ("Step %d of %d"):format(state.index - 1, #state.steps)
  end
  return ({ overview = "Start here", final = "Final question", answers = "Answers", approve = "Last page" })[at.kind]
end

---The keys, two in each line.
local function footer(page, state, at, width)
  local keys = state.keys
  local list = { { keys.next, "next" }, { keys.prev, "previous" } }
  if at.step then
    vim.list_extend(list, { { keys.next_change, "next change" }, { keys.prev_change, "previous change" } })
    vim.list_extend(list, { { keys.done, "understood" }, { keys.skip, "skip" }, { keys.undo, "open again" } })
    if state.agent and not state.story.hidden then
      list[#list + 1] = { keys.swap, "write this code" }
    end
  end
  if talk.question(state, at) then
    list[#list + 1] = { keys.reply, "answer" }
  end
  if at.kind ~= "approve" then
    list[#list + 1] = { state.agent and keys.ask, "ask the AI" }
  end
  list[#list + 1] = { state.story.overview.map and keys.map, "map" }
  list = vim.tbl_filter(function(key)
    return key[1]
  end, list)
  page:blank()
  page:add({ { ("─"):rep(width), "NewcodeMuted" } })
  local half = math.floor(width / 2)
  for i = 1, #list, 2 do
    local left, right = list[i], list[i + 1]
    local gap = (" "):rep(math.max(2, half - #left[1] - #left[2] - 1))
    page:add({
      { left[1], "NewcodeKey", raw = true },
      { " " .. left[2] .. (right and gap or ""), "NewcodeMuted" },
      { right and right[1] or "", "NewcodeKey", raw = true },
      { right and " " .. right[2] or "", "NewcodeMuted" },
    })
  end
end

---@return table page lines, marks, links (names in the text), targets (by line number), cursor, first_action,
--- last_action, and the first and last line of the parts `turn`, `reply`, `ask`, `compare`,
--- `review`, `shown`
function M.build(state, width)
  local page = M.page(width)
  local at = state.pages[state.index]
  page:add({ { state.story.title, "NewcodeHeading" } })
  page:add({ { position(state, at), "NewcodeMuted" }, M.finished(state) or { "" } })
  if state.preparing then
    page:add({ { "… the AI prepares your new turn", "NewcodeWarn" } })
  end
  page:blank()
  step_list(page, state)
  ending(page, state)
  page:add({ { ("─"):rep(width), "NewcodeMuted" } })
  if at.step then
    if #state.problems > 0 then
      local count = #state.problems
      page:add({
        { ("%d problem%s in this story. See :Newcode check"):format(count, count == 1 and "" or "s"), "NewcodeWarn" },
      })
      page:blank()
    end
    step_page(page, state, at.step)
  elseif at.kind == "final" then
    final_page(page, state, at)
    asked(page, state, at)
  elseif at.kind == "answers" then
    answers_page(page, state)
    asked(page, state, at)
  elseif at.kind == "approve" then
    approve_page(page, state)
  else
    overview(page, state)
    asked(page, state, at)
  end
  footer(page, state, at, width)
  return page
end

return M
