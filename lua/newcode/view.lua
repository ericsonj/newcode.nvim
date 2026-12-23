-- The session: story panel on the left, the real file on the right, in a tab.
local anchor = require("newcode.anchor")
local changes = require("newcode.changes")
local check = require("newcode.check")
local config = require("newcode.config")
local game = require("newcode.game")
local git = require("newcode.git")
local agent = require("newcode.agent")
local cards = require("newcode.cards")
local help = require("newcode.help")
local input = require("newcode.input")
local links_mod = require("newcode.links")
local map_mod = require("newcode.map")
local mode = require("newcode.mode")
local panel = require("newcode.panel")
local record_mod = require("newcode.record")
local process = require("newcode.process")
local runner = require("newcode.runner")
local swap = require("newcode.swap")
local talk = require("newcode.talk")

local M = {}
local ns = vim.api.nvim_create_namespace("newcode")
local ns_panel = vim.api.nvim_create_namespace("newcode_panel")

---The open session, or nil.
local S

local links = {
  NewcodeTitle = "Title",
  NewcodeHeading = "Function",
  NewcodePath = "Directory",
  NewcodeCode = "Function",
  NewcodeLink = "Underlined",
  NewcodeMuted = "Comment",
  NewcodeKey = "Special",
  NewcodeDone = "DiagnosticOk",
  NewcodeWarn = "DiagnosticWarn",
  NewcodeCurrent = "DiagnosticWarn",
  NewcodeFail = "DiagnosticError",
  NewcodeGold = "DiagnosticWarn",
  NewcodeYou = "Statement",
  NewcodeAdd = "DiffAdd",
  NewcodeDelete = "DiffDelete",
}

local function highlights()
  for name, link in pairs(links) do
    vim.api.nvim_set_hl(0, name, { link = link, default = true })
  end
  -- Some configs dim windows without focus. The story must stay easy to read,
  -- so its text keeps the normal color, on whatever background the window has.
  local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  vim.api.nvim_set_hl(0, "NewcodeText", { fg = normal.fg, default = true })
  vim.api.nvim_set_hl(0, "NewcodeStrong", { fg = normal.fg, bold = true, default = true })
end

function M.is_open()
  return S ~= nil
end

local function valid()
  return S and vim.api.nvim_win_is_valid(S.panel_win) and vim.api.nvim_win_is_valid(S.code_win)
end

---Text of a file as the developer sees it now, unsaved edits included.
local function lines_of(entry)
  if entry.side == "old" then
    return git.split(S.source.old(entry.file) or "")
  end
  local path = git.path(S.root, entry.file)
  local buf = path and vim.fn.bufnr("^" .. vim.fn.escape(path, "\\*?[]{},") .. "$") or -1
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  return git.split(S.source.new(entry.file) or "")
end

---Where each code entry of a step is, for the list in the panel.
local function places(step)
  return vim.tbl_map(function(entry)
    local first, last = anchor.resolve(lines_of(entry), entry)
    if not first then
      return { entry = entry, error = true, label = ("%s, code %s"):format(entry.file, last) }
    end
    local range = last > first and ("%d-%d"):format(first, last) or tostring(first)
    return { entry = entry, label = ("%s:%s%s"):format(entry.file, range, entry.side == "old" and " (deleted)" or "") }
  end, step.code)
end

---Where a name in the text of a step goes. See links.lua.
local function find_link(step, name)
  return links_mod.find(step, name, function(entry)
    -- One page asks for the same files many times.
    S.texts[entry.file] = S.texts[entry.file] or lines_of(entry)
    return S.texts[entry.file]
  end)
end

local function render()
  S.texts = {}
  local width = vim.api.nvim_win_get_width(S.panel_win)
  local page = panel.build(S, width)
  S.targets, S.links = page.targets, page.links
  vim.bo[S.panel_buf].modifiable = true
  vim.api.nvim_buf_set_lines(S.panel_buf, 0, -1, false, page.lines)
  vim.bo[S.panel_buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(S.panel_buf, ns_panel, 0, -1)
  for _, mark in ipairs(page.marks) do
    vim.api.nvim_buf_set_extmark(S.panel_buf, ns_panel, mark.row, mark.from, { end_col = mark.to, hl_group = mark.hl })
  end
  vim.api.nvim_win_call(S.panel_win, function()
    -- The last pages are a list of choices, so the cursor starts on the first.
    local line = page.at_choices and page.first_action or page.cursor
    local from, to = line, line
    if S.reveal and page[S.reveal] then
      from, to = page[S.reveal][1], page[S.reveal][2] -- the newest answer
    elseif line == page.first_action then
      to = page.last_action
    end
    local function rows(first, last)
      return vim.api.nvim_win_text_height(0, { start_row = first - 1, end_row = last - 1 }).all
    end
    local top, height = 1, vim.api.nvim_win_get_height(0)
    while top < from and rows(top, to) > height do
      top = top + 1
    end
    -- 'scrolloff' would move the view again.
    vim.wo[0][0].scrolloff = 0
    if S.reveal == "compare" then
      line = page.first_action or from
    elseif S.reveal then
      line = from
    end
    vim.fn.winrestview({ lnum = line, col = 0, topline = top })
  end)
  map_mod.render(S)
end

local function virtual(lines)
  local tab = (" "):rep(vim.bo.tabstop)
  return vim.tbl_map(function(line)
    local text = line:gsub("\t", tab)
    return { { text .. (" "):rep(math.max(0, vim.o.columns - vim.fn.strdisplaywidth(text))), "NewcodeDelete" } }
  end, lines)
end

---Show the change and the lines of the current step in a code buffer.
local function decorate(buf, file)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  S.buffers[buf] = file
  S.above[buf] = 0
  local old = git.split(S.source.old(file) or "")
  local new = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for _, hunk in ipairs(git.hunks(old, new)) do
    local os, on, start, count = unpack(hunk)
    for i = start, start + count - 1 do
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { line_hl_group = "NewcodeAdd", priority = 10 })
    end
    if on > 0 then
      -- A pure deletion sits after line `start`. A replacement sits above it.
      local below = count == 0 and start > 0
      if not below and start <= 1 then
        S.above[buf] = on
      end
      vim.api.nvim_buf_set_extmark(buf, ns, math.max(start, 1) - 1, 0, {
        virt_lines = virtual(vim.list_slice(old, os, os + on - 1)),
        virt_lines_above = not below,
      })
    end
  end
  local step = S.pages[S.index].step
  for _, entry in ipairs(step and step.code or {}) do
    if entry.file == file and entry.side ~= "old" then
      local first, last = anchor.resolve(new, entry)
      for i = first or 1, first and math.min(last, #new) or 0 do
        vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {
          sign_text = "▌",
          sign_hl_group = "NewcodeCurrent",
          priority = 100,
        })
      end
    end
  end
end

---The changes of the file in a buffer, compared with the base of the story.
local function changes_of(buf)
  local file, tick = S.buffers[buf], vim.api.nvim_buf_get_changedtick(buf)
  if not file then
    return {}
  end
  local known = S.changes[buf]
  if not known or known.tick ~= tick then
    local old = git.split(S.source.old(file) or "")
    known = { tick = tick, list = changes.list(old, vim.api.nvim_buf_get_lines(buf, 0, -1, false)) }
    S.changes[buf] = known
  end
  return known.list
end

---Neovim remembers the bar of a window for each file, so it must go before the file
---leaves the window. If not, it comes back in your own windows after the story.
local function clear_bar()
  if S.bar and vim.api.nvim_win_is_valid(S.code_win) then
    vim.wo[S.code_win][0].winbar = S.winbar
  end
  S.bar = nil
end

---Above the code: where you are in the changes of this file, and the keys to move.
local function show_bar()
  if S.compare then
    return -- the comparison has its own bar
  end
  local list = changes_of(vim.api.nvim_win_get_buf(S.code_win))
  if #list == 0 then
    return clear_bar()
  end
  local at = changes.at(list, vim.api.nvim_win_get_cursor(S.code_win)[1])
  local count = at and ("change %d of %d"):format(at, #list) or #list == 1 and "1 change" or #list .. " changes"
  local text = "%#NewcodeHeading# " .. count
  local keys = config.options.keys
  for _, key in ipairs({ { keys.next_change, "next" }, { keys.prev_change, "previous" } }) do
    if key[1] then
      text = ("%s%%#NewcodeMuted# · %%#NewcodeKey#%s%%#NewcodeMuted# %s"):format(
        text,
        key[1]:gsub("%%", "%%%%"),
        key[2]
      )
    end
  end
  if S.bar ~= text then
    S.bar = text
    vim.wo[S.code_win][0].winbar = text
  end
end

---Line in the new file where a deleted line used to be.
local function deleted_at(file, old_line)
  local old, new = git.split(S.source.old(file) or ""), lines_of({ file = file })
  local shift = 0
  for _, hunk in ipairs(git.hunks(old, new)) do
    local os, on, start, count = unpack(hunk)
    if on > 0 and old_line >= os and old_line < os + on then
      return math.max(start, 1)
    elseif os + on <= old_line then
      shift = shift + count - on
    end
  end
  return math.max(old_line + shift, 1)
end

---A file that only exists in the base commit.
local function deleted_buffer(file)
  local name = ("newcode://base/%s"):format(file)
  local buf = vim.fn.bufadd(name)
  if not S.deleted[buf] then
    vim.fn.bufload(buf)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].swapfile = false
    vim.bo[buf].modifiable = true
    local lines = git.split(S.source.old(file) or "")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.bo[buf].filetype = vim.filetype.match({ filename = file }) or ""
    for i = 1, #lines do
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { line_hl_group = "NewcodeDelete" })
    end
    S.deleted[buf] = true
  end
  return buf
end

---Put the cursor of the code window on some lines, with all of them on the screen.
local function look_at(first, last)
  local buf = vim.api.nvim_win_get_buf(S.code_win)
  vim.api.nvim_win_set_cursor(S.code_win, { first, 0 })
  vim.api.nvim_win_call(S.code_win, function()
    local tall = last - first > vim.api.nvim_win_get_height(0) / 2
    vim.cmd("normal! " .. (tall and "zt" or "zz"))
    -- Neovim hides virtual lines above line 1 unless the view asks for them, with
    -- their exact number.
    local above = S.above[buf] or 0
    if above > 0 and vim.fn.line("w0") == 1 then
      vim.fn.winrestview({ topline = 1, topfill = math.min(above, vim.api.nvim_win_get_height(0) - 1) })
    end
  end)
  show_bar()
end

---Open a code entry on the right and put the cursor on it.
---@param lnum integer? another line of the same file
local function show(entry, lnum)
  local path = git.path(S.root, entry.file)
  if not path then
    return vim.notify("newcode: file is outside the repository: " .. entry.file, vim.log.levels.ERROR)
  end
  if not vim.uv.fs_stat(path) then
    if not S.source.old(entry.file) then
      return vim.notify("newcode: file does not exist: " .. entry.file, vim.log.levels.WARN)
    end
    clear_bar()
    vim.api.nvim_win_set_buf(S.code_win, deleted_buffer(entry.file))
    local first = anchor.resolve(lines_of({ file = entry.file, side = "old" }), entry)
    return vim.api.nvim_win_set_cursor(S.code_win, { first or 1, 0 })
  end

  local current = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(S.code_win))
  if vim.fs.normalize(current) ~= vim.fs.normalize(path) then
    clear_bar()
    local known = {}
    for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
      known[info.bufnr] = true
    end
    local ok, err = pcall(vim.api.nvim_win_call, S.code_win, function()
      vim.cmd("keepjumps edit " .. vim.fn.fnameescape(path))
    end)
    if not ok then
      return vim.notify("newcode: " .. tostring(err), vim.log.levels.ERROR)
    end
    local opened = vim.api.nvim_win_get_buf(S.code_win)
    if not known[opened] then
      S.opened[opened] = vim.api.nvim_buf_get_changedtick(opened)
    end
  end
  local buf = vim.api.nvim_win_get_buf(S.code_win)
  decorate(buf, entry.file)

  local first, last = anchor.resolve(lines_of(entry), entry)
  if not first then
    return vim.notify(("newcode: %s, code %s"):format(entry.file, last), vim.log.levels.WARN)
  end
  if lnum then
    first, last = lnum, lnum
  elseif entry.side == "old" then
    first = deleted_at(entry.file, first)
    last = first
  end
  local total = vim.api.nvim_buf_line_count(buf)
  look_at(math.min(math.max(first, 1), total), math.min(last, total))
end

---Files of the change that git would not commit yet.
local function unstaged()
  local changed = {}
  for _, file in ipairs(S.source.changed) do
    changed[file] = true
  end
  return vim.tbl_filter(function(file)
    return changed[file]
  end, git.changed_files(S.root, "HEAD") or {})
end

local function close_compare()
  local compare = S.compare
  S.compare = nil
  if compare and compare.win and vim.api.nvim_win_is_valid(compare.win) then
    vim.api.nvim_win_close(compare.win, true)
  end
  if compare then
    vim.wo[S.code_win][0].winbar = compare.winbar
    show_bar()
  end
end

local function save()
  local ok, err = record_mod.save(S.record_path, S.record)
  if not ok then
    vim.notify("newcode: cannot save the record: " .. tostring(err), vim.log.levels.ERROR)
  end
end

local function go(index)
  close_compare()
  S.index, S.reveal = math.min(math.max(index, 1), #S.pages), nil
  local kind, win = S.pages[S.index].kind, vim.api.nvim_get_current_win()
  if kind == "approve" then
    M.refresh()
    S.unstaged = unstaged()
  elseif kind == "answers" and talk.show_tried(S) then
    save()
  end
  -- The last pages have choices and no code, so you work in the story.
  if kind == "final" or kind == "approve" or (kind == "overview" and S.must_choose()) then
    S.at_choices = true
    vim.api.nvim_set_current_win(S.panel_win)
  elseif S.at_choices then
    S.at_choices = false
    if win == S.panel_win then
      vim.api.nvim_set_current_win(S.code_win)
    end
  end
  map_mod.follow(S)
  render()
  local step = S.pages[S.index].step
  if step and step.code[1] then
    show(step.code[1])
  else
    for buf, file in pairs(S.buffers) do
      if vim.api.nvim_buf_is_valid(buf) then
        decorate(buf, file)
      end
    end
  end
end

local function page_of(step)
  for i, page in ipairs(S.pages) do
    if page.step == step then
      return i
    end
  end
end

function M.next()
  if valid() then
    go(S.index + 1)
  end
end

function M.prev()
  if valid() then
    go(S.index - 1)
  end
end

---Jump to another change of the file on the right. It works from the story too.
local function jump(back)
  if not valid() then
    return
  end
  local list = changes_of(vim.api.nvim_win_get_buf(S.code_win))
  if #list == 0 then
    return vim.notify("newcode: this file has no changes of the story")
  end
  local change = changes.next(list, vim.api.nvim_win_get_cursor(S.code_win)[1], back)
  if not change then
    return vim.notify(("newcode: this is the %s change of this file"):format(back and "first" or "last"))
  end
  vim.api.nvim_win_call(S.code_win, function()
    vim.cmd("normal! m'") -- <C-o> brings you back
  end)
  look_at(change.first, change.last)
end

function M.next_change()
  jump(false)
end

function M.prev_change()
  jump(true)
end

---Last known result of the checks of a step, or nil if it has none.
local function checks_of(step)
  local tests = record_mod.tests(step)
  if not tests then
    return nil
  end
  if not S.runs[step.id] then
    -- From the last session: what failed then, or nothing yet.
    local turn = S.record.turns[step.id]
    local ran = turn ~= nil and turn.passed ~= nil
    local failing = ran and turn.failing or {}
    S.runs[step.id] = {
      state = not ran and "todo" or turn.passed and "pass" or "fail",
      items = vim.tbl_map(function(name)
        local state = not ran and "todo" or vim.list_contains(failing, name) and "fail" or "pass"
        return { name = name, state = state }
      end, tests),
    }
  end
  return S.runs[step.id]
end

---The gold card is rare, so it gets a moment: in the middle of the screen, once. All
---the others only appear in the story, or the reward becomes noise.
local function celebrate(gold)
  if not gold or not valid() or vim.fn.mode() ~= "n" then
    return -- never take the cursor away while you write
  end
  local width = math.min(64, vim.o.columns - 4)
  local buf = vim.api.nvim_create_buf(false, true)
  local box = cards.box(gold, width)
  box[#box + 1] = { { "" } }
  box[#box + 1] = { { "  <cr> go on", "NewcodeMuted" } }
  for row, parts in ipairs(box) do
    local line, marks = "", {}
    for _, part in ipairs(parts) do
      local text = part[1]:gsub("`", "")
      marks[#marks + 1] = { #line, #line + #text, part[2] }
      line = line .. text
    end
    vim.api.nvim_buf_set_lines(buf, row - 1, row == 1 and -1 or row - 1, false, { line })
    for _, mark in ipairs(marks) do
      if mark[3] then
        vim.api.nvim_buf_set_extmark(buf, ns_panel, row - 1, mark[1], { end_col = mark[2], hl_group = mark[3] })
      end
    end
  end
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "newcode-card"
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    width = width,
    height = #box,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - #box) / 2),
    border = "none",
  })
  vim.wo[win].wrap = false
  for _, lhs in ipairs({ "<cr>", "q", "<Esc>" }) do
    vim.keymap.set("n", lhs, "<cmd>close<cr>", { buffer = buf, nowait = true, desc = "Go on" })
  end
end

---Run the checks of a step, then call after(ok).
local function run_checks(step, after)
  local session = S
  local run = { state = "running", items = {} }
  for i, name in ipairs(record_mod.tests(step)) do
    run.items[i] = { name = name, state = "running" }
  end
  local body = swap.body_of(S, step.code[1]) or {}
  local is_try = help.is_try(step.your_turn, table.concat(body, "\n"))
  runner.stop()
  S.runs[step.id] = run
  render()
  runner.run({
    root = S.root,
    file = step.your_turn.checks.file,
    rules = config.options.tests,
    blocked = config.options.blocked,
    timeout = config.options.test_timeout,
    names = record_mod.tests(step),
  }, function(res)
    if S ~= session or S.runs[step.id] ~= run then
      return -- The story was closed, or a newer run started.
    end
    run.output, run.error, run.no_command = res.output, res.error, res.no_command
    local failing = {}
    for _, item in ipairs(run.items) do
      local found = res.results and res.results[item.name] or { state = res.error and "todo" or "missing" }
      item.state, item.expected, item.actual = found.state, found.expected, found.actual
      item.message = found.message
      if item.state ~= "pass" then
        failing[#failing + 1] = item.name
      end
    end
    run.state = res.error and "error" or #failing > 0 and "fail" or "pass"
    run.failing = #failing
    if is_try then
      record_mod.add_try(S.record, step)
    end
    if res.nothing_ran then
      record_mod.forget_run(S.record, step)
    else
      record_mod.set_turn(S.record, step, failing, is_try)
    end
    local gold = game.sync(S, { kind = "step", step = step })
    if run.state == "pass" and S.pages[S.index].step == step then
      S.reveal = "turn" -- the result and the card can be below the visible part
    end
    save()
    render()
    celebrate(gold)
    if after then
      after(run.state == "pass")
    end
  end)
end

---After the last step comes the end of the story, but first the steps still open.
local function advance()
  local following = S.pages[S.index + 1]
  if not following.step then
    for i, page in ipairs(S.pages) do
      local state = page.step and record_mod.state(S.record, page.step)
      if state == "todo" or state == "changed" then
        vim.notify(("newcode: step %d is still open"):format(i - 1))
        return go(i)
      end
    end
  end
  go(S.index + 1)
end

---Mark the step as understood and move on. It never undoes, so pressing twice is safe.
---Code that you write must pass its checks first.
function M.done()
  if not valid() then
    return
  end
  local index, step = S.index, S.pages[S.index].step
  if not step then
    return M.next()
  end
  local function finish()
    record_mod.set(S.record, step, "understood")
    save()
    if S.index == index then
      advance()
    else
      render()
    end
  end
  if not record_mod.tests(step) then
    return finish()
  end
  for buf, file in pairs(S.buffers) do
    for _, entry in ipairs(step.code) do
      if entry.file == file and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified then
        return vim.notify("newcode: save " .. file .. " first", vim.log.levels.WARN)
      end
    end
  end
  run_checks(step, function(ok)
    if ok then
      return finish()
    end
    local run = S.runs[step.id]
    local text = run.error or ("%d of %d checks do not pass"):format(run.failing, #run.items)
    vim.notify("newcode: step not marked. " .. text, vim.log.levels.WARN)
  end)
end

---Leave the step without understanding it. The record says so.
function M.skip()
  local step = valid() and S.pages[S.index].step
  if step then
    record_mod.set(S.record, step, "skipped")
    save()
    advance()
  end
end

---Open the step again.
function M.undo()
  local step = valid() and S.pages[S.index].step
  if step then
    record_mod.set(S.record, step, "todo")
    save()
    render()
  end
end

function M.map()
  if not valid() then
    return
  end
  if map_mod.is_open(S) then
    map_mod.close(S)
    return vim.api.nvim_set_current_win(S.code_win)
  end
  if not S.story.overview.map then
    return vim.notify("newcode: this story has no map")
  end
  map_mod.open(S, {
    show = function(id)
      for i, page in ipairs(S.pages) do
        if page.step and page.step.id == id then
          return go(i)
        end
      end
    end,
    open = M.map,
    close = M.map,
  })
end

---Write the body of the code you own: between the first and the last line.
---The change is a normal edit, so `u` brings your code back.
local function replace_body(step, snippet)
  local place = step.your_turn and step.code[1]
  show(place)
  local buf = vim.api.nvim_win_get_buf(S.code_win)
  local found, last, first = anchor.resolve(vim.api.nvim_buf_get_lines(buf, 0, -1, false), place)
  if not found or S.buffers[buf] ~= place.file then
    vim.notify("newcode: your function was not found in " .. place.file, vim.log.levels.ERROR)
    return false
  end
  vim.api.nvim_set_current_win(S.code_win)
  if snippet then
    vim.api.nvim_buf_set_lines(buf, first, last - 1, false, { "" })
    vim.api.nvim_win_set_cursor(S.code_win, { first + 1, 0 })
    vim.snippet.expand(snippet)
  else
    vim.api.nvim_buf_set_lines(buf, first, last - 1, false, step.your_turn.solution)
  end
  return true
end

---Your code and the AI version of a step, as text.
local function versions(step)
  local place = step.code[1]
  local lines = lines_of(place)
  local _, last, inner = anchor.resolve(lines, place)
  if not inner then
    return nil
  end
  return {
    developer = table.concat(vim.list_slice(lines, inner + 1, last - 1), "\n"),
    ai = table.concat(step.your_turn.solution, "\n"),
    lines = lines,
    inner = inner,
    last = last,
  }
end

---Your version above, the AI version below.
function M.compare()
  if not valid() then
    return
  elseif S.compare then
    close_compare()
    S.reveal = nil
    render()
    return vim.api.nvim_set_current_win(S.code_win)
  end
  local step = S.pages[S.index].step
  local turn = step and step.your_turn and S.record.turns[step.id]
  if not turn or not turn.passed then
    return vim.notify("newcode: you can compare after your checks pass")
  elseif turn.written_by == "ai" then
    return vim.notify("newcode: the AI wrote this step, there is nothing to compare")
  end
  local both = versions(step)
  if not both then
    return vim.notify("newcode: your function was not found", vim.log.levels.ERROR)
  end
  local function plain(text)
    return text:gsub("%s+", " ")
  end
  clear_bar()
  S.compare = { same = plain(both.developer) == plain(both.ai), winbar = S.winbar }
  if not S.compare.same then
    show(step.code[1])
    local ai = vim.list_slice(both.lines, 1, both.inner)
    vim.list_extend(ai, step.your_turn.solution)
    vim.list_extend(ai, vim.list_slice(both.lines, both.last))
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, ai)
    vim.bo[buf].modifiable = false
    vim.bo[buf].bufhidden = "wipe"
    -- Colors without the filetype, so no language server starts for a copy.
    local filetype = vim.bo[vim.api.nvim_win_get_buf(S.code_win)].filetype
    if not pcall(vim.treesitter.start, buf, vim.treesitter.language.get_lang(filetype)) then
      vim.bo[buf].syntax = filetype
    end
    for _, hunk in ipairs(git.hunks(both.lines, ai)) do
      for i = hunk[3], hunk[3] + hunk[4] - 1 do
        vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { line_hl_group = "NewcodeAdd" })
      end
    end
    local win = vim.api.nvim_open_win(buf, false, {
      split = "below",
      win = S.code_win,
      height = math.floor(vim.api.nvim_win_get_height(S.code_win) / 2),
    })
    S.compare.win = win
    vim.wo[S.code_win][0].winbar = "%#NewcodeYou# Your version"
    vim.wo[win][0].winbar = "%#NewcodeHeading# AI version%#NewcodeMuted#  read only"
    vim.wo[win].winfixbuf = true
    vim.api.nvim_win_set_cursor(win, { both.inner, 0 })
    vim.api.nvim_win_call(win, function()
      vim.cmd("normal! zz")
    end)
    vim.keymap.set("n", "q", M.compare, { buffer = buf, nowait = true, desc = "Close comparison" })
  end
  S.reveal = "compare"
  render()
  vim.api.nvim_set_current_win(S.panel_win)
end

---Other code becomes your turn: the function under the cursor, or the selection.
function M.swap()
  if not valid() then
    return
  end
  local function refuse(text)
    vim.notify("newcode: no swap: " .. text, vim.log.levels.WARN)
  end
  local mode = vim.fn.mode()
  local first, last = vim.fn.line("v"), vim.fn.line(".")
  local visual = mode == "v" or mode == "V" or mode == "\22"
  if visual then
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  end
  local buf = vim.api.nvim_get_current_buf()
  local file = S.buffers[buf]
  if S.story.hidden then
    return refuse("you read this story fast. Change to learn on the first page")
  elseif S.preparing then
    return refuse("the AI is still working on the last one")
  elseif not S.agent then
    return refuse("it needs Claude Code, see `agent` in the config")
  elseif not file then
    return refuse("go to the code on the right first")
  end
  if visual then
    first, last = math.min(first, last), math.max(first, last)
  else
    first, last = swap.function_body(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
  end
  local choice, err = swap.choose(S, buf, file, first, last)
  if not choice then
    return refuse(err)
  end
  local session = S
  S.preparing = true
  render()
  swap.start(S, choice, function(step, message)
    session.preparing = nil
    record_mod.save(session.record_path, session.record)
    if S ~= session or not valid() then
      return
    end
    if not step then
      render()
      return refuse(message)
    end
    M.refresh()
    go(page_of(step))
    vim.notify("newcode: " .. message)
  end)
end

---One step up the help ladder.
function M.help()
  if not valid() then
    return
  end
  local step = S.pages[S.index].step
  if not (step and step.your_turn) then
    return vim.notify("newcode: help is for the steps that you write")
  end
  local turn = S.record.turns[step.id]
  if turn and turn.passed then
    return vim.notify("newcode: your checks pass, you need no help")
  end
  local more = help.next(step, turn)
  if not more then
    return vim.notify("newcode: the AI wrote it, there is no more help")
  elseif more.locked then
    local keys = config.options.keys
    local other = keys.skip and (" Or skip the step with " .. keys.skip .. ".") or ""
    return vim.notify("newcode: the AI version opens after one try. Write something and save, right or wrong." .. other)
  end
  if more.body == "gaps" and not replace_body(step, help.snippet(step.your_turn)) then
    return
  elseif more.body == "ai" and not replace_body(step) then
    return
  end
  record_mod.set_help(S.record, step, more.rung, more.hints)
  save()
  render()
  if more.body then
    vim.notify("newcode: your code was replaced. Press u in normal mode to bring it back")
  end
end

---Show new text of a conversation. The story may be closed by then.
local function updater()
  local session = S
  local page = S.pages[S.index]
  return function()
    local gold = game.sync(session, page)
    if S == session and S.pages[S.index].kind == "answers" then
      talk.show_tried(S) -- the AI compared an answer while you read the answers
    end
    record_mod.save(session.record_path, session.record)
    if S == session and valid() then
      render()
      celebrate(gold)
    end
  end
end

---Answer the question of the AI.
function M.reply()
  local page = valid() and S.pages[S.index]
  if not page then
    return
  elseif not talk.question(S, page) then
    return vim.notify("newcode: there is no question here")
  end
  local old, update = talk.answer(S, page), updater()
  input.open(S, {
    title = "Your answer",
    text = old and old.answer,
    on_send = function(text)
      S.reveal = page.step and "reply" or nil
      talk.reply(S, page, text, update)
    end,
  })
end

---Ask the AI about this page.
function M.ask()
  local page = valid() and S.pages[S.index]
  if not page then
    return
  elseif not S.agent then
    return vim.notify("newcode: Claude Code was not found, see `agent` in the config", vim.log.levels.WARN)
  end
  local update = updater()
  input.open(S, {
    title = "Your question",
    on_send = function(text)
      S.reveal = "ask"
      talk.ask(S, page, text, update)
    end,
  })
end

local function finish(status, message)
  S.record.status = status
  S.record.approved_at = status == "approved" and os.date("!%Y-%m-%dT%H:%M:%SZ") or nil
  -- What the story did not explain is part of the decision.
  S.record.not_explained = #S.problems > 0 and vim.tbl_map(function(problem)
    return problem.text
  end, S.problems) or nil
  if status == "approved" then
    message = message .. game.approve(S)
  end
  save()
  M.close()
  vim.notify("newcode: " .. message)
end

local function approve(stage)
  for buf, file in pairs(S.buffers) do
    if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified then
      return vim.notify("newcode: save " .. file .. " first", vim.log.levels.WARN)
    end
  end
  local message = "approved, the record is saved"
  if stage then
    local files = unstaged()
    local ok, err = git.stage(S.root, files)
    if not ok then
      return vim.notify("newcode: not approved, git says: " .. tostring(err), vim.log.levels.ERROR)
    end
    message = ("approved, %d files are staged"):format(#files)
  end
  finish("approved", message)
end

---The pages of the story. They change with the way to read it.
local function build_pages()
  S.pages, S.steps = { { kind = "overview" } }, {}
  for c, chapter in ipairs(S.story.chapters) do
    for _, step in ipairs(chapter.steps) do
      S.pages[#S.pages + 1] = { kind = "step", chapter = c, step = step }
      S.steps[#S.steps + 1] = step
    end
  end
  if S.story.final_question then
    S.pages[#S.pages + 1] = { kind = "final" }
  end
  if #talk.pages(S) > 0 then
    S.pages[#S.pages + 1] = { kind = "answers" }
  end
  S.pages[#S.pages + 1] = { kind = "approve" }
end

---Learn with exercises, or read fast. Fast puts the finished code in your files, and
---learn takes it out again, but only where nobody changed it. Code that you did not
---finish waits in the record.
local function choose(how)
  local blocked = swap.unsaved(S)
  if blocked then
    return vim.notify("newcode: save or undo " .. blocked .. " first", vim.log.levels.WARN)
  end
  if how == "fast" then
    for _, step in ipairs(swap.open_turns(S)) do
      local now = swap.body_of(S, step.code[1])
      if not now or not swap.write_body(S, step.code[1], step.your_turn.solution) then
        return vim.notify("newcode: your function was not found in " .. step.code[1].file, vim.log.levels.ERROR)
      elseif help.is_try(step.your_turn, table.concat(now, "\n")) then
        record_mod.set_draft(S.record, step, now) -- your code is not finished, but it is yours
      end
    end
  end
  mode.apply(S.story, how)
  if how == "learn" and S.record.mode == "fast" then
    for _, step in ipairs(swap.open_turns(S)) do
      local draft = (S.record.turns[step.id] or {}).draft
      local before = draft or (step.your_turn.stub and { step.your_turn.stub })
      if before and vim.deep_equal(swap.body_of(S, step.code[1]), step.your_turn.solution) then
        swap.write_body(S, step.code[1], before)
      end
      if draft then
        record_mod.set_draft(S.record, step, nil)
      end
    end
  end
  S.record.mode, S.runs = how, {}
  save()
  build_pages()
  M.refresh()
  go(2)
end

---For :Newcode fast and :Newcode learn, at any moment of the story.
function M.read_fast()
  if valid() then
    choose("fast")
  end
end

function M.learn()
  if valid() then
    choose("learn")
  end
end

---Show the right answer of the question on a page.
local function show_answer(index)
  if talk.show(S, S.pages[index]) then
    save()
  end
  S.last_shown = index
  S.reveal = S.pages[S.index].kind == "answers" and "shown" or S.pages[S.index].step and "reply" or nil
  render()
end

local acts = {
  show = function()
    show_answer(S.index)
  end,
  learn = function()
    choose("learn")
  end,
  fast = function()
    choose("fast")
  end,
  reply = function()
    M.reply()
  end,
  next = function()
    M.next()
  end,
  close = function()
    M.close()
  end,
  ask = function()
    M.ask()
  end,
  setup = function()
    require("newcode.setup").show(S.root)
  end,
  allow = function()
    require("newcode.setup").enter(S.root, true)
    S.runs = {}
    M.check_again()
  end,
  compare_close = function()
    M.compare()
  end,
  keep = function()
    local step = S.pages[S.index].step
    input.open(S, {
      title = "Why yours? (you can leave it empty)",
      empty = true,
      on_send = function(text)
        record_mod.set_kept(S.record, step, "developer", text)
        save()
        M.compare()
      end,
    })
  end,
  take = function()
    local step = S.pages[S.index].step
    M.compare()
    if replace_body(step) then
      record_mod.set_kept(S.record, step, "ai")
      save()
      render()
      vim.notify("newcode: the AI version is in your file. Save it to run the checks, or press u to go back")
    end
  end,
  approve = function()
    approve(false)
  end,
  approve_stage = function()
    approve(true)
  end,
  note = function()
    local entry, update = talk.answer(S, S.pages[S.index]), updater()
    input.open(S, {
      title = "Why is the AI wrong?",
      text = entry.ai_is_wrong,
      on_send = function(text)
        entry.ai_is_wrong = text
        update()
      end,
    })
  end,
  send_back = function()
    input.open(S, {
      title = "What should the AI change?",
      text = S.record.note,
      empty = true,
      on_send = function(text)
        S.record.note = text ~= "" and text or nil
        local id = vim.fs.basename(S.dir)
        finish("sent_back", ("sent back. Now run in Claude Code: /newcode-story update %s"):format(id))
      end,
    })
  end,
}

---Lines in the middle of the screen, closed with q. A page with a width gets a window
---that fits it, other text gets most of the screen.
---@param page table lines, marks?, width?
local function float(page, title, filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, page.lines)
  for _, mark in ipairs(page.marks or {}) do
    vim.api.nvim_buf_set_extmark(buf, ns_panel, mark.row, mark.from, { end_col = mark.to, hl_group = mark.hl })
  end
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = filetype or ""
  local width, height = math.floor(vim.o.columns * 0.8), math.floor(vim.o.lines * 0.7)
  if page.width then
    width, height = math.min(page.width + 2, vim.o.columns - 4), math.min(#page.lines, vim.o.lines - 6)
  end
  vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - height) / 2),
    border = "rounded",
    title = title,
  })
  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, nowait = true })
end

---Output of the last run, in a float.
local function show_output(step)
  local run = S.runs[step.id]
  if not run or not run.output then
    return vim.notify("newcode: no output yet, save the file to run the checks")
  end
  float({ lines = vim.split(run.output, "\n", { plain = true }) }, " Output of the checks, q to close ")
end

---Your progress, also when no story is open.
function M.progress(page)
  highlights()
  float(page, " Your progress, q to close ", "newcode-progress")
end

---Check the story again. Returns the problems.
function M.refresh()
  local source, err = check.source(S.root, S.story.base, S.base_cache)
  if not source then
    vim.notify("newcode: " .. tostring(err), vim.log.levels.ERROR)
    return S.problems
  end
  S.source = source
  S.problems, S.only_spaces = check.run(S.story, source, config.options)
  return S.problems
end

---The options changed: check the story again, without opening anything.
function M.check_again()
  if valid() then
    M.refresh()
    render()
  end
end

---Check again and put the problems in the quickfix list. Lines where only spaces
---changed come last, as information.
function M.check()
  if not valid() then
    return
  end
  M.refresh()
  render()
  local items = {}
  local function add(list, kind)
    for _, found in ipairs(list) do
      items[#items + 1] = {
        filename = found.file and vim.fs.joinpath(S.root, found.file) or nil,
        lnum = found.lnum,
        text = found.text,
        type = kind,
      }
    end
  end
  add(S.problems, "W")
  add(S.only_spaces, "I")
  vim.fn.setqflist({}, " ", { title = "Story problems", items = items })
  if #S.problems == 0 then
    vim.notify("newcode: the story explains every change" .. (#items > 0 and ", except changes of spaces" or ""))
  end
  if #items > 0 then
    vim.cmd("botright copen")
  end
end

---The link under the cursor, or the code of the whole line.
---@return table? entry
---@return integer? lnum
local function link_here()
  local line, col = unpack(vim.api.nvim_win_get_cursor(0))
  local step = S.pages[S.index].step
  for _, link in ipairs(step and S.links or {}) do
    if link.row == line - 1 and col >= link.from and col < link.to then
      S.texts = {} -- the code can be different since the page was drawn
      local place = find_link(step, link.name)
      if place then
        return place.entry, place.lnum
      end
    end
  end
  local target = S.targets[line]
  return target and target.code
end

---Show the code, and stay in the story.
local function peek()
  local entry, lnum = link_here()
  if entry then
    show(entry, lnum)
  end
end

local function select()
  local entry, lnum = link_here()
  if entry then
    show(entry, lnum)
    return vim.api.nvim_set_current_win(S.code_win)
  end
  local target = S.targets[vim.api.nvim_win_get_cursor(0)[1]]
  if not target then
    return
  elseif target.act then
    acts[target.act]()
  elseif target.page then
    go(target.page)
  elseif target.show then
    show_answer(target.show)
  elseif target.review then
    game.review(S, target.review)
    S.reveal = "review"
    save()
    render()
  elseif target.idea then
    talk.toggle(target.entry, target.idea)
    local line = vim.api.nvim_win_get_cursor(0)
    local gold = game.sync(S, S.pages[S.index])
    save()
    render()
    celebrate(gold)
    vim.api.nvim_win_set_cursor(0, line)
  elseif target.retry then
    talk.retry(S, S.pages[S.index], target.retry, updater())
  elseif target.step then
    go(page_of(target.step))
  elseif target.details then
    S.details[target.details] = not S.details[target.details]
    render()
  elseif target.chapter then
    for i, page in ipairs(S.pages) do
      if page.chapter == target.chapter then
        return go(i)
      end
    end
    S.details[target.chapter] = not S.details[target.chapter]
    render()
  elseif target.output then
    show_output(target.output)
  elseif target.problem then
    local problem = target.problem
    show({ file = problem.file })
    if vim.uv.fs_stat(vim.fs.joinpath(S.root, problem.file)) then
      local total = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(S.code_win))
      vim.api.nvim_win_set_cursor(S.code_win, { math.min(problem.lnum or 1, total), 0 })
    end
  end
end

local function set_keys()
  S.saved_keys = {}
  local actions = {
    next = { M.next, "Next story step" },
    prev = { M.prev, "Previous story step" },
    next_change = { M.next_change, "Next change in this file" },
    prev_change = { M.prev_change, "Previous change in this file" },
    done = { M.done, "Mark step understood" },
    skip = { M.skip, "Skip step" },
    undo = { M.undo, "Open step again" },
    map = { M.map, "Map of the change" },
    help = { M.help, "More help for your turn" },
    ask = { M.ask, "Ask the AI" },
    reply = { M.reply, "Answer the question" },
    compare = { M.compare, "Compare with the AI version" },
    swap = { M.swap, "Write this code yourself", { "n", "x" } },
  }
  for name, action in pairs(actions) do
    local lhs = config.options.keys[name]
    for _, mode in ipairs(lhs and (action[3] or { "n" }) or {}) do
      local old = vim.fn.maparg(lhs, mode, false, true)
      -- A buffer-local map belongs to its buffer, so only a global one is restored.
      table.insert(S.saved_keys, { mode = mode, lhs = lhs, old = next(old) and old.buffer == 0 and old or nil })
      vim.keymap.set(mode, lhs, action[1], { desc = action[2] })
    end
  end
end

local function restore_keys(saved)
  for _, key in ipairs(saved) do
    pcall(vim.keymap.del, key.mode, key.lhs)
    if key.old then
      vim.fn.mapset(key.mode, false, key.old)
    end
  end
end

function M.close()
  if not S then
    return
  end
  clear_bar()
  local session = S
  session.closed = true
  S = nil
  process.stop()
  config.options = config.user
  vim.api.nvim_del_augroup_by_id(session.group)
  restore_keys(session.saved_keys)
  for buf in pairs(session.buffers) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end
  if vim.api.nvim_tabpage_is_valid(session.tab) then
    if #vim.api.nvim_list_tabpages() > 1 then
      vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(session.tab))
    elseif vim.api.nvim_win_is_valid(session.panel_win) and #vim.api.nvim_tabpage_list_wins(session.tab) > 1 then
      vim.api.nvim_win_close(session.panel_win, true)
    end
  end
  for buf in pairs(session.deleted) do
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  pcall(vim.api.nvim_buf_delete, session.panel_buf, { force = true })
  -- Files opened only to read the story go away. Files you changed stay.
  for buf, tick in pairs(session.opened) do
    if
      vim.api.nvim_buf_is_valid(buf)
      and vim.api.nvim_buf_get_changedtick(buf) == tick
      and #vim.fn.win_findbuf(buf) == 0
    then
      pcall(vim.api.nvim_buf_delete, buf, {})
    end
  end
end

---A file was saved: run the checks of the code you write in it.
function M.saved(file)
  for _, page in ipairs(S.pages) do
    local step = page.step
    if step and record_mod.tests(step) then
      for _, entry in ipairs(step.code) do
        if entry.file == file then
          return run_checks(step)
        end
      end
    end
  end
end

local function create_windows()
  vim.cmd("tab split")
  S.tab = vim.api.nvim_get_current_tabpage()
  S.code_win = vim.api.nvim_get_current_win()
  S.winbar = vim.api.nvim_get_option_value("winbar", { win = S.code_win, scope = "local" })
  S.panel_buf = vim.api.nvim_create_buf(false, true)
  S.panel_win = vim.api.nvim_open_win(S.panel_buf, false, {
    split = "left",
    win = S.code_win,
    width = math.min(config.options.width, math.floor(vim.o.columns / 2)),
  })
  vim.bo[S.panel_buf].filetype = "newcode"
  vim.bo[S.panel_buf].modifiable = false
  local wo = vim.wo[S.panel_win][0]
  wo.wrap, wo.linebreak, wo.breakindent = true, true, true
  wo.number, wo.relativenumber, wo.list, wo.spell = false, false, false, false
  wo.signcolumn, wo.foldcolumn, wo.colorcolumn, wo.statuscolumn = "no", "0", "", ""
  wo.cursorline, wo.foldenable = true, false
  vim.wo[S.panel_win].winfixwidth = true
  vim.wo[S.panel_win].winfixbuf = true

  local function map(lhs, action, desc)
    vim.keymap.set("n", lhs, action, { buffer = S.panel_buf, desc = desc, nowait = true })
  end
  map("<cr>", select, "Open step or code")
  map("p", peek, "Show the code, stay in the story")
  map("za", select, "Show or hide details")
  map("q", M.close, "Close story")
end

local function create_autocmds()
  S.group = vim.api.nvim_create_augroup("newcode_session", { clear = true })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = S.group,
    callback = function(event)
      local win = tonumber(event.match)
      if S and S.map and win == S.map.win then
        S.map = nil
      elseif S and S.input and win == S.input.win then
        S.input = nil
      elseif S and S.compare and win == S.compare.win then
        vim.schedule(function()
          if valid() and S.compare then
            close_compare()
            render()
          end
        end)
      elseif S and (win == S.panel_win or win == S.code_win) then
        vim.schedule(M.close)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = S.group,
    callback = function(event)
      if valid() and S.buffers[event.buf] then
        M.refresh()
        decorate(event.buf, S.buffers[event.buf])
        render()
        M.saved(S.buffers[event.buf])
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "CursorMoved", "TextChanged", "InsertLeave", "BufEnter" }, {
    group = S.group,
    callback = function()
      if valid() and vim.api.nvim_get_current_win() == S.code_win then
        show_bar()
      end
    end,
  })
  -- You can open another file in the code window yourself. Leaving only the window
  -- looks the same here, so the bar comes back a moment later.
  vim.api.nvim_create_autocmd("BufLeave", {
    group = S.group,
    callback = function()
      if valid() and vim.api.nvim_get_current_win() == S.code_win and not S.compare then
        clear_bar()
        vim.schedule(function()
          if valid() then
            show_bar()
          end
        end)
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = S.group,
    callback = function()
      process.stop()
    end,
  })
  vim.api.nvim_create_autocmd("ColorScheme", { group = S.group, callback = highlights })
  vim.api.nvim_create_autocmd("WinResized", {
    group = S.group,
    callback = function()
      if valid() and vim.list_contains(vim.v.event.windows, S.panel_win) then
        render()
      end
    end,
  })
end

---@param session table root, dir, story, record, source, problems, only_spaces, base_cache
function M.open(session)
  M.close()
  highlights()
  S = vim.tbl_extend("error", session, {
    record_path = vim.fs.joinpath(session.dir, "record.json"),
    pages = { { kind = "overview" } },
    index = 1,
    details = {},
    buffers = {},
    deleted = {},
    opened = {},
    runs = {},
    steps = {},
    unstaged = {},
    waiting = {},
    above = {},
    changes = {},
    texts = {},
    links = {},
    errors = {},
    agent = agent.available(),
    game = config.options.game,
    answer_after = config.options.answer_after,
    result = function(id)
      return game.result(S, id)
    end,
    level = function(file)
      return S.profile and game.level(S.profile, game.code_skill(file)) or 2
    end,
    must_choose = function()
      local turns, questions = mode.count(S.story)
      local open = S.record.status == "open" and not S.record.mode
      return config.options.offer_fast and open and turns + questions > 0
    end,
    cards = function()
      return game.cards(S)
    end,
    versions = versions,
    -- A test is usually the same kind of file, so a rule that fits the code is a
    -- good sign that the project can run tests.
    can_allow = function()
      return config.options.can_allow == true
    end,
    can_verify = function(step)
      local checks = step.your_turn.checks
      local file = checks and checks.file or step.code[1].file
      return runner.command(config.options.tests, S.root, file) ~= nil
    end,
    number = function(id)
      for i, page in ipairs(S.pages) do
        if page.step and page.step.id == id then
          return i - 1
        end
      end
    end,
    checks = checks_of,
    keys = config.options.keys,
    targets = {},
    places = places,
    link = find_link,
  })
  build_pages()
  if game.open(S) then
    save()
  end

  -- Start with the global view. Later, continue at the first open step, or at
  -- the end when every step is read.
  local start, read = nil, 0
  for i, page in ipairs(S.pages) do
    local state = page.step and record_mod.state(S.record, page.step)
    local done = state == "understood" or state == "skipped"
    read = read + (done and 1 or 0)
    if page.step and not done then
      start = start or i
    elseif page.kind == "approve" or (page.kind == "final" and not S.record.final_question) then
      start = start or i
    end
  end
  start = (read > 0 and S.record.status == "open") and start or 1

  create_windows()
  create_autocmds()
  set_keys()
  -- Show real code from the first moment, also next to the global view.
  if not (S.pages[start].step and S.pages[start].step.code[1]) then
    for _, page in ipairs(S.pages) do
      local entry = page.step and page.step.code[1]
      if entry then
        show(entry)
        break
      end
    end
  end
  go(start)
  for _, step in ipairs(S.steps) do
    if step.your_turn and not config.options.blocked and not S.can_verify(step) then
      vim.notify(
        "newcode: this project has no test command, so nothing can verify your code. See :Newcode setup",
        vim.log.levels.WARN
      )
      break
    end
  end
  if S.story.overview.map and #S.source.changed > config.options.big_change_files then
    M.map()
  end
end

return M
