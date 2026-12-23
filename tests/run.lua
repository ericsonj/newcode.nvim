-- Run from the project folder: nvim --clean --headless -l tests/run.lua [group...]
-- A group is the word before ":" in a test name. Without a group, all of them run
-- at the same time, each in its own Neovim. The output is TAP.
local here = vim.fn.getcwd()

---End with an exit code. `os.exit` would leave the files of the tests in /tmp forever,
---because then Neovim does not delete its temporary folder.
local function quit(code)
  io.stdout:flush()
  vim.cmd("cquit " .. code)
end

---Run every group, and print the results one after the other.
local function run_all()
  local handle = assert(io.open(here .. "/tests/run.lua", "rb"))
  local groups, jobs, want = {}, {}, 0
  for group in handle:read("*a"):gmatch('\ntest%("(%w+):') do
    want = want + 1
    if not groups[group] then
      groups[group] = true
      jobs[#jobs + 1] = vim.system(
        { vim.v.progpath, "--clean", "--headless", "-l", "tests/run.lua", group },
        { text = true, cwd = here }
      )
    end
  end
  handle:close()
  local count, failed = 0, 0
  for _, job in ipairs(jobs) do
    local res = job:wait()
    for line in vim.gsplit(res.stdout .. res.stderr, "\n", { plain = true }) do
      local state, name = line:match("^(n?o?t? ?ok) %d+ %- (.*)$")
      if state then
        count, failed = count + 1, failed + (state == "ok" and 0 or 1)
        line = ("%s %d - %s"):format(state, count, name)
      end
      if not line:find("^1%.%.%d") and line ~= "" then
        io.stdout:write(line, "\n")
      end
    end
  end
  -- A group that crashes prints nothing, so the number of tests must be right.
  io.stdout:write(
    ("1..%d\n# %d passed, %d failed, %d did not run\n"):format(want, count - failed, failed, want - count)
  )
  quit(failed == 0 and count == want and 0 or 1)
end
if #arg == 0 then
  run_all()
end

-- No test writes in your real profile.
vim.env.XDG_DATA_HOME = vim.fn.tempname()
vim.opt.runtimepath:prepend(here)
vim.cmd("runtime plugin/newcode.lua")
vim.g.mapleader = " "
vim.o.columns, vim.o.lines = 150, 40
vim.o.swapfile = false

local passed, failed = 0, 0
local function test(name, fn)
  if not vim.list_contains(arg, name:match("^%w+")) then
    return
  end
  local ok, err = xpcall(fn, debug.traceback)
  passed, failed = passed + (ok and 1 or 0), failed + (ok and 0 or 1)
  if not ok then
    pcall(function() -- one failure must not break the next tests
      require("newcode.view").close()
      require("newcode.config").setup({ agent = false })
    end)
  end
  io.stdout:write(("%s %d - %s\n"):format(ok and "ok" or "not ok", passed + failed, name))
  if not ok then
    io.stdout:write("# ", (tostring(err):gsub("\n", "\n# ")), "\n")
  end
end
local function eq(want, got)
  if not vim.deep_equal(want, got) then
    error(("want %s\ngot  %s"):format(vim.inspect(want), vim.inspect(got)), 2)
  end
end
local function has(text, part)
  if not text:find(part, 1, true) then
    error(("%q not found in:\n%s"):format(part, text), 2)
  end
end

local notes = {}
vim.notify = function(text)
  notes[#notes + 1] = text
end

local function read(path)
  local handle = assert(io.open(path, "rb"))
  local text = handle:read("*a")
  handle:close()
  return text
end
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local handle = assert(io.open(path, "wb"))
  handle:write(text)
  handle:close()
end
local function demo(kind)
  local dir = vim.fn.tempname()
  local res = vim.system({ here .. "/scripts/demo.sh", dir, kind }, { text = true }):wait()
  assert(res.code == 0, res.stderr)
  return vim.uv.fs_realpath(dir)
end

local function php_demo()
  local dir = demo("php")
  if vim.fn.executable("php") == 1 then
    write(dir .. "/vendor/bin/phpunit", read(here .. "/tests/fixtures/phpunit"))
    vim.uv.fs_chmod(dir .. "/vendor/bin/phpunit", 493)
  end
  return dir
end

local anchor = require("newcode.anchor")
local check = require("newcode.check")
local config = require("newcode.config")
local git = require("newcode.git")
local record = require("newcode.record")
local story_mod = require("newcode.story")

config.defaults.agent = false -- no test calls the real Claude
config.defaults.offer_fast = false -- only the tests of this question want it
config.setup({})

local function load(dir)
  local path = dir .. "/.newcode/login-rate-limit/story.json"
  local story, errors = story_mod.load(path)
  assert(story, vim.inspect(errors))
  return story, path
end
local function problems(dir, story)
  local source = assert(check.source(dir, story.base, {}))
  return vim.tbl_map(function(p)
    return p.text
  end, check.run(story, source, config.options))
end

test("anchor: range, one line, whole file", function()
  local lines = { "a {", "  x", "}", "b", "}" }
  eq({ 1, 3, 1 }, { anchor.resolve(lines, { from = "a {", to = "}" }) })
  eq({ 4, 4, 4 }, { anchor.resolve(lines, { from = "b" }) })
  eq({ 1, 5, 0 }, { anchor.resolve(lines, {}) })
end)
test("anchor: missing, repeated, no end", function()
  has(select(2, anchor.resolve({ "a" }, { from = "b" })), "not found")
  has(select(2, anchor.resolve({ "a", "a" }, { from = "a" })), "more than once")
  has(select(2, anchor.resolve({ "a" }, { from = "a", to = "z" })), "end not found")
end)
test("anchor: several lines make a repeated brace unique, like in PHP", function()
  local php = {
    "    public function a(): int",
    "    {",
    "        return 1;",
    "    }",
    "",
    "    public function b(",
    "        int $x,",
    "    ): int {",
    "        return $x;",
    "    }",
    "    public function c()",
    "    {",
    "    }",
  }
  local entry = assert(anchor.around(php, 3, 3))
  eq({ from = "    public function a(): int\n    {", to = "    }" }, entry)
  eq({ 1, 4, 2 }, { anchor.resolve(php, entry) })
  eq({ 8, 10, 8 }, { anchor.resolve(php, assert(anchor.around(php, 9, 9))) })
  has(select(2, anchor.around({ "{", "x", "y", "x", "}" }, 2, 3)), "complete block")
  has(select(2, anchor.around({ "a", "b" }, 1, 1)), "before and after")
  has(select(2, anchor.resolve(php, { from = "    {\n        nope" })), "not found")
end)
test("git: paths outside the repository are refused", function()
  local dir = demo()
  for _, file in ipairs({ "/etc/passwd", "../x", "a/../../x", ".git/config", "C:/x", "a\\b", "" }) do
    eq(nil, git.path(dir, file))
  end
  vim.uv.fs_symlink("/etc", dir .. "/link")
  eq(nil, git.path(dir, "link/passwd"))
  eq(dir .. "/src/config.ts", git.path(dir, "src/config.ts"))
end)
test("git: exclude hides .newcode, once, without touching team files", function()
  local dir = demo()
  eq(true, git.exclude(dir))
  eq(true, git.exclude(dir))
  local _, times = read(dir .. "/.git/info/exclude"):gsub("%.newcode/", "")
  eq(1, times)
  eq(nil, vim.uv.fs_stat(dir .. "/.gitignore"))
end)
test("story: wrong shapes give clear errors and never crash", function()
  local dir = demo()
  local good = load(dir)
  local function errors(change)
    local copy = vim.deepcopy(good)
    change(copy)
    return table.concat(story_mod.validate(copy), "\n")
  end
  eq("", errors(function() end))
  has(
    errors(function(s)
      s.base = "--output=/tmp/x"
    end),
    "base must be a commit hash"
  )
  has(
    errors(function(s)
      s.chapters = "x"
    end),
    "chapters must be a list"
  )
  has(
    errors(function(s)
      s.chapters[1].steps[1].text = nil
    end),
    "chapters[1].steps[1].text must be a string"
  )
  has(
    errors(function(s)
      s.chapters[1].steps[2].code[1].side = "left"
    end),
    'side must be "old" or "new"'
  )
  has(
    errors(function(s)
      s.chapters[1].steps[2].code[1].note = 1
    end),
    "note must be a string"
  )
  has(
    errors(function(s)
      s.overview.map.edges[1] = "x"
    end),
    "edges[1] must be a table"
  )
  has(table.concat(story_mod.validate({}), "\n"), "version must be 1")
  has(table.concat(story_mod.validate("x"), "\n"), "must be a JSON object")
end)
test("check: the example explains every change", function()
  local dir = demo()
  eq({}, problems(dir, (load(dir))))
end)
test("check: a removed step is reported", function()
  local dir = demo()
  local story = load(dir)
  table.remove(story.chapters[1].steps, 2)
  story.overview.map = nil
  eq({ "Not in the story: 4 lines, src/config.ts:3" }, problems(dir, story))
end)
test("check: deletions need their own entry", function()
  local dir = demo()
  local story = load(dir)
  local path, line = dir .. "/src/auth/login.ts", 'import type { LoginRequest } from "./types.ts"'
  write(path, (read(path):gsub(vim.pesc(line) .. "\n", "")))
  eq({ "Not in the story: 1 deleted line, src/auth/login.ts:2" }, problems(dir, story))
  table.insert(story.chapters[1].steps[5].code, { file = "src/auth/login.ts", side = "old", from = line })
  eq({}, problems(dir, story))
end)
test("check: text that looks like a diff header is seen", function()
  local dir = demo()
  local story = load(dir)
  write(dir .. "/src/notes.lua", "-- one\n++ two\n")
  eq({ "Not in the story: 2 lines, src/notes.lua:1" }, problems(dir, story))
end)
test("check: protected code cannot be a detail", function()
  local dir = demo()
  local story = load(dir)
  local entry = table.remove(story.chapters[1].steps[5].code)
  story.chapters[1].details = { { summary = "Imports", code = { entry } } }
  eq({ 'Detail "Imports": protected path must be a main step: src/auth/login.ts' }, problems(dir, story))
end)
test("check: untracked, binary and odd file names are seen", function()
  local dir = demo()
  local story = load(dir)
  write(dir .. "/new file ñ.txt", "hi\n")
  write(dir .. "/logo.bin", "a\0b")
  table.insert(story.chapters[1].steps[1].code, { file = "logo.bin" })
  eq({ "Not in the story: 1 line, new file ñ.txt:1" }, problems(dir, story))
end)
test("check: long turns, bad gaps and broken links", function()
  local dir = demo()
  local story = load(dir)
  local turn = story.chapters[1].steps[4].your_turn
  turn.gaps[1].find = "key"
  vim.list_extend(turn.solution, { "", "", "", "", "" })
  story.final_question.ideas[1].step = "nope"
  table.insert(story.overview.map.edges, { "login", "nope" })
  local text = table.concat(problems(dir, story), "\n")
  has(text, "your turn is too long: 9 lines")
  has(text, 'gap "key" must appear once')
  has(text, "Final question points to a step that does not exist: nope")
  has(text, "Map: an arrow points to a box that does not exist")
end)
test("record: a revised step must be read again, unknown fields stay", function()
  local path = vim.fn.tempname()
  local step = { id = "a", revision = 1 }
  local data = assert(record.load(path, { id = "s", revision = 1 }))
  eq("todo", record.state(data, step))
  record.set(data, step, "understood")
  data.turns = { a = { note = "mine" } }
  assert(record.save(path, data))
  data = assert(record.load(path, { id = "s", revision = 2 }))
  eq("understood", record.state(data, step))
  step.revision = 2
  eq("changed", record.state(data, step))
  eq("mine", data.turns.a.note)
end)
test("record: a damaged file is never overwritten", function()
  local path = vim.fn.tempname()
  write(path, "{ broken")
  local data, err = record.load(path, { id = "s", revision = 1 })
  eq(nil, data)
  has(err, "damaged")
end)

-- The screen ---------------------------------------------------------------

local function session(dir)
  vim.cmd.cd(dir)
  vim.cmd("edit src/auth/login.ts")
  vim.cmd("Newcode")
  local wins = vim.api.nvim_tabpage_list_wins(0)
  eq(2, #wins)
  return wins[1], wins[2]
end
local function text(win)
  return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
end
local function at(win)
  local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win))
  return vim.fs.basename(name) .. ":" .. vim.api.nvim_win_get_cursor(win)[1]
end
local function press(keys)
  -- A key that breaks the plugin only prints its error, and that takes a second. So
  -- pages turn one at a time, and the first error stops the test.
  for part in vim.gsplit(keys:gsub("[][]n", "\0%0"), "\0", { plain = true, trimempty = true }) do
    vim.v.errmsg = ""
    vim.api.nvim_feedkeys(vim.keycode(part), "xt", false)
    if vim.v.errmsg:find("E5108", 1, true) then
      error(vim.v.errmsg, 2)
    end
  end
end

test("view: opens on the global view, next to real code", function()
  local panel, code = session(demo())
  has(text(panel), "The global view")
  has(text(panel), "Watch out")
  eq("config.ts:3", at(code))
  eq("", vim.bo[vim.api.nvim_win_get_buf(code)].buftype)
  eq(code, vim.api.nvim_get_current_win())
  vim.cmd("Newcode")
  eq(1, #vim.api.nvim_list_tabpages())
end)
test("view: ]n and [n follow the story", function()
  local panel, code = session(demo())
  local seen = {}
  for _ = 1, 6 do
    press("]n")
    seen[#seen + 1] = at(code)
  end
  eq({ "config.ts:3", "config.ts:3", "rate-limit.ts:1", "rate-limit.ts:10", "login.ts:8", "login.test.ts:1" }, seen)
  has(text(panel), "Step 6 of 6")
  press("[n")
  eq("login.ts:8", at(code))
  has(text(panel), "Concept: The key")
  vim.cmd("Newcode")
end)
test("view: understood is saved, resumes, and can be undone", function()
  local dir = demo()
  local panel = session(dir)
  press("]n<Space>vd<Space>vd")
  has(text(panel), "Step 3 of 6")
  local function saved()
    return vim.json.decode(read(dir .. "/.newcode/login-rate-limit/record.json")).steps
  end
  eq("understood", saved().numbers.state)
  vim.cmd("Newcode close")
  panel = session(dir)
  has(text(panel), "Step 3 of 6")
  press("[n<Space>vu")
  eq("todo", saved().numbers.state)
  has(text(panel), "Step 2 of 6")
  vim.cmd("Newcode")
end)
-- Your turn -----------------------------------------------------------------

local solution = {
  "  const since = Date.now() - loginLimit.windowMs",
  "  const recent = (failures.get(key) ?? []).filter((t) => t > since)",
  "  return recent.length >= loginLimit.max",
}
local no_window = { "  const times = failures.get(key) ?? []", "  return times.length >= loginLimit.max" }

---Write the body of isBlocked() on the right and save it, like a developer.
local function write_turn(code, body)
  local buf = vim.api.nvim_win_get_buf(code)
  has(vim.api.nvim_buf_get_name(buf), "rate-limit.ts")
  vim.api.nvim_buf_set_lines(buf, 10, -2, false, body)
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
end
local function wait_for(panel, part)
  -- An error in a callback leaves the panel as it was. Stop at once and show the
  -- error, instead of waiting the whole time for a text that never comes.
  vim.v.errmsg = ""
  vim.wait(8000, function()
    return text(panel):find(part, 1, true) ~= nil or vim.v.errmsg:find("callback", 1, true) ~= nil
  end, 20)
  if vim.v.errmsg:find("callback", 1, true) and not text(panel):find(part, 1, true) then
    error(vim.v.errmsg, 2)
  end
  has(text(panel), part)
end
---Wait for the first message of the plugin. An error in a callback stops it at once.
local function wait_for_note()
  vim.v.errmsg = ""
  vim.wait(9000, function()
    return #notes > 0 or vim.v.errmsg:find("callback", 1, true) ~= nil
  end, 20)
  if #notes == 0 then
    error("no message came. " .. vim.v.errmsg, 2)
  end
end
local function saved_record(dir)
  return vim.json.decode(read(dir .. "/.newcode/login-rate-limit/record.json"))
end

test("turn: wrong code fails its check and is never marked as understood", function()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  has(text(panel), "○ 5 old failures: allowed")
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  has(text(panel), "expected false, got true")
  has(text(panel), "✓ 5 failures in a minute: blocked")
  has(text(panel), "✗ 4  Decide who is blocked")
  notes = {}
  press("<Space>vd")
  vim.wait(8000, function()
    return #notes > 0
  end, 20)
  has(notes[1], "step not marked. 1 of 3 checks do not pass")
  has(text(panel), "Step 4 of 6")
  local record_now = saved_record(dir)
  eq(nil, record_now.steps.decide)
  eq({ "5 old failures: allowed" }, record_now.turns.decide.failing)
  eq(2, record_now.turns.decide.failed_runs)
  vim.cmd("Newcode")
end)
test("turn: right code passes, then the step can be marked", function()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "All checks pass")
  press("<Space>vd")
  wait_for(panel, "Step 5 of 6")
  eq("understood", saved_record(dir).steps.decide.state)
  -- Breaking the code later opens the step again.
  press("[n")
  write_turn(code, no_window)
  wait_for(panel, "✗ 4  Decide who is blocked")
  vim.cmd("Newcode")
end)
test("turn: an old mark without passing checks does not count", function()
  local dir = demo()
  write(
    dir .. "/.newcode/login-rate-limit/record.json",
    '{"version":1,"story":"login-rate-limit","revision":1,"status":"open","steps":{"decide":{"state":"understood","revision":1}}}'
  )
  local panel = session(dir)
  has(text(panel), "○ 4  Decide who is blocked")
  vim.cmd("Newcode")
end)
test("turn: skip is allowed, and the record says what failed", function()
  local dir = demo()
  local panel, code = session(dir)
  press("]n<Space>vd<Space>vd<Space>vd")
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  press("<Space>vs")
  has(text(panel), "4  Decide who is blocked  you  skipped")
  notes = {}
  press("<Space>vd<Space>vd")
  has(text(panel), "5 understood, 1 skipped")
  has(text(panel), "▶ ○ Final question")
  eq("skipped", saved_record(dir).steps.decide.state)
  eq({ "5 old failures: allowed" }, saved_record(dir).turns.decide.failing)
  vim.cmd("Newcode")
end)
test("turn: unsaved code is not accepted", function()
  local _, code = session(demo())
  press("]n]n]n]n")
  local buf = vim.api.nvim_win_get_buf(code)
  vim.api.nvim_buf_set_lines(buf, 10, -2, false, solution)
  notes = {}
  press("<Space>vd")
  has(notes[1], "save src/auth/rate-limit.ts first")
  vim.cmd("Newcode")
  vim.api.nvim_buf_delete(buf, { force = true })
end)
test("turn: a loop that never ends is stopped, with no process left", function()
  config.setup({ test_timeout = 1500 })
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, { "  while (true) {}" })
  wait_for(panel, "Is there a loop that never ends?")
  config.setup({})
  vim.wait(300, function()
    return false
  end)
  local left = vim.system({ "pgrep", "-f", dir }, { text = true }):wait()
  eq("", left.stdout)
  vim.cmd("Newcode")
end)
test("turn: without a test command the reason is shown and nothing is recorded", function()
  config.setup({ tests = {} })
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "This project has no test command for src/auth/login.test.ts")
  has(text(panel), "→ Show a prompt for your AI agent")
  eq({ 1, 0, nil }, {
    saved_record(dir).turns.decide.tries,
    saved_record(dir).turns.decide.failed_runs,
    saved_record(dir).turns.decide.passed,
  })
  config.setup({})
  vim.cmd("Newcode")
end)
-- The map --------------------------------------------------------------------

local graph = require("newcode.graph")
local function boxes(ids)
  return vim.tbl_map(function(id)
    return { id = id, label = id, note = "" }
  end, ids)
end
local function drawn(nodes, edges, selected)
  local lines = graph.render(nodes, edges, selected).lines
  return "\n"
    .. table.concat(
      vim.tbl_map(function(line)
        return (line:gsub("%s+$", ""))
      end, lines),
      "\n"
    )
    .. "\n"
end

test("graph: a fork, with the selected box in bold", function()
  eq(
    [[

                     ╭───╮
                ┌───▶│ c │
┏━━━┓     ╭───╮ │    │   │
┃ a ┃────▶│ b │─┤    ╰───╯
┃   ┃     │   │ │    ╭───╮
┗━━━┛     ╰───╯ └───▶│ d │
                     │   │
                     ╰───╯
]],
    drawn(boxes({ "a", "b", "c", "d" }), { { "a", "b" }, { "b", "c" }, { "b", "d" } }, "a")
  )
end)
test("graph: circles, repeated and unknown edges never break it", function()
  local text_now = drawn(
    boxes({ "a", "b", "c" }),
    { { "a", "b" }, { "b", "a" }, { "a", "b" }, { "a", "a" }, { "b", "x" }, { "b", "c" }, { "c", "a" } },
    "a"
  )
  for _, part in ipairs({ " a ", " b ", " c ", "▶", "◀" }) do
    has(text_now, part)
  end
end)
test("graph: every line has the same width, also with wide text", function()
  local nodes = {
    { id = 1, label = "日本語 ñ", note = "x" },
    { id = 2, label = ("long "):rep(20) },
    { id = 3, label = "a\nb" },
  }
  local drawing = graph.render(nodes, { { 1, 2 }, { 1, 3 } }, 2)
  for _, line in ipairs(drawing.lines) do
    eq(drawing.width, vim.fn.strdisplaywidth(line))
  end
end)
test("map: moves with h j k l, and the story and the code follow", function()
  local panel, code = session(demo())
  press("<Space>vm")
  local map = vim.api.nvim_get_current_win()
  eq("newcode-map", vim.bo[vim.api.nvim_win_get_buf(map)].filetype)
  has(text(map), "login.test.ts")
  has(text(map), "not changed")
  press("l")
  has(text(panel), "Step 5 of 6")
  eq("login.ts:8", at(code))
  press("l")
  has(text(panel), "Step 4 of 6")
  has(text(map), "▶ 4, you")
  press("l")
  has(text(panel), "Step 2 of 6")
  press("h")
  press("j") -- not changed: no step to show, so the story stays
  has(text(panel), "Step 4 of 6")
  eq(map, vim.api.nvim_get_current_win())
  press("k")
  press("<CR>")
  eq(code, vim.api.nvim_get_current_win())
  eq("rate-limit.ts:10", at(code))
  eq(false, vim.api.nvim_win_is_valid(map))
  vim.cmd("Newcode")
end)
test("map: follows the story, and closing it keeps the story open", function()
  local panel = session(demo())
  press("<Space>vm]n]n<Space>vd")
  local map = vim.api.nvim_get_current_win()
  has(text(map), "✓ 2 understood")
  has(text(map), "▶ 3")
  vim.cmd("close")
  vim.wait(100, function()
    return false
  end)
  eq(true, require("newcode.view").is_open())
  press("<Space>vm")
  has(text(vim.api.nvim_get_current_win()), "▶ 3")
  press("<Space>vm")
  eq(2, #vim.api.nvim_tabpage_list_wins(0))
  has(text(panel), "Step 3 of 6")
  vim.cmd("Newcode")
end)
test("map: opens by itself for a big change, and a story without map is fine", function()
  config.setup({ big_change_files = 3 })
  local dir = demo()
  vim.cmd.cd(dir)
  vim.cmd("edit src/auth/login.ts")
  vim.cmd("Newcode")
  eq(3, #vim.api.nvim_tabpage_list_wins(0))
  vim.cmd("Newcode")
  config.setup({})
  local story, path = load(dir)
  story.overview.map = nil
  write(path, vim.json.encode(story))
  local panel = session(dir)
  notes = {}
  press("<Space>vm")
  has(notes[1], "this story has no map")
  assert(not text(panel):find("<leader>vm", 1, true))
  vim.cmd("Newcode")
end)

-- The help ladder -------------------------------------------------------------

test("help: hints, then gaps, then the AI, one at a time", function()
  local dir = demo()
  local panel, code = session(dir)
  local function body()
    return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(code), 9, -1, false)
  end
  local function turn()
    return saved_record(dir).turns.decide
  end
  press("]n<Space>vh")
  press("]n]n]n")
  has(text(panel), "shows hint 1 of 2")
  press("<Space>vh")
  has(text(panel), "Hint 1: Keep only the recent times first")
  assert(not text(panel):find("Hint 2", 1, true))
  press("<Space>vh")
  has(text(panel), "Hint 2: Read the goal again")
  has(text(panel), "with 3 gaps to fill")
  eq({ "hints", 2, "developer" }, { turn().help, turn().hints, turn().written_by })
  eq('  throw new Error("newcode: your turn")', body()[2]) -- hints never touch the code

  press("<Space>vh")
  press("<Esc>")
  eq({
    "export function isBlocked(key: string): boolean {",
    "  const since = Date.now() - _1_",
    "  const recent = (failures.get(key) ?? []).filter((t) => _2_)",
    "  failures.set(key, recent)",
    "  return recent.length _3_ loginLimit.max",
    "}",
  }, body())
  has(text(panel), "_2_  Which failures still count?")
  eq({ "gaps", "developer" }, { turn().help, turn().written_by })

  -- The AI version is locked: open gaps are not a try.
  has(text(panel), "opens after one try")
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, "No check could run.") -- open gaps are not valid TypeScript
  eq({ nil, 0 }, { turn().tries, turn().failed_runs })
  notes = {}
  press("<Space>vh")
  has(notes[1], "opens after one try")
  has(table.concat(body(), "\n"), "_1_")
  write_turn(code, no_window)
  wait_for(panel, "lets the AI write it")
  eq({ 1, 1 }, { turn().tries, turn().failed_runs })
  press("<Space>vh")
  has(table.concat(body(), "\n"), "return recent.length >= loginLimit.max")
  has(text(panel), "The AI wrote this step.")
  has(text(panel), "4  Decide who is blocked  AI")
  eq({ "ai", "ai" }, { turn().help, turn().written_by })
  notes = {}
  press("<Space>vh")
  has(notes[1], "no more help")
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, "All checks pass")
  eq("ai", turn().written_by)
  vim.cmd("Newcode")
end)
test("help: a try is code of your own, right or wrong", function()
  local help = require("newcode.help")
  local turn = { stub = '  error("newcode: your turn")' }
  local function is_try(body)
    return help.is_try(turn, body)
  end
  eq({ true, true }, { is_try("  return 1"), is_try("  -- no idea\n  return nil") })
  eq({ false, false }, { is_try(""), is_try("  \n\t") })
  eq({ false, false }, { is_try(turn.stub), is_try("  local a = 1\n" .. turn.stub) })
  eq({ false, true }, { is_try("  return loss _1_"), is_try("  return a_1") })
  eq({ false, false, true, true }, {
    help.has_tried(nil),
    help.has_tried({ tries = 0, failed_runs = 3 }),
    help.has_tried({ tries = 1 }),
    help.has_tried({ failed_runs = 2 }), -- a record from before
  })
end)
test("help: saving the empty function does not open the AI version", function()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, "✗ no failures: allowed")
  eq(0, saved_record(dir).turns.decide.failed_runs)
  press("<Space>vh<Space>vh<Space>vh")
  press("<Esc>")
  notes = {}
  press("<Space>vh")
  has(notes[1], "Or skip the step with <leader>vs")
  eq("gaps", saved_record(dir).turns.decide.help)
  vim.cmd("Newcode")
  vim.cmd("silent! bwipeout! " .. dir .. "/src/auth/rate-limit.ts")
end)
test("help: without checks the AI version is never locked", function()
  local help = require("newcode.help")
  local turn = { solution = { "x" }, hints = {}, gaps = {} }
  eq({ "ai", nil }, { help.next({ your_turn = turn }).rung, help.next({ your_turn = turn }).locked })
  turn.checks = { file = "a", tests = { "t" } }
  eq({ "ai", true }, { help.next({ your_turn = turn }).rung, help.next({ your_turn = turn }).locked })
end)

test("help: u brings back the code that was replaced", function()
  local panel, code = session(demo())
  press("]n]n]n]n")
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  local buf = vim.api.nvim_win_get_buf(code)
  local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  press("<Space>vh<Space>vh<Space>vh")
  press("<Esc>")
  has(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"), "_1_")
  press("u")
  eq(before, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  vim.cmd("Newcode")
end)
test("help: special characters in the solution stay as they are", function()
  local help = require("newcode.help")
  local turn = { solution = { "  return `${a}` + '\\n' + b", "}" }, gaps = { { find = "b", ask = "?" } } }
  vim.cmd("enew")
  vim.snippet.expand(help.snippet(turn))
  press("<Esc>")
  eq({ "  return `${a}` + '\\n' + _1_", "}" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  vim.bo.modified = false
end)
test("check: the config decides where you get a turn", function()
  local dir = demo()
  local story = load(dir)
  local function with(turn)
    config.setup({ your_turn = turn })
    local found = problems(dir, story)
    config.setup({})
    return found
  end
  eq({}, with({ always = { "src/auth/**" } }))
  eq({}, with({ decide = "rules", always = { "src/auth/**" } }))
  has(with({ never = { "src/auth/**" } })[1], "the config gives no turn in this path")
  has(with({ decide = "rules", always = { "src/other/**" } })[1], "only in `always` paths")
  eq(
    { "The config always gives a turn here, but the story has none: src/config.ts" },
    with({ always = { "src/config.ts" } })
  )
end)

-- The command line of the skill -------------------------------------------------

local state_home = vim.fn.tempname()
local function cli(...)
  local cmd = { "nvim", "--clean", "--headless", "-l", here .. "/skills/newcode-story/scripts/story.lua", ... }
  local res = vim.system(cmd, { text = true, env = { XDG_STATE_HOME = state_home } }):wait()
  return res.code, res.stdout .. res.stderr
end

-- Questions, final question, approve ---------------------------------------------

---A fake Claude: it keeps what it got, and prints what the test wants.
local function fake_claude(reply, code)
  local dir = vim.fn.tempname()
  write(dir .. "/reply.json", type(reply) == "table" and vim.json.encode(reply) or reply)
  write(
    dir .. "/claude",
    ([[#!/bin/sh
printf '%%s\n' "$@" > '%s/args'
cat > '%s/input'
cat '%s/reply.json'
exit %d
]]):format(dir, dir, dir, code or 0)
  )
  vim.uv.fs_chmod(dir .. "/claude", 493)
  config.setup({ agent = { cmd = dir .. "/claude", model = "test", timeout = 5000 } })
  return dir
end
local function judged(found, feedback)
  local data = { found = found, feedback = feedback }
  return { type = "result", is_error = false, result = vim.json.encode(data), structured_output = data }
end
---Write in the input below the story, and send.
local function type_and_send(words)
  eq("newcode-input", vim.bo.filetype)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(words, "\n"))
  press("<CR>")
  assert(vim.bo.filetype ~= "newcode-input", "the input did not close")
end
local function choose(panel, part)
  vim.api.nvim_set_current_win(panel)
  vim.fn.cursor(1, 1)
  assert(vim.fn.search("\\V" .. part) > 0, part .. " not in:\n" .. text(panel))
  press("<CR>")
end

test("talk: an answer is compared, and a missing idea is never revealed", function()
  local fake = fake_claude(judged({ "ten", "invented" }, "Think about where each server counts."))
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n]n")
  has(text(panel), "How many wrong passwords can one attacker try")
  press("<Space>vr")
  type_and_send("10 tries")
  wait_for(panel, "You have 1 of 2 main ideas.")
  has(text(panel), "✓ 10 tries.")
  has(text(panel), "One idea is missing.")
  has(text(panel), "Think about where each server counts.")
  assert(not text(panel):find("has its own Map", 1, true), "the missing idea was revealed")
  local entry = saved_record(dir).questions[1]
  eq(
    { "check-first", "ai", "10 tries", { "ten" }, "ai", 1 },
    { entry.step, entry.from, entry.answer, entry.ideas_found, entry.compared_by, entry.tries }
  )
  local args = read(fake .. "/args")
  for _, flag in ipairs({ "--safe-mode", "--strict-mcp-config", "dontAsk", "Read(**/.env)", "--no-session-persistence" }) do
    has(args, flag)
  end
  has(read(fake .. "/input"), "<answer>\n10 tries\n</answer>")
  -- A second answer replaces the first.
  press("<Space>vr")
  eq("10 tries", vim.api.nvim_get_current_line())
  type_and_send("10, each server counts alone")
  vim.wait(3000, function()
    return (saved_record(dir).questions[1] or {}).tries == 2
  end, 20)
  eq(1, #saved_record(dir).questions)
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("talk: you can ask the AI, with the diff and without the solution", function()
  local fake = fake_claude({ type = "result", is_error = false, result = "Yes, the Map lives in memory." })
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n<Space>va")
  type_and_send("Does a restart clear the count?")
  wait_for(panel, "Yes, the Map lives in memory.")
  has(text(panel), "You asked")
  local entry = saved_record(dir).questions[1]
  eq({ "decide", "developer", "Yes, the Map lives in memory." }, { entry.step, entry.from, entry.answer })
  local sent, args = read(fake .. "/input"), read(fake .. "/args")
  has(sent, "Decide who is blocked")
  has(args, "give a hint and never the code")
  has(args, "Read,Grep,Glob")
  assert(not sent:find("recent.length >=", 1, true), "the solution was sent")
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("talk: when the AI fails, nothing is lost and you can go on", function()
  fake_claude("Invalid API key", 1)
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n]n<Space>vr")
  type_and_send("10, every server counts alone")
  wait_for(panel, "The AI did not answer: Invalid API key")
  has(text(panel), "Compare it yourself.")
  choose(panel, "10 tries.")
  has(text(panel), "✓ 10 tries.")
  eq({ "ten" }, saved_record(dir).questions[1].ideas_found)
  press("<CR>")
  eq({}, saved_record(dir).questions[1].ideas_found)
  eq("developer", saved_record(dir).questions[1].compared_by)
  press("<Space>va")
  type_and_send("why?")
  wait_for(panel, "Invalid API key. <cr> asks again")
  fake_claude({ type = "result", result = "Because." })
  choose(panel, "asks again")
  wait_for(panel, "Because.")
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("talk: a new answer is visible, also in a small window", function()
  fake_claude({ type = "result", result = ("A long answer. "):rep(12) .. "The end." })
  local dir = demo()
  local panel = session(dir)
  local function visible(part)
    -- No :redraw here: without a screen and with two tabs it crashes Neovim 0.12.7.
    local first, last = unpack(vim.api.nvim_win_call(panel, function()
      return { vim.fn.line("w0"), vim.fn.line("w$") }
    end))
    has(table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(panel), first - 1, last, false), "\n"), part)
  end
  press("]n]n]n]n]n<Space>va")
  type_and_send("Why?")
  wait_for(panel, "The end.")
  visible("The end.")
  visible("Why?")
  press("]n[n")
  visible("Login rate limit")
  press("]n]n]n]n")
  vim.o.lines = 24
  press("[n]n")
  visible("Read step 1")
  visible("Not now")
  vim.o.lines = 40
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("talk: without Claude you compare yourself, and asking says why not", function()
  config.setup({ agent = false })
  local panel = session(demo())
  press("]n]n]n]n]n<Space>vr")
  type_and_send("10")
  has(text(panel), "Compare it yourself.")
  assert(not text(panel):find("ask the AI", 1, true))
  notes = {}
  press("<Space>va")
  has(notes[1], "Claude Code was not found")
  vim.cmd("Newcode")
end)
test("talk: closing the story while the AI thinks is safe", function()
  local fake = fake_claude(judged({}, ""))
  write(fake .. "/claude", "#!/bin/sh\nsleep 20\n")
  local dir = demo()
  session(dir)
  press("]n]n]n]n]n<Space>vr")
  type_and_send("my answer")
  vim.cmd("Newcode")
  vim.wait(400, function()
    return false
  end)
  eq("", vim.system({ "pgrep", "-f", fake }, { text = true }):wait().stdout)
  eq("my answer", saved_record(dir).questions[1].answer)
  config.setup({ agent = false })
end)
test("talk: the final question points to the step to read again", function()
  fake_claude(judged({ "answer-429" }, "And who is blocked?"))
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n]n]n]n")
  eq(panel, vim.api.nvim_get_current_win())
  press("<CR>") -- the cursor is on the first choice: answer
  type_and_send("They get a 429")
  wait_for(panel, "You have 1 of 3 main ideas.")
  has(text(panel), "One idea is missing. Read step 5 again.")
  choose(panel, "The AI is wrong")
  type_and_send("I said it")
  has(text(panel), "Your note: the AI is wrong")
  local final = saved_record(dir).final_question
  eq({ "They get a 429", { "answer-429" }, "I said it" }, { final.answer, final.ideas_found, final.ai_is_wrong })
  choose(panel, "One idea is missing")
  has(text(panel), "Step 5 of 6")
  eq("login.ts:8", at(code))
  eq(code, vim.api.nvim_get_current_win())
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
-- The right answers -----------------------------------------------------------------

test("answers: only your own answers count, never a copy", function()
  local talk = require("newcode.talk")
  eq({ 2, 2, 0 }, { talk.best(1, 2, false), talk.best(2, 1, false), talk.best(0, 0, false) })
  eq({ 1, 0 }, { talk.best(1, 2, true), talk.best(0, 2, true) })
end)

---Send an answer to the question of this page. The fake AI finds these ideas in it.
local function answer_with(panel, found)
  local feedback = "Feedback " .. vim.uv.hrtime()
  fake_claude(judged(found, feedback))
  press("<Space>vr")
  type_and_send("an answer")
  wait_for(panel, feedback)
end
test("answers: a step shows the answer after two tries, then a copy gives nothing", function()
  local profile = require("newcode.profile")
  vim.fn.delete(profile.file())
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n]n")
  has(text(panel), "The answer opens after 2 tries.")
  answer_with(panel, { "ten" })
  has(text(panel), "The answer opens after 1 more try.")
  assert(not text(panel):find("Show the answer", 1, true))
  answer_with(panel, { "ten" })
  assert(not text(panel):find("has its own Map", 1, true), "shown before you asked")
  choose(panel, "Show the answer")
  has(text(panel), "○ Each server has its own Map")
  eq(2, saved_record(dir).seen["question:check-first"].tries)
  answer_with(panel, { "ten", "own-map" })
  has(text(panel), "You saw the answer before, so this one does not count.")
  local entry = saved_record(dir).questions[1]
  eq({ 1, 1, true }, { entry.first_found, entry.best_found, entry.after_answer })
  eq({ 1, 0.5 }, { #profile.load().results, profile.load().results[1].score })
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("answers: the number of tries is an option", function()
  local function first(option)
    config.setup({ agent = false, answer_after = option })
    local panel = session(demo())
    press("]n]n]n]n]n")
    local shown = text(panel)
    vim.cmd("Newcode")
    return shown
  end
  has(first(0), "→ Show the answer")
  has(first(1), "The answer opens after 1 try.")
  assert(not first(false):find("nswer opens", 1, true))
  config.setup({ agent = false })
end)
test("answers: the page at the end shows what you tried, the rest waits for you", function()
  fake_claude(judged({ "ten" }, "Feedback one"))
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n]n<Space>vr")
  type_and_send("ten tries")
  wait_for(panel, "Feedback one")
  press("]n]n]n")
  has(text(panel), "Answers")
  has(text(panel), "You  ten tries")
  has(text(panel), "✓ 10 tries.")
  has(text(panel), "○ Each server has its own Map")
  has(text(panel), "You did not answer it.")
  assert(not text(panel):find("The next try gets a 429", 1, true), "shown before you asked")
  eq({ "question:check-first" }, vim.tbl_keys(saved_record(dir).seen))
  choose(panel, "Show the answer")
  has(text(panel), "○ The next try gets a 429 answer.  step 5")
  eq(0, saved_record(dir).seen.final.tries)
  press("]n")
  has(text(panel), "Answers seen    2 of 2")
  press("[n")
  choose(panel, "The next try gets a 429")
  has(text(panel), "Step 5 of 6")
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("answers: seeing one without a try is a skip, also when you copy it", function()
  local profile = require("newcode.profile")
  vim.fn.delete(profile.file())
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n]n]n]n]n")
  choose(panel, "Show the answer")
  press("[n[n[n")
  answer_with(panel, { "ten", "own-map" })
  eq({}, profile.load().results)
  eq(nil, saved_record(dir).cards)
  choose(panel, "○ Approve")
  choose(panel, "Approve anyway, without git")
  local result = vim.iter(profile.load().results):find(function(found)
    return found.key:find("question:check-first", 1, true) ~= nil
  end)
  eq({ 0, true }, { result.score, result.skipped })
  config.setup({ agent = false })
end)
test("answers: a new question of the AI starts closed again", function()
  local talk = require("newcode.talk")
  local page = { step = { id = "a", question = { ask = "Old?", ideas = { { id = "x" } } } } }
  local S = { record = { questions = {} }, waiting = {}, pages = { page } }
  eq({ true, false }, { talk.show(S, page), talk.show(S, page) })
  eq(true, talk.is_open(S, page))
  page.step.question.ask = "New?"
  eq(false, talk.is_open(S, page))
end)
-- Compare and swap -----------------------------------------------------------------

test("compare: both versions, and the choice goes in the record", function()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  notes = {}
  press("<Space>vc")
  has(notes[1], "after your checks pass")
  write_turn(code, solution)
  wait_for(panel, "compare with the AI version")
  press("<Space>vc")
  eq(3, #vim.api.nvim_tabpage_list_wins(0))
  local ai = vim.api.nvim_tabpage_list_wins(0)[3]
  has(text(ai), "failures.set(key, recent)")
  assert(not text(code):find("failures.set(key, recent)", 1, true))
  has(text(panel), "a function that sounds like a question now also changes data")
  eq({ panel, "→ Keep mine" }, { vim.api.nvim_get_current_win(), vim.api.nvim_get_current_line() })
  press("<CR>")
  type_and_send("It only reads")
  eq(2, #vim.api.nvim_tabpage_list_wins(0))
  has(text(panel), "You kept your version. It only reads")
  eq({ "developer", "It only reads" }, { saved_record(dir).turns.decide.kept, saved_record(dir).turns.decide.note })

  press("<Space>vc")
  choose(panel, "Take the AI version")
  has(text(code), "failures.set(key, recent)")
  eq("ai", saved_record(dir).turns.decide.kept)
  press("]n]n]n]n]n") -- the last page says which version you kept
  has(text(panel), "You took the AI version.")
  press("[n[n[n[n[n")
  eq("developer", saved_record(dir).turns.decide.written_by)
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, "All checks pass")
  press("<Space>vc")
  has(text(panel), "It is the same as yours.")
  press("]n")
  eq(2, #vim.api.nvim_tabpage_list_wins(0))
  vim.cmd("Newcode")
end)
test("compare: closing its window, or the AI wrote it", function()
  local panel, code = session(demo())
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "compare with the AI version")
  press("<Space>vc")
  vim.api.nvim_win_close(vim.api.nvim_tabpage_list_wins(0)[3], true)
  vim.wait(200, function()
    return false
  end)
  eq(true, require("newcode.view").is_open())
  assert(not text(panel):find("Keep mine", 1, true))
  vim.cmd("Newcode")
end)

local exercise = {
  goal = "Remember when each wrong password happened.",
  given = { { name = "key", means = "who tries" }, { name = "broken" }, "broken" },
  examples = { { input = "first failure", result = "a list with 1 time" }, { input = 5, result = "broken" } },
  pseudo = { "take the old times, or none", "add the time of now" },
  hints = { "Look at the Map.", "Keep the old times too." },
  gaps = {
    { find = "?? []", ask = "And the first time?" },
    { find = "times", ask = "twice, so not usable" },
    { find = "Date.now()", ask = "What do we save?" },
  },
  compare = "Creates a new list each time.",
  test_file = "src/auth/login.test.ts",
  tests = { "no failures: allowed", "5 failures in a minute: blocked", "the 6th wrong password gets 429", "invented" },
}
local function prepared()
  return fake_claude({ type = "result", result = "{}", structured_output = exercise })
end
local function file_text(dir, file)
  return read(dir .. "/" .. file)
end

test("swap: finds the body of the function under the cursor", function()
  local swap = require("newcode.swap")
  vim.cmd("enew")
  vim.bo.filetype = "lua"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, {
    "local x = 1",
    "local function outer(a)",
    "  local inner = function()",
    "    return a",
    "  end",
    "",
    "  return inner",
    "end",
  })
  eq({ 4, 4 }, { swap.function_body(0, 3) })
  eq({ 3, 7 }, { swap.function_body(0, 6) })
  eq({ 3, 7 }, { swap.function_body(0, 1) })
  eq({}, { swap.function_body(0, 0) })
  eq({ true, true, true }, { swap.complete(0, 3, 7), swap.complete(0, 4, 4), swap.complete(0, 7, 7) })
  eq({ false, false, false }, { swap.complete(0, 3, 4), swap.complete(0, 4, 5), swap.complete(0, 2, 3) })
  vim.bo.modified = false
end)
test("swap: you get the code you choose, the AI writes the old one", function()
  prepared()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n")
  vim.api.nvim_win_set_cursor(code, { 6, 4 })
  notes = {}
  press("Vj<Space>vx")
  has(text(panel), "the AI prepares your new turn")
  wait_for_note()
  -- Only tests that pass with the code and fail without it are kept.
  has(notes[1], "your new turn is ready, with 2 checks")
  has(text(panel), "Step 3 of 6")
  has(text(panel), "3  Remember each failure  you")
  has(text(panel), "Remember when each wrong password happened.")
  has(text(panel), "first failure  →  a list with 1 time")
  has(text(panel), "add the time of now")
  assert(not text(panel):find("broken", 1, true))
  assert(not text(panel):find("4  Decide who is blocked  you", 1, true))
  local now = file_text(dir, "src/auth/rate-limit.ts")
  has(now, 'export function recordFailure(key: string) {\n  throw new Error("newcode: your turn")\n}')
  has(now, "return recent.length >= loginLimit.max")
  local saved = saved_record(dir).swap
  eq({ { "decide" }, "remember", 2 }, { saved.from, saved.turns[1].to, #saved.turns[1].turn.gaps })
  has(text(panel), "○ 5 failures in a minute: blocked")

  -- It is a normal turn, also after you open the story again.
  vim.cmd("Newcode")
  panel, code = session(dir)
  press("]n]n]n")
  has(text(panel), "3  Remember each failure  you")
  local buf = vim.api.nvim_win_get_buf(code)
  vim.api.nvim_buf_set_lines(buf, 5, 6, false, { "  failures.set(key, [...(failures.get(key) ?? []), Date.now()])" })
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, "All checks pass")
  press("]n")
  has(text(panel), "You swapped this turn, so the AI wrote this part.")
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("swap: back to the first turn needs no AI", function()
  local fake = prepared()
  local dir = demo()
  local panel, code = session(dir)
  local first = file_text(dir, "src/auth/rate-limit.ts")
  press("]n]n]n")
  vim.api.nvim_win_set_cursor(code, { 6, 4 })
  notes = {}
  press("Vj<Space>vx")
  wait_for_note()
  os.remove(fake .. "/args")
  press("]n")
  vim.api.nvim_win_set_cursor(code, { 10, 4 })
  notes = {}
  press("Vjjj<Space>vx")
  has(notes[1], "this is your turn again")
  eq(nil, vim.uv.fs_stat(fake .. "/args"))
  eq(first, file_text(dir, "src/auth/rate-limit.ts"))
  eq(nil, saved_record(dir).swap)
  has(text(panel), "4  Decide who is blocked  you")
  has(text(panel), "○ 5 old failures: allowed")
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("swap: three turns in a row keep the story right", function()
  prepared()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n")
  vim.api.nvim_win_set_cursor(code, { 6, 4 })
  notes = {}
  press("Vj<Space>vx")
  wait_for_note()
  press("]n]n")
  eq("login.ts:8", at(code))
  notes = {}
  press("Vjjj<Space>vx") -- a selection, not a function
  wait_for_note()
  has(notes[1], "your new turn is ready")
  has(text(panel), "5  Check before the password  you")
  for _, other in ipairs({ "3  Remember each failure  you", "4  Decide who is blocked  you" }) do
    assert(not text(panel):find(other, 1, true), other)
  end
  has(
    file_text(dir, "src/auth/login.ts"),
    'export async function login(req: LoginRequest) {\n  throw new Error("newcode: your turn")\n\n'
  )
  has(file_text(dir, "src/auth/rate-limit.ts"), "failures.set(key, [...times, Date.now()])")
  eq({ from = { "decide" }, to = "check-first", count = 1 }, {
    from = saved_record(dir).swap.from,
    to = saved_record(dir).swap.turns[1].to,
    count = #saved_record(dir).swap.turns,
  })
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("swap: refuses with a reason, and changes nothing", function()
  prepared()
  local dir = demo()
  local _, code = session(dir)
  local before = file_text(dir, "src/auth/rate-limit.ts")
  local function refused(lnum, keys, reason)
    vim.api.nvim_set_current_win(code)
    vim.api.nvim_win_set_cursor(code, { lnum, 0 })
    notes = {}
    press(keys .. "<Space>vx")
    has(notes[1] or "nothing was said", reason)
  end
  press("]n]n]n")
  refused(3, "", "put the cursor in a function")
  refused(11, "V", "this is already your turn")
  refused(5, "Vj", "complete block")
  refused(4, "V", "there is no code here")
  press("]n]n")
  refused(24, "V", "this code was here before the change")
  refused(8, "V12j", "too long")
  press("[n[n")
  vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(code), 0, 0, false, { "// not saved" })
  refused(7, "Vj", "save or undo src/auth/rate-limit.ts first")
  eq(before, file_text(dir, "src/auth/rate-limit.ts"))
  vim.cmd("Newcode")
  vim.cmd("silent! bwipeout! " .. dir .. "/src/auth/rate-limit.ts")
  config.setup({ agent = false })
end)
test("swap: when the AI fails, or you close the story, the files stay as they were", function()
  fake_claude("Overloaded", 1)
  local dir = demo()
  local panel, code = session(dir)
  local before = file_text(dir, "src/auth/rate-limit.ts")
  press("]n]n]n")
  vim.api.nvim_win_set_cursor(code, { 6, 4 })
  notes = {}
  press("Vj<Space>vx")
  vim.wait(5000, function()
    return #notes > 0
  end, 20)
  has(notes[1], "no swap: Overloaded")
  assert(not text(panel):find("prepares your new turn", 1, true))
  local fake = prepared()
  write(fake .. "/claude", "#!/bin/sh\nsleep 20\n")
  press("Vj<Space>vx")
  vim.cmd("Newcode")
  vim.wait(400, function()
    return false
  end)
  eq(before, file_text(dir, "src/auth/rate-limit.ts"))
  eq(nil, saved_record(dir).swap)
  config.setup({ agent = false })
end)

-- The rating -----------------------------------------------------------------------

local rating = require("newcode.rating")
local profile = require("newcode.profile")

local function fresh_profile()
  vim.env.XDG_DATA_HOME = vim.fn.tempname()
end
local function round(number)
  return math.floor(number + 0.5)
end

test("rating: the numbers of the plan", function()
  local function change(score, skipped)
    return round(rating.change(1000, { level = 2, score = score, skipped = skipped }, 0))
  end
  eq({ 16, 13, -2, -4 }, { change(1), change(rating.score_question(2, 3, 3)), change(0), change(0, true) })
  -- The same exercise gives less to somebody who is already strong.
  eq(true, rating.change(1400, { level = 2, score = 1 }, 0) < 4)
  eq(8, round(rating.change(1000, { level = 2, score = 1 }, 10)))
end)
test("rating: a try always costs less than a skip", function()
  for level = 1, 5 do
    for you = 600, 2000, 100 do
      local try = rating.change(you, { level = level, score = 0 }, 0)
      local skip = rating.change(you, { level = level, score = 0, skipped = true }, 0)
      assert(try > skip, ("level %d, rating %d: try %.2f, skip %.2f"):format(level, you, try, skip))
    end
  end
end)
test("rating: a loss stays a loss, but a small one", function()
  local try = rating.change(1000, { level = 2, score = 0 }, 0)
  local skip = rating.change(1000, { level = 2, score = 0, skipped = true }, 0)
  eq({ true, true }, { try < 0 and try > -3, skip < 0 and skip > -5 })
end)
test("rating: help lowers the score of code, failed runs do not", function()
  local function score(help, hints, failed, by)
    return rating.score_turn({ help = help, hints = hints, failed_runs = failed, written_by = by or "developer" })
  end
  eq(
    { 1, 1, 0.9, 0.8, 0.6 },
    { score("body"), score("body", 0, 9), score("hints", 1), score("hints", 2), score("gaps", 2) }
  )
  eq({ 0, 0.2 }, { score("ai", 2, 0, "ai"), score("ai", 2, 3, "ai") })
end)
test("rating: only a better result replaces the old one, in its place", function()
  fresh_profile()
  local function put(key, score, skipped)
    return assert(profile.put({ key = key, skill = "technical", level = 2, score = score, skipped = skipped }))
  end
  put("a", 0.5)
  put("b", 0, true)
  put("a", 0.2)
  put("a", 1)
  local results = put("b", 0).results
  eq({ 2, "a", 1, "b", nil }, { #results, results[1].key, results[1].score, results[2].key, results[2].skipped })
  local skills, changes = rating.replay(results)
  eq({ 2, 16, true }, { skills.technical.count, round(changes.a.change), changes.b.change < 0 })
  eq(1, #assert(profile.drop("a")).results)
end)
test("rating: a damaged profile is never overwritten, and the story goes on", function()
  fresh_profile()
  write(profile.file(), '{ "results": [ { "key": 1 } ] }')
  notes = {}
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "All checks pass")
  assert(not text(panel):find("✓ Solved", 1, true))
  has(table.concat(notes, "\n"), "this file is damaged")
  eq('{ "results": [ { "key": 1 } ] }', read(profile.file()))
  vim.cmd("Newcode")
end)
test("game: solved code counts at once, and only once", function()
  fresh_profile()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  assert(not text(panel):find("✓ Solved", 1, true))
  write_turn(code, solution)
  wait_for(panel, "✓ Solved")
  has(text(panel), "Code · TypeScript  1016  ▲ +16")
  write_turn(code, solution)
  wait_for(panel, "All checks pass")
  eq(
    { 1, "code/typescript", 1 },
    { #profile.load().results, profile.load().results[1].skill, profile.load().results[1].score }
  )
  vim.cmd("Newcode")
end)
test("game: a better answer wins points back, a worse one takes nothing", function()
  fresh_profile()
  local dir = demo()
  local panel = session(dir)
  local function answer(found)
    fake_claude(judged(found, "Feedback " .. #found))
    press("<Space>vr")
    type_and_send("an answer")
    wait_for(panel, "Feedback " .. #found)
  end
  press("]n]n]n]n]n")
  answer({ "ten" })
  has(text(panel), "Half right")
  has(text(panel), "Technical  1000  no change")
  answer({ "ten", "own-map" })
  has(text(panel), "✓ Solved")
  has(text(panel), "Technical  1012  ▲ +12")
  answer({})
  has(text(panel), "Technical  1012  ▲ +12")
  local entry = saved_record(dir).questions[1]
  eq({ 1, 2, 3 }, { entry.first_found, entry.best_found, entry.tries })
  -- Every try is in the record.
  eq({ 2, { "ten" }, "Feedback 2" }, { #entry.earlier, entry.earlier[1].ideas_found, entry.earlier[2].feedback })
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("game: what is not measured changes nothing", function()
  fresh_profile()
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n]n<Space>vr")
  type_and_send("10, and I compare it myself")
  choose(panel, "10 tries.")
  eq({}, profile.load().results)
  fake_claude(judged({}, "No."))
  press("]n]n")
  vim.cmd("Newcode")
  panel = session(dir)
  press("]n]n]n]n]n]n]n<CR>")
  type_and_send("They get a 429")
  wait_for(panel, "Not yet. Try again")
  eq(1, #profile.load().results)
  choose(panel, "The AI is wrong")
  type_and_send("I said it")
  eq({}, profile.load().results)
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("game: what you skip counts only when you approve, and can still be won", function()
  fresh_profile()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n<Space>vs")
  eq({}, profile.load().results)
  choose(panel, "○ Approve")
  notes = {}
  choose(panel, "Approve anyway, without git")
  -- The final question is harder, so skipping it costs less.
  has(table.concat(notes, "\n"), "Rating: Code · TypeScript 996 (-4), Technical 996 (-4), Business · ")
  has(table.concat(notes, "\n"), " 998 (-2)")
  eq({ 3, true }, { #profile.load().results, profile.load().results[1].skipped })
  panel, code = session(dir)
  choose(panel, "4  Decide who is blocked")
  write_turn(code, solution)
  wait_for(panel, "Code · TypeScript  1016  ▲ +16")
  eq(3, #profile.load().results)
  vim.cmd("Newcode")
end)
test("game: turned off, nothing is shown and nothing is saved", function()
  fresh_profile()
  config.setup({ agent = false, game = false })
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "All checks pass")
  assert(not text(panel):find("✓ Solved", 1, true))
  notes = {}
  choose(panel, "○ Approve")
  choose(panel, "Approve anyway, without git")
  assert(not table.concat(notes, "\n"):find("Rating", 1, true))
  eq(nil, (vim.uv.fs_stat(profile.file())))
  config.setup({ agent = false })
end)

-- Levels ------------------------------------------------------------------------------

local level = require("newcode.level")

test("level: the rule goes up, down, or stays", function()
  eq(
    { 1, 1, 0, 0, -1, -1 },
    { level.move(1), level.move(0.8), level.move(0.79), level.move(0.41), level.move(0.4), level.move(0) }
  )
end)
test("level: it moves with the last 4 results of one skill, and stays between 1 and 5", function()
  local function of(scores, start)
    local results = {}
    for _, score in ipairs(scores) do
      results[#results + 1] = { skill = "other", score = 0 }
      results[#results + 1] = { skill = "code/lua", score = score }
    end
    return level.of(results, "code/lua", start)
  end
  eq({ 2, 2, 3, 1 }, { of({}), of({ 1, 1, 1 }), of({ 1, 1, 1, 0.9 }), of({ 0, 0, 1, 0 }) })
  -- The four results that moved it do not count again.
  eq({ 3, 3, 4 }, { of({ 1, 1, 1, 1, 1 }), of({ 1, 1, 1, 1, 1, 1, 1 }), of({ 1, 1, 1, 1, 1, 1, 1, 1 }) })
  -- Without a move, the oldest one leaves and the next one enters.
  eq({ 2, 3 }, { of({ 0, 1, 1, 1 }), of({ 0, 1, 1, 1, 1 }) })
  eq({ 1, 5 }, { of({ 0, 0, 0, 0, 0, 0, 0, 0 }, 1), of({ 1, 1, 1, 1, 1, 1, 1, 1 }, 5) })
end)
test("level: an exercise has the right size for its level", function()
  local function fit(exercise, yours)
    exercise.name = "X"
    return table.concat(level.fit(exercise, yours), "; ")
  end
  -- Three lines to think about: the ones that only close a block do not count.
  eq("", fit({ level = 1, solution = { "  if a then", "    return 1", "  end", "  return 0", "}", "  )," } }, 1))
  eq("", fit({ solution = { "a", "b", "c", "d", "e", "f", "g" } }, 1)) -- an old story, without levels
  has(fit({ level = 1, solution = { "a", "b", "c", "d" } }, 1), "X has 4 lines. At level 1 the limit is 3")
  has(fit({ level = 4, solution = { "a" } }, 2), "X is level 4, and the developer is at level 2")
  eq("", fit({ level = 3, ask = ("word "):rep(90), ideas = 5 }, 2))
  has(
    fit({ level = 1, ask = ("word "):rep(21), ideas = 2 }, 1),
    "X has 21 words. At level 1 the limit is 20; X has 2 ideas"
  )
end)
test("level: what you say at the start moves the rating too, and can be corrected", function()
  fresh_profile()
  profile.put({ key = "a", skill = "code/lua", level = 1, score = 1 })
  local saved = assert(profile.know("code/lua", 1))
  local _, changes = rating.replay(saved.results, saved.known)
  eq({ 816, 16 }, { round(changes.a.rating), round(changes.a.change) })
  saved = assert(profile.know("code/lua", 3))
  _, changes = rating.replay(saved.results, saved.known)
  eq(1203, round(changes.a.rating))
end)
test("level: at level 1 the frame comes first and is free", function()
  fresh_profile()
  local dir = demo()
  local story, path = load(dir)
  local turn = story.chapters[1].steps[4].your_turn
  turn.level, turn.syntax = 1, { { code = "??", means = "the right side, when the left one is null" } }
  story.chapters[1].steps[5].question.kind, story.chapters[1].steps[5].question.level = "business", 3
  write(path, vim.json.encode(story))
  local panel, code = session(dir)
  press("]n]n]n]n")
  has(text(panel), "Your turn · level 1")
  has(text(panel), "??              the right side, when the left one is null")
  has(text(panel), "puts the frame in your file, with 3 gaps to fill. Free at this level")
  press("<Space>vh")
  press("<Esc>")
  has(text(code), "_2_")
  has(text(panel), "shows hint 1 of 2")
  local before = text(code)
  press("<Space>vh")
  has(text(panel), "Hint 1:")
  eq({ before, "gaps" }, { text(code), saved_record(dir).turns.decide.help }) -- a hint never touches the code
  write_turn(code, solution)
  wait_for(panel, "✓ Solved")
  eq({ 1, 0.9 }, { profile.load().results[1].level, profile.load().results[1].score })
  press("]n")
  has(text(panel), "Question · business · level 3")
  fake_claude(judged({ "ten", "own-map" }, "Good."))
  press("<Space>vr")
  type_and_send("an answer")
  wait_for(panel, "Good.")
  has(text(panel), "Business · " .. vim.fs.basename(dir))
  eq("business/" .. dir, profile.load().results[2].skill)
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("level: approve says when a level moves", function()
  fresh_profile()
  for i = 1, 3 do
    profile.put({ key = "old" .. i, skill = "code/typescript", level = 2, score = 1 })
  end
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "✓ Solved")
  choose(panel, "○ Approve")
  notes = {}
  choose(panel, "Approve anyway, without git")
  has(table.concat(notes, "\n"), "Next story: Code · TypeScript goes up to level 3")
end)
test("level: the AI sees levels, asks once, and cannot give you the wrong size", function()
  fresh_profile()
  local dir = demo()
  local _, out = cli("rules", dir)
  has(out, "Technical                      2")
  has(out, "another language: ask")
  profile.put({ key = "secret key", skill = "code/lua", level = 2, score = 0.7 })
  _, out = cli("rules", dir)
  has(out, "a guess: ask the developer")
  assert(not out:find("secret", 1, true) and not out:find("0.7", 1, true))
  eq({ 0, "Code · Lua is at level 1 now.\n" }, { cli("know", "Lua", "new") })
  _, out = cli("rules", dir)
  has(out, "Code · Lua                     1\n")
  eq({ 2, 2 }, { (cli("know", "lua", "expert")), (cli("know", "lua; rm", "new")) })

  local story, path = load(dir)
  local code
  code, out = cli("check", path)
  eq(0, code)
  assert(not out:find("Advice", 1, true), out)
  story.final_question.level, story.final_question.kind = 5, nil
  story.chapters[1].steps[5].question.level = nil
  story.chapters[1].steps[4].your_turn.level = 1
  write(path, vim.json.encode(story))
  code, out = cli("check", path)
  eq(1, code)
  has(out, "The final question is level 5, and the developer is at level 2")
  has(out, "Advice: no question is about the business")
  has(out, 'Advice: The question of "Check before the password" has no level.')
  has(out, 'The turn of "Decide who is blocked" has 4 lines. At level 1 the limit is 3')
end)

test("explain: the plan is for easy exercises, and for old ones without a level", function()
  eq({ true, true, false, false }, vim.tbl_map(level.shows_plan, { 1, 2, 3, 5 }))
  eq(true, level.shows_plan(nil))
end)
test("explain: you see the values, the examples and the plan before you write", function()
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n")
  local shown, last = text(panel), 0
  local order = { "asks this function before", "You have", "Map: for", "Examples", "The plan, in words", "Checks" }
  for _, part in ipairs(order) do
    local at_part = shown:find(part, last + 1, true)
    assert(at_part, part .. " is missing or in the wrong place:\n" .. shown)
    last = at_part
  end
  has(shown, "5 failures in the last minute  →  true")
  vim.cmd("Newcode")
  -- A harder exercise never shows it, also when the story has one.
  local story, path = load(dir)
  story.chapters[1].steps[4].your_turn.level = 3
  write(path, vim.json.encode(story))
  panel = session(dir)
  press("]n]n]n]n")
  has(text(panel), "Examples")
  assert(not text(panel):find("The plan, in words", 1, true))
  vim.cmd("Newcode")
end)
test("explain: the AI must explain a new exercise, but an old story still opens", function()
  local function unclear(turn)
    turn.solution = { "  return a" }
    return table.concat(level.unclear(turn), "; ")
  end
  local given, examples =
    { { name = "a", means = "b" } }, { { input = "1", result = "2" }, { input = "2", result = "3" } }
  eq("", unclear({ level = 1, given = given, examples = examples, pseudo = { "give back a" } }))
  eq("", unclear({ level = 3, given = given, examples = examples }))
  has(unclear({ level = 1 }), "no `given`")
  has(unclear({ level = 1, examples = { examples[1] } }), "2 `examples` or more")
  has(unclear({ level = 2, given = given, examples = examples }), "needs `pseudo`")
  has(unclear({ level = 3, given = given, examples = examples, pseudo = { "x" } }), "helps too much")
  has(unclear({ level = 1, given = given, examples = examples, pseudo = { "return a" } }), "has code in `pseudo`")
  local story = load(demo())
  local turn = story.chapters[1].steps[4].your_turn
  turn.given, turn.examples, turn.pseudo = nil, nil, nil
  eq({}, story_mod.validate(story))
  turn.given, turn.examples, turn.pseudo = { { name = "a" } }, { { input = 1, result = "" } }, { 1 }
  local errors = table.concat(story_mod.validate(story), "\n")
  has(errors, "your_turn.given[1].means must be a string")
  has(errors, "your_turn.examples[1].input must be a string")
  has(errors, "your_turn.pseudo[1] must be a string")
end)

-- Discovery cards ---------------------------------------------------------------------

local cards = require("newcode.cards")

test("rating: not giving up gives points, also when the first answer had nothing", function()
  local function change(first, best, total)
    return round(rating.change(1000, { level = 2, score = rating.score_question(first, best, total) }, 0))
  end
  eq({ 16, 8, true }, { change(2, 2, 2), change(0, 2, 2), change(1, 2, 2) > change(0, 2, 2) })
end)
test("cards: the next one is the first that is closed, in the order of the story", function()
  local a, b, c = { id = "a", open = true }, { id = "b", open = false }, { id = "c", open = false }
  eq({ "b", "c" }, { cards.next_closed({ a, b, c }).id, cards.next_closed({ a, c, b }).id })
  eq(nil, cards.next_closed({ a, { open = true } }))
  eq(nil, cards.next_closed({}))
end)
test("cards: a closed gold card looks like every other closed card", function()
  eq({ "□", "□", "■", "★" }, {
    cards.symbol({ open = false }),
    cards.symbol({ open = false, gold = true }),
    cards.symbol({ open = true }),
    cards.symbol({ open = true, gold = true }),
  })
  eq(
    { open = 1, total = 3, gold = false },
    cards.summary({ { open = true }, { open = false, gold = true }, { open = false } })
  )
end)
test("cards: the box has straight borders, and code stays in one piece", function()
  local card =
    { label = "Lua", title = "A title", text = ("word "):rep(9) .. "`code with many spaces` ñandú 日本 end" }
  for _, width in ipairs({ 30, 51 }) do
    for _, parts in ipairs(cards.box(card, width)) do
      local line = table.concat(vim.tbl_map(function(part)
        return (part[1]:gsub("`", ""))
      end, parts))
      eq(width, vim.fn.strdisplaywidth(line))
    end
  end
  eq({ "aa", "`b c`", "d" }, cards.wrap("aa `b c` d", 4))
end)
test("cards: a card opens when you solve, says what is next, and goes to the collection", function()
  fresh_profile()
  local dir = demo()
  local panel, code = session(dir)
  has(text(panel), "3 closed cards □, and 1 of them is gold")
  local function line_of(part)
    for _, line in ipairs(vim.split(text(panel), "\n")) do
      if line:find(part, 1, true) then
        return line
      end
    end
  end
  for _, part in ipairs({ "4  Decide who", "5  Check before", "○ Final question" }) do
    has(line_of(part), "□")
  end
  -- Nothing on any page says which closed card is gold, or what is inside.
  for _ = 1, 8 do
    for _, secret in ipairs({ "★", "Slow on purpose", "fixed minute", "Gold card" }) do
      assert(not text(panel):find(secret, 1, true), secret)
    end
    press("]n")
  end
  press("[n[n[n[n")
  has(text(panel), "Step 4 of 6")
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  assert(not text(panel):find("■", 1, true))
  write_turn(code, solution)
  wait_for(panel, "■ Card · TypeScript")
  has(text(panel), "The trick with a fixed minute")
  has(text(panel), "Next  Step 5 has a closed card □")
  has(line_of("4  Decide who"), "■")
  local saved = profile.load().cards
  eq(
    { 1, "The trick with a fixed minute", "code/typescript", 2 },
    { #saved, saved[1].title, saved[1].skill, saved[1].review.right }
  )

  -- An open card stays open and counts once, also after the code breaks again.
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  has(line_of("4  Decide who"), "■")
  write_turn(code, solution)
  wait_for(panel, "■ Card")
  eq(1, #profile.load().cards)
  choose(panel, "○ Approve")
  has(text(panel), "Cards           1 of 3 open, the gold one is closed")
  vim.cmd("Newcode")
end)
test("cards: the card is visible when it opens, also in a small window", function()
  fresh_profile()
  local panel, code = session(demo())
  press("]n]n]n]n")
  vim.o.lines = 24
  write_turn(code, solution)
  wait_for(panel, "■ Card")
  local first, last = unpack(vim.api.nvim_win_call(panel, function()
    return { vim.fn.line("w0"), vim.fn.line("w$") }
  end))
  local shown = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(panel), first - 1, last, false), "\n")
  has(shown, "✓ Solved")
  has(shown, "this trick does not")
  has(shown, "Next  Step 5 has a closed card")
  vim.o.lines = 40
  vim.cmd("Newcode")
end)
test("cards: the AI wrote it, so the card stays closed until you write it", function()
  fresh_profile()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  press("<Space>vh<Space>vh<Space>vh")
  press("<Esc>")
  press("<Space>vh")
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, "All checks pass")
  assert(not text(panel):find("■", 1, true))
  eq(nil, profile.load().cards)
  vim.cmd("Newcode")
end)
test("cards: the gold card gets its moment, once, and half of the ideas is enough", function()
  fresh_profile()
  local dir = demo()
  local story, path = load(dir)
  story.chapters[1].steps[5].question.card.gold, story.final_question.card.gold = true, nil
  write(path, vim.json.encode(story))
  fake_claude(judged({ "ten" }, "Half."))
  local panel = session(dir)
  press("]n]n]n]n]n<Space>vr")
  type_and_send("ten")
  wait_for(panel, "★ Gold card · Technical")
  eq("newcode-card", vim.bo.filetype)
  has(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"), "429 is younger than you think")
  press("<CR>")
  assert(vim.bo.filetype ~= "newcode-card")
  fake_claude(judged({ "ten", "own-map" }, "All."))
  press("<Space>vr")
  type_and_send("ten, each one alone")
  wait_for(panel, "All.")
  assert(vim.bo.filetype ~= "newcode-card", "the moment came twice")
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("cards: an answer that you compare yourself opens its card too", function()
  fresh_profile()
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n]n<Space>vr")
  type_and_send("10")
  assert(not text(panel):find("■", 1, true))
  choose(panel, "10 tries.")
  has(text(panel), "■ Card · Technical")
  eq({ {}, 1 }, { profile.load().results, #profile.load().cards })
  vim.cmd("Newcode")
end)
test("cards: the swap takes the card with you, and without the game there are none", function()
  fresh_profile()
  prepared()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n")
  vim.api.nvim_win_set_cursor(code, { 6, 4 })
  notes = {}
  press("Vj<Space>vx")
  wait_for_note()
  has(text(panel):match("[^\n]*3  Remember each failure[^\n]*"), "□")
  assert(not text(panel):match("[^\n]*4  Decide who is blocked[^\n]*"):find("□", 1, true))
  vim.cmd("Newcode")
  config.setup({ agent = false, game = false })
  panel = session(demo())
  assert(not text(panel):find("□", 1, true))
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("cards: opening a story again counts old answers with the rules of today", function()
  fresh_profile()
  local dir = demo()
  fake_claude(judged({ "ten", "own-map" }, "Good."))
  local panel = session(dir)
  press("]n]n]n]n]n<Space>vr")
  type_and_send("10, each server counts alone")
  wait_for(panel, "Good.")
  vim.cmd("Newcode")
  -- As an older version saved it: a low score, and no card.
  local file = dir .. "/.newcode/login-rate-limit/record.json"
  local old = saved_record(dir)
  old.cards, old.questions[1].first_found = nil, 0
  write(file, vim.json.encode(old))
  fresh_profile()
  profile.put({ key = dir .. "#login-rate-limit#question:check-first", skill = "technical", level = 2, score = 0.5 })
  session(dir)
  eq({ 0.75, 1 }, { profile.load().results[1].score, #profile.load().cards })
  eq(true, saved_record(dir).cards["question:check-first"] ~= nil)
  vim.cmd("Newcode")
  config.setup({ agent = false })
end)
test("cards: the AI must give every exercise a card, and exactly one gold one", function()
  local good = { title = "T", text = "short" }
  local gold = { title = "T", text = ("word "):rep(41), gold = true }
  eq({ {}, "Advice: this story has no cards." }, { cards.problems({ { name = "A" } }) })
  eq(
    {},
    (cards.problems({ { name = "A", card = good }, { name = "B", card = { title = "T", text = "x", gold = true } } }))
  )
  local text_now =
    table.concat(cards.problems({ { name = "A", card = gold }, { name = "B", card = gold }, { name = "C" } }), "\n")
  has(text_now, "The card of A has 41 words. The limit is 40")
  has(text_now, "C has no card")
  has(text_now, "2 cards are gold. It must be exactly one")
  local story = load(demo())
  story.final_question.card.review.answers[3] = nil
  has(table.concat(story_mod.validate(story), "\n"), "final_question.card.review needs 3 answers")
end)

-- Cards that come back, and your progress ---------------------------------------------

local old_card = {
  key = "/other#story#final",
  skill = "technical",
  title = "Old title",
  text = "Old text.",
  review = { ask = "Which one is right?", answers = { "Right one", "Wrong one", "Other one" }, right = 1 },
  at = "2026-01-01T10:00:00Z",
}
local function with_old_card()
  fresh_profile()
  write(profile.file(), vim.json.encode({ version = 1, results = {}, cards = { old_card } }))
end

test("review: a card comes back after 2, 7, 21 and then 60 days, and a wrong answer brings it back in 2", function()
  local card = { key = "k", at = "2026-01-30T10:00:00Z" }
  eq("2026-02-01", cards.due(card))
  local boxes, days, today = {}, {}, cards.due(card)
  for _ = 1, 5 do
    local changes = cards.answer(card, true, today)
    card.box, card.due, today = changes.box, changes.due, changes.due
    boxes[#boxes + 1], days[#days + 1] = changes.box, changes.due
  end
  eq({ 2, 3, 4, 4, 4 }, boxes)
  eq({ "2026-02-08", "2026-03-01", "2026-04-30", "2026-06-29", "2026-08-28" }, days)
  eq({ box = 1, due = "2026-08-30" }, cards.answer(card, false, today))
  eq(
    { 1, 1, 3, 4 },
    { cards.next_box(1, false), cards.next_box(4, false), cards.next_box(2, true), cards.next_box(4, true) }
  )
end)
test("review: only the card that waited longest comes back, and only a complete one", function()
  local function card(key, at, more)
    return vim.tbl_extend("force", old_card, { key = key, at = at }, more or {})
  end
  local list = {
    card("new", "2026-05-09T10:00:00Z"),
    card("older", "2026-05-01T10:00:00Z", { due = "2026-05-05" }),
    card("oldest", "2026-04-01T10:00:00Z", { due = "2026-05-02" }),
    card("broken", "2026-01-01T10:00:00Z", { review = { ask = "?", answers = { "a", "b" }, right = 1 } }),
    card("box", "2026-01-01T10:00:00Z", { box = 9 }),
  }
  eq("oldest", cards.pick(list, "2026-05-10").key)
  eq("new", cards.pick({ list[1], list[4] }, "2026-05-11").key)
  eq(nil, cards.pick({ list[1] }, "2026-05-10"))
  eq(nil, cards.pick(nil, "2026-05-10"))
  -- The answers are mixed: the right one is not always first.
  local first = {}
  for _, key in ipairs({ "a", "b", "c", "d", "e", "f" }) do
    local order = cards.order({ key = key }, "2026-05-10")
    eq({ 1, 2, 3 }, vim.fn.sort(vim.deepcopy(order)))
    eq(order, cards.order({ key = key }, "2026-05-10"))
    first[order[1]] = true
  end
  eq(3, #vim.tbl_keys(first))
end)
test("review: one old card comes back on the global view, and the answer never changes the rating", function()
  with_old_card()
  local dir = demo()
  local panel = session(dir)
  has(text(panel), "A card comes back · Technical")
  has(text(panel), "Which one is right?")
  has(text(panel), "Not now? Nothing changes.")
  assert(not text(panel):find("Old text.", 1, true), "the answer is visible before you answer")
  choose(panel, "Right one")
  has(text(panel), "✓ Right. It comes back in 7 days.")
  eq({}, profile.load().results)
  local saved = profile.load().cards[1]
  eq({ 2, cards.add_days(os.date("%Y-%m-%d"), 7) }, { saved.box, saved.due })
  eq({ old_card.key, true }, { saved_record(dir).review.key, saved_record(dir).review.right })
  -- At most one for each story: opened again, nothing comes back.
  vim.cmd("Newcode")
  panel = session(dir)
  assert(not text(panel):find("A card comes back", 1, true))
  vim.cmd("Newcode")
end)
test("review: a wrong answer opens the card again, and nothing comes back when you read fast", function()
  with_old_card()
  local dir = demo()
  local panel = session(dir)
  choose(panel, "Wrong one")
  has(text(panel), "✗ Not this one. It comes back in 2 days.")
  has(text(panel), "The right answer: Right one")
  has(text(panel), "Old text.")
  eq({ 1, false }, { profile.load().cards[1].box, saved_record(dir).review.right })
  vim.cmd("Newcode")
  -- Fast: you said that this change is not for learning.
  with_old_card()
  config.setup({ agent = false, offer_fast = true })
  panel = session(demo())
  has(text(panel), "Which one is right?")
  choose(panel, "Fast: only read")
  press("[n")
  assert(not text(panel):find("A card comes back", 1, true))
  vim.cmd("Newcode")
  -- Without the game there is nothing to come back.
  config.setup({ agent = false, game = false })
  panel = session(demo())
  assert(not text(panel):find("A card comes back", 1, true))
  vim.cmd("Newcode")
  config.setup({ agent = false })
  eq(nil, profile.load().cards[1].box)
end)
test("progress: your skills, the last results, the cards, and this project", function()
  fresh_profile()
  write(
    profile.file(),
    vim.json.encode({
      version = 1,
      known = { ["code/lua"] = 1 },
      results = {
        { key = "/p#first#turn:a", skill = "code/lua", level = 1, score = 1, at = "2026-03-01T12:00:00Z" },
        {
          key = "/p#first#question:b",
          skill = "technical",
          level = 2,
          score = 0,
          skipped = true,
          at = "2026-03-02T12:00:00Z",
        },
      },
      cards = {
        vim.tbl_extend("force", old_card, { title = "Due card" }),
        vim.tbl_extend(
          "force",
          old_card,
          { key = "/p#first#turn:a", title = "Gold card", gold = true, due = "2099-01-05" }
        ),
      },
    })
  )
  local dir = demo()
  local story = load(dir)
  local turn, question
  for _, step in ipairs(story_mod.steps(story)) do
    turn = step.your_turn and step or turn
    question = step.question and step or question
  end
  write(
    dir .. "/.newcode/login-rate-limit/record.json",
    vim.json.encode({
      version = 1,
      story = story.id,
      revision = story.revision,
      status = "approved",
      mode = "learn",
      steps = {},
      turns = { [turn.id] = { written_by = "ai" } },
      questions = { { from = "ai", step = question.id, answer = "ten", ideas_found = { "ten" } } },
    })
  )
  vim.cmd.cd(dir)
  vim.cmd("edit src/auth/login.ts")
  vim.cmd("Newcode progress")
  eq("newcode-progress", vim.bo.filetype)
  local shown = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  assert(shown:find("Code · Lua%s+816%s+level 1\n"), shown)
  assert(shown:find("Technical%s+996%s+level 2, a guess\n"), shown)
  assert(
    shown:find(
      "03%-02%s+Technical%s+first · question%s+▼ %-4  skipped\n03%-01%s+Code · Lua%s+first · code%s+▲ %+16"
    ),
    shown
  )
  has(shown, "Cards  2, 1 gold. 1 comes back in your next story")
  assert(shown:find("★ Gold card%s+Technical%s+back 01%-05\n■ Due card%s+Technical%s+next story"), shown)
  has(shown, "This project · " .. vim.fs.basename(dir))
  has(shown, "Stories      1: 1 approved")
  has(shown, "Read         1 to learn")
  has(shown, "Your code    1 by the AI")
  local ideas = #question.question.ideas + #story.final_question.ideas
  has(shown, ("Answers      1 of 2 questions, 1 of %d ideas"):format(ideas))
  press("q")
  assert(vim.bo.filetype ~= "newcode-progress")
end)
test("progress: it opens outside a project, and with a damaged profile", function()
  fresh_profile()
  write(profile.file(), "{ damaged")
  local outside = vim.fn.tempname()
  vim.fn.mkdir(outside, "p")
  vim.cmd.cd(outside)
  vim.cmd("enew")
  vim.cmd("Newcode progress")
  local shown = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  has(shown, "your rating is not saved, because this file is damaged")
  assert(not shown:find("This project", 1, true))
  press("q")
  config.setup({ agent = false, game = false })
  vim.cmd("Newcode progress")
  has(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"), "The rating is off: game = false.")
  press("q")
  config.setup({ agent = false })
end)
test("game: a result saved with another kind or level is replaced, and keeps its day", function()
  fresh_profile()
  local key = "/p#s#question:q"
  profile.put({ key = key, skill = "technical", level = 2, score = 1, at = "2026-01-01T00:00:00Z" })
  profile.put({ key = key, skill = "technical", level = 2, score = 0.5, at = "2026-02-01T00:00:00Z" })
  eq({ "technical", 1 }, { profile.load().results[1].skill, profile.load().results[1].score })
  profile.put({ key = key, skill = "business//p", level = 1, score = 1, at = "2026-01-01T00:00:00Z" })
  eq(
    { { key = key, skill = "business//p", level = 1, score = 1, at = "2026-01-01T00:00:00Z" } },
    profile.load().results
  )
end)

-- Learn or fast ----------------------------------------------------------------------

local function ask_mode()
  config.setup({ agent = false, offer_fast = true })
end

test("mode: the first page asks, and learn keeps the exercises", function()
  ask_mode()
  local dir = demo()
  local panel = session(dir)
  eq(
    { panel, "→ Learn: write 1 part and answer 2 questions" },
    { vim.api.nvim_get_current_win(), vim.api.nvim_get_current_line() }
  )
  has(text(panel), "The global view")
  press("<CR>")
  has(text(panel), "Step 1 of 6")
  eq("learn", saved_record(dir).mode)
  has(text(panel), "4  Decide who is blocked  you")
  has(file_text(dir, "src/auth/rate-limit.ts"), "newcode: your turn")
  press("[n")
  assert(not text(panel):find("How do you want to read", 1, true))
  vim.cmd("Newcode")
  panel = session(dir)
  assert(not text(panel):find("How do you want to read", 1, true))
  vim.cmd("Newcode")
  config.setup({})
end)
test("mode: fast finishes the code, hides the exercises, and nothing counts", function()
  fresh_profile()
  ask_mode()
  local dir = demo()
  local panel, code = session(dir)
  choose(panel, "Fast: only read")
  eq(code, vim.api.nvim_get_current_win())
  has(file_text(dir, "src/auth/rate-limit.ts"), "return recent.length >= loginLimit.max")
  assert(not file_text(dir, "src/auth/rate-limit.ts"):find("newcode: your turn", 1, true))
  for _, hidden in ipairs({ "  you", "Final question", "problem" }) do
    assert(not text(panel):find(hidden, 1, true), hidden .. " in:\n" .. text(panel))
  end
  press("]n]n]n")
  has(text(panel), "Step 4 of 6")
  for _, hidden in ipairs({ "Your turn", "Checks", "Help" }) do
    assert(not text(panel):find(hidden, 1, true), hidden)
  end
  notes = {}
  press("V<Space>vx")
  has(notes[1], "you read this story fast")
  assert(not text(panel):find("you write", 1, true) and not text(panel):find("write this code", 1, true))
  press("[n[n[n<Space>vd<Space>vd<Space>vd<Space>vd<Space>vd<Space>vd")
  has(text(panel), "You know this change. Approve it?")
  has(text(panel), "fast, without exercises")
  notes = {}
  choose(panel, "Approve, without git")
  assert(not table.concat(notes, "\n"):find("Rating", 1, true))
  eq({ {}, "fast", "approved" }, { profile.load().results, saved_record(dir).mode, saved_record(dir).status })
  config.setup({})
end)
test("mode: from fast to learn the exercise comes back, but never over your changes", function()
  ask_mode()
  local dir = demo()
  local file = "src/auth/rate-limit.ts"
  local before = file_text(dir, file)
  local panel, code = session(dir)
  choose(panel, "Fast: only read")
  vim.cmd("Newcode")
  panel, code = session(dir)
  has(text(panel), "You read it fast. The AI wrote your part.")
  choose(panel, "Change to learn")
  eq(before, file_text(dir, file))
  has(text(panel), "4  Decide who is blocked  you")
  has(text(panel), "Final question")

  -- Code that does not pass yet waits in the record, and comes back.
  press("]n]n]n")
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  local unfinished = file_text(dir, file)
  vim.cmd("Newcode fast")
  has(file_text(dir, file), "return recent.length >= loginLimit.max")
  eq(no_window, saved_record(dir).turns.decide.draft)
  vim.cmd("Newcode")
  panel, code = session(dir)
  vim.cmd("Newcode learn")
  eq({ unfinished, nil }, { file_text(dir, file), saved_record(dir).turns.decide.draft })

  -- Your code that passes stays, also when you go to fast and back.
  press("]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "All checks pass")
  local mine = file_text(dir, file)
  vim.cmd("Newcode fast")
  eq(mine, file_text(dir, file))
  vim.cmd("Newcode")
  config.setup({})
end)
test("mode: unsaved code stops the change, and a story without exercises does not ask", function()
  ask_mode()
  local dir = demo()
  local panel = session(dir)
  local buf = vim.fn.bufadd(dir .. "/src/auth/rate-limit.ts")
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// mine" })
  notes = {}
  choose(panel, "Fast: only read")
  has(notes[1], "save or undo src/auth/rate-limit.ts first")
  eq(nil, vim.uv.fs_stat(dir .. "/.newcode/login-rate-limit/record.json"))
  vim.cmd("Newcode")
  vim.cmd("silent! bwipeout! " .. buf)

  local story, path = load(dir)
  story.final_question = nil
  for _, step in ipairs(story.chapters[1].steps) do
    step.your_turn, step.question = nil, nil
  end
  write(path, vim.json.encode(story))
  panel = session(dir)
  assert(not text(panel):find("How do you want to read", 1, true))
  vim.cmd("Newcode")
  config.setup({})
end)
test("mode: the list of stories counts a fast story right", function()
  ask_mode()
  local dir = demo()
  local panel = session(dir)
  choose(panel, "Fast: only read")
  press("<Space>vd<Space>vd<Space>vd<Space>vd<Space>vd<Space>vd")
  vim.cmd("Newcode")
  local story = load(dir)
  local saved = assert(record.load(dir .. "/.newcode/login-rate-limit/record.json", story))
  require("newcode.mode").apply(story, saved.mode)
  eq("6 of 6 steps understood", record.status(saved, story_mod.steps(story)))
  config.setup({})
end)
test("approve: early approval says what was not understood, and stages only when asked", function()
  local dir = demo()
  local function staged()
    return vim.system({ "git", "-C", dir, "diff", "--cached", "--name-only" }, { text = true }):wait().stdout
  end
  local panel = session(dir)
  press("]n<Space>vd")
  choose(panel, "Approve")
  has(text(panel), "Approve with 5 steps not understood?")
  has(text(panel), "Main steps      1 of 6 understood")
  has(text(panel), "Final question  not answered")
  has(text(panel), "4  Decide who is blocked: not read")
  notes = {}
  choose(panel, "Approve anyway, without git")
  eq(false, require("newcode.view").is_open())
  has(table.concat(notes, "\n"), "approved, the record is saved")
  eq("", staged())
  local record_now = saved_record(dir)
  eq("approved", record_now.status)
  assert(record_now.approved_at:match("^%d%d%d%d%-%d%d%-%d%dT"))

  panel = session(dir)
  has(text(panel), "Approved on " .. os.date("!%Y"))
  choose(panel, "✓ Approve")
  choose(panel, "Approve anyway, and stage 4 files in git")
  eq("src/auth/login.test.ts\nsrc/auth/login.ts\nsrc/auth/rate-limit.ts\nsrc/config.ts\n", staged())
end)
test("approve: a file that is not saved stops it, and hidden lines are recorded", function()
  local dir = demo()
  write(dir .. "/src/extra.ts", "export const x = 1\n")
  local panel, code = session(dir)
  local buf = vim.api.nvim_win_get_buf(code)
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// not saved" })
  choose(panel, "Approve")
  has(text(panel), "Not explained   1, see :Newcode check")
  notes = {}
  choose(panel, "Approve anyway, without git")
  has(notes[1], "save src/config.ts first")
  eq(true, require("newcode.view").is_open())
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("silent undo")
  end)
  vim.bo[buf].modified = false
  choose(panel, "Approve anyway, without git")
  eq({ "Not in the story: 1 line, src/extra.ts:1" }, saved_record(dir).not_explained)
end)
test("approve: send back with a note, and a new revision opens it again", function()
  local dir = demo()
  local panel = session(dir)
  choose(panel, "Approve")
  notes = {}
  choose(panel, "Send back to the AI")
  type_and_send("Use Redis")
  has(table.concat(notes, "\n"), "/newcode-story update login-rate-limit")
  eq({ "sent_back", "Use Redis" }, { saved_record(dir).status, saved_record(dir).note })
  panel = session(dir)
  has(text(panel), "Sent back. Waiting for a new version")
  vim.cmd("Newcode")
  local story, path = load(dir)
  story.revision = 2
  write(path, vim.json.encode(story))
  panel = session(dir)
  assert(not text(panel):find("Sent back", 1, true))
  vim.cmd("Newcode")
end)

test("skill: check and prove accept the example, and hide .newcode from git", function()
  local dir = demo()
  local path = dir .. "/.newcode/login-rate-limit/story.json"
  local code, out = cli("check", path)
  eq({ 0, "OK: 4 files explained in 6 main steps and 0 details.\n" }, { code, out })
  has(read(dir .. "/.git/info/exclude"), ".newcode/")
  code, out = cli("prove", path)
  eq(0, code)
  has(out, "fails with the stub and passes with the solution")
  has(read(dir .. "/src/auth/rate-limit.ts"), "newcode: your turn")
end)
test("skill: proves the PHP example", function()
  if vim.fn.executable("php") == 0 then
    return io.stdout:write("# no php here, nothing was run\n")
  end
  local dir = php_demo()
  local path = dir .. "/.newcode/ticket-reminders/story.json"
  local code, out = cli("check", path)
  eq({ 0, "OK: 5 files explained in 5 main steps and 0 details.\n" }, { code, out })
  code, out = cli("prove", path)
  has(out, "fails with the stub and passes with the solution")
  eq(0, code)
  _, out = cli("rules", dir)
  has(out, "vendor/bin/phpunit --teamcity {file}   for **/*.php")
end)
test("skill: settings are checked and shown, but never run before they are allowed", function()
  local dir = demo()
  local touched, test_file = dir .. "/touched", dir .. "/src/auth/login.test.ts"
  local code, out = cli("settings", test_file)
  eq(1, code)
  has(out, "There is no .newcode/config.json")
  write(dir .. "/.newcode/config.json", '{"tests":[{"files":"**/*.ts","cmd":"x"}]}')
  code, out = cli("settings", test_file)
  eq(1, code)
  has(out, "cmd must be a list")
  write(
    dir .. "/.newcode/config.json",
    vim.json.encode({ tests = { { files = "**/*.ts", cmd = { "touch", touched, "{path}" }, env = { A = "b c" } } } })
  )
  code, out = cli("settings", test_file)
  eq(0, code)
  has(out, "Nothing was run")
  has(out, "A='b c' touch " .. touched .. " src/auth/login.test.ts")
  has(out, "The developer must allow these settings")
  code, out = cli("prove", dir .. "/.newcode/login-rate-limit/story.json")
  has(out, "did not allow .newcode/config.json yet")
  has(out, "so no test runs")
  eq(1, code)
  eq(nil, vim.uv.fs_stat(touched))
  _, out = cli("rules", dir)
  has(out, "project file:    not allowed yet")
  _, out = cli("setup", dir)
  has(out, "Write the settings of newcode.nvim for this project")
end)
test("skill: read shows the tests of a report", function()
  local file = vim.fn.tempname()
  write(file, '<testcase name="test_a"/><testcase name="test_b"><failure message="no"/></testcase>')
  local code, out = cli("read", "junit", file)
  eq({ 0, "pass         test_a\nfail         test_b   (no)\n" }, { code, out })
  eq(1, (cli("read", "tap", file)))
  eq(2, (cli("read", "xml", file)))
end)
test("check: the name of a group before the name of a test is fine", function()
  eq({ true, true, false }, {
    check.names_test('describe "Cart" do it "adds items"', "Cart adds items"),
    check.names_test("def test_a():", "test_a"),
    check.names_test('it "adds items"', "Cart removes items"),
  })
end)
test("skill: prove finds a wrong solution and a useless test, and restores the file", function()
  local dir = demo()
  local story, path = load(dir)
  local turn = story.chapters[1].steps[4].your_turn
  turn.solution = no_window
  turn.gaps = {}
  local test_file = dir .. "/src/auth/login.test.ts"
  write(test_file, read(test_file) .. '\ntest("always fine", () => {})\n')
  table.insert(turn.checks.tests, "always fine")
  write(path, vim.json.encode(story))
  local before = read(dir .. "/src/auth/rate-limit.ts")
  local code, out = cli("prove", path)
  eq(1, code)
  has(out, "5 old failures: allowed: it fails with the solution of the story")
  has(out, "always fine: it passes without any code")
  eq(before, read(dir .. "/src/auth/rate-limit.ts"))
end)
test("skill: prove never touches code that the developer wrote", function()
  local dir = demo()
  local _, path = load(dir)
  local file = dir .. "/src/auth/rate-limit.ts"
  write(file, (read(file):gsub('  throw new Error%("newcode: your turn"%)', "  return false // mine")))
  local before = read(file)
  local code, out = cli("prove", path)
  eq(1, code)
  has(out, "nothing was run")
  eq(before, read(file))
end)
test("skill: rules show the options of the developer", function()
  local dir = demo()
  local _, out = cli("rules", dir)
  has(out, "defaults, the plugin did not run yet")
  write(
    state_home .. "/nvim/newcode/options.json",
    vim.json.encode({ your_turn = { max_lines = 3, never = { "docs/**" } } })
  )
  _, out = cli("rules", dir)
  has(out, "from the developer's Neovim")
  has(out, "turn limits:     3 lines, 60 words")
  has(out, "never a turn:    docs/**")
  local code, text_now = cli("check", dir .. "/.newcode/login-rate-limit/story.json")
  eq(1, code)
  has(text_now, "your turn is too long: 4 lines")
end)
test("check: the stub must be alone between from and to", function()
  local dir = demo()
  local story = load(dir)
  local path = dir .. "/src/auth/rate-limit.ts"
  write(path, (read(path):gsub("  throw", "  // note\n  throw")))
  eq(
    { 'Step "Decide who is blocked": from and to must be the lines just before and after the stub' },
    problems(dir, story)
  )
end)
test("runner: skipped, missing, nested and repeated tests", function()
  local out = require("newcode.runner").parse(table.concat({
    "ok 1 - plain",
    "ok 2 - skipped # SKIP",
    "    ok 1 - nested",
    "not ok 3 - twice",
    "ok 4 - twice",
    "ok 5 - src/a.test.ts > group > vitest name # time=0.60ms",
    "not ok 6 - with \\# hash",
    "  ---",
    "  expected: 1",
    "  actual: 2",
  }, "\n"))
  local function state(name)
    return out[name] and out[name].state
  end
  eq(
    { "pass", "missing", "pass", "fail", "pass", "fail" },
    { state("plain"), state("skipped"), state("nested"), state("twice"), state("vitest name"), state("with # hash") }
  )
  eq(nil, state("never written"))
  eq("2", out["with # hash"].actual)
end)
test("runner: TeamCity output of PHPUnit", function()
  local out = require("newcode.runner").parse_teamcity(table.concat({
    "PHPUnit 11.5.0 by Sebastian Bergmann and contributors.",
    "##teamcity[testCount count='6' flowId='7']",
    "##teamcity[testStarted name='testGood' locationHint='php_qn:///a.php::\\A::testGood' flowId='7']",
    "##teamcity[testFinished name='testGood' duration='2' flowId='7']",
    "##teamcity[testStarted name='testBad' flowId='7']",
    "##teamcity[testFailed name='testBad' message='It|'s wrong || |[x|]|nsecond line' details='a.php:3|n' duration='1' type='comparisonFailure' actual='|'b|'' expected='|'a|'' flowId='7']",
    "##teamcity[testFinished name='testBad' duration='2' flowId='7']",
    "##teamcity[testStarted name='testArray' flowId='7']",
    "##teamcity[testFailed name='testArray' message='Failed asserting that two arrays are equal.|nmore' details='' duration='1' type='comparisonFailure' actual='Array (|n    0 => 1|n)' expected='Array (|n    0 => 2|n)' flowId='7']",
    "##teamcity[testFinished name='testArray' duration='2' flowId='7']",
    "##teamcity[testStarted name='testSkipped' flowId='7']",
    "##teamcity[testIgnored name='testSkipped' message='later' duration='1' flowId='7']",
    "##teamcity[testFinished name='testSkipped' duration='2' flowId='7']",
    "##teamcity[testStarted name='testSets with data set #0' flowId='7']",
    "##teamcity[testFinished name='testSets with data set #0' duration='0' flowId='7']",
    "##teamcity[testStarted name='testSets with data set \"two\"' flowId='7']",
    "##teamcity[testFailed name='testSets with data set \"two\"' message='no' details='' duration='1' flowId='7']",
    "##teamcity[testFinished name='testSets with data set \"two\"' duration='0' flowId='7']",
    "##teamcity[testStarted name='testDies' flowId='7']",
    "PHP Fatal error: Allowed memory size exhausted",
  }, "\n\n"))
  eq({ state = "pass" }, out.testGood)
  eq({ state = "fail", message = "It's wrong | [x]", expected = "'a'", actual = "'b'" }, out.testBad)
  eq({ state = "fail", message = "Failed asserting that two arrays are equal." }, out.testArray)
  eq({ "missing", "fail", "missing" }, { out.testSkipped.state, out.testSets.state, out.testDies.state })
  eq(nil, out.testNeverWritten)
end)
test("runner: JUnit XML, with everything that can confuse a reader", function()
  local out = require("newcode.runner").read(
    "junit",
    [==[<?xml version="1.0"?><!-- <testcase name="comment"/> -->
<testsuites><testsuite name="s" tests="9">
<testcase classname="tests.A" name="test_good" time="0.1" />
<testcase name='single &amp; "quotes" &#60;&#x3E;' classname='x'></testcase>
<testcase name="test_bad"><failure message="a &gt; b > c&#10;second line" type="E">text with <b>tags</b> &lt;testcase name="fake"/&gt;</failure></testcase>
<testcase name="test_error"><error type="ValueError"/></testcase>
<testcase name="test_skip"><skipped message="later"/></testcase>
<testcase name="test_notrun" status="notrun" />
<testcase name="test_many[1]"/><testcase name="test_many[2]"><failure message="no"/></testcase>
<testcase name="test_out"><system-out><![CDATA[ <testcase name="cdata"/><failure message="x"/> ]]></system-out></testcase>
<testcase name="cut in the mid]==]
  )
  local function state(name)
    return (out[name] or {}).state
  end
  eq({ "pass", "pass", "fail", "fail", "missing", "missing", "fail", "pass" }, {
    state("test_good"),
    state('single & "quotes" <>'),
    state("test_bad"),
    state("test_error"),
    state("test_skip"),
    state("test_notrun"),
    state("test_many"),
    state("test_many[1]"),
  })
  eq({ "a > b > c", "ValueError" }, { out.test_bad.message, out.test_error.message })
  for _, name in ipairs({ "comment", "cdata", "fake" }) do
    eq(nil, out[name])
  end
end)
test("runner: a report in a file, never an old one", function()
  local dir = vim.fn.tempname()
  write(dir .. "/app/Makefile", "")
  write(dir .. "/app/tests/a_test.x", "")
  local function run(cmd, rule)
    local done
    rule = vim.tbl_extend(
      "force",
      { files = "**/*.x", needs = { "nope", "Makefile" }, cmd = cmd, format = "junit" },
      rule or {}
    )
    require("newcode.runner").run(
      { root = dir, file = "app/tests/a_test.x", rules = { rule }, timeout = 5000, names = { "t" } },
      function(res)
        done = res
      end
    )
    vim.wait(5000, function()
      return done
    end, 10)
    return done
  end
  local xml = '<testsuite><testcase name="t"/></testsuite>'
  eq(
    "pass",
    run({ "sh", "-c", 'pwd > cwd; printf \'%s\' "$X" > "$0"', "{report_path}" }, { env = { X = xml } }).results.t.state
  )
  has(read(dir .. "/app/cwd"), "/app")
  eq(nil, vim.uv.fs_stat(dir .. "/.newcode/tmp/report.xml"))
  eq("pass", run({ "echo", xml }).results.t.state)
  write(dir .. "/app/out/TEST-1.xml", xml)
  vim.uv.fs_utime(dir .. "/app/out/TEST-1.xml", 1000, 1000)
  has(run({ "echo", "BUILD FAILED" }, { report = "out/*.xml" }).error, "No check could run. BUILD FAILED")
  eq(
    "pass",
    run({ "sh", "-c", "printf '%s' '" .. xml .. "' > out/TEST-2.xml" }, { report = "out/*.xml" }).results.t.state
  )
end)
test("runner: pytest is found in the environment of the project", function()
  local dir = vim.fn.tempname()
  write(dir .. "/tests/test_a.py", "")
  local command = require("newcode.runner").command
  eq(nil, (command(config.options.tests, dir, "tests/test_a.py")))
  write(dir .. "/pyproject.toml", "")
  eq("python3", command(config.options.tests, dir, "tests/test_a.py")[1])
  write(dir .. "/.venv/bin/python", "")
  local cmd, _, rule = command(config.options.tests, dir, "tests/test_a.py")
  eq({ ".venv/bin/python", "junit" }, { cmd[1], rule.format })
  has(table.concat(cmd, " "), "--junitxml=" .. dir .. "/.newcode/tmp/report.xml " .. dir .. "/tests/test_a.py")
end)

-- Settings of a project --------------------------------------------------------------

local project = require("newcode.project")
local trust_home = vim.fn.tempname()
vim.env.XDG_STATE_HOME = trust_home -- no test writes in your real state
local asked, answer = {}, 2
vim.fn.confirm = function(message)
  asked[#asked + 1] = message
  return answer
end
local function settings(dir, data)
  write(dir .. "/.newcode/config.json", type(data) == "string" and data or vim.json.encode(data))
end

test("project: wrong settings are explained, and only some keys exist", function()
  local function errors(data)
    return table.concat(project.validate(data), "\n")
  end
  eq(
    "",
    errors({
      tests = {
        {
          files = "**/*.rb",
          cmd = { "rspec" },
          format = "junit",
          env = { A_B = "1" },
          needs = { "Gemfile" },
          report = "out/*.xml",
        },
      },
      test_timeout = 60000,
      always_main = { "db/**" },
      your_turn = { max_lines = 5, decide = "me" },
    })
  )
  has(errors({ agent = { cmd = "evil" } }), "agent is not a project setting")
  has(errors({ record = "git" }), "record is not a project setting")
  has(errors({ tests = { { files = "*.rb", cmd = "rspec; rm x" } } }), "cmd must be a list")
  has(errors({ tests = { { files = "*.rb" } } }), "cmd and files are required")
  has(errors({ tests = { { files = "*.rb", cmd = { "x" }, format = "xml" } } }), 'format must be "tap"')
  has(errors({ tests = { { files = "*.rb", cmd = { "x" }, report = "../../x" } } }), "a path inside the project")
  has(errors({ your_turn = { always = "x" } }), "your_turn.always must be")
  has(errors({ "x" }), "must be a JSON object")
end)
test("project: nothing is used before you allow it, and a change asks again", function()
  local dir = demo()
  local touched = dir .. "/touched"
  settings(dir, { tests = { { files = "**/*.ts", cmd = { "touch", touched } } }, always_main = { "src/config.ts" } })
  asked, answer, notes = {}, 2, {}
  local panel, code = session(dir)
  eq(1, #asked)
  has(asked[1], "touch " .. touched)
  has(asked[1], 'always_main: ["src/config.ts"]')
  has(table.concat(notes, "\n"), "the project settings are not allowed, so no test runs")
  eq({}, config.options.tests)
  vim.cmd("Newcode")

  answer = 1
  session(dir)
  eq({ 2, "touch" }, { #asked, config.options.tests[1].cmd[1] })
  -- Protected paths are added to yours, never removed.
  eq({ "**/migrations/**", "**/auth/**", "src/config.ts" }, config.options.always_main)
  vim.cmd("Newcode")
  eq(config.user, config.options)
  session(dir)
  eq(2, #asked) -- the same file does not ask again
  vim.cmd("Newcode")

  answer = 2
  settings(dir, { tests = { { files = "**/*.ts", cmd = { "touch", touched .. "2" } } } })
  panel, code = session(dir)
  eq(3, #asked)
  eq({}, config.options.tests)
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "You did not allow the settings of this project yet, so no test runs.")
  eq({ nil, nil }, { (vim.uv.fs_stat(touched)), (vim.uv.fs_stat(touched .. "2")) })
  assert(not text(panel):find("config.json", 1, true), "the settings are in the story")
  answer = 1
  choose(panel, "See the commands of this project and allow them")
  eq({ 4, touched .. "2" }, { #asked, config.options.tests[1].cmd[2] })
  has(text(panel), "○ 5 old failures: allowed")
  vim.cmd("Newcode")
end)
test("project: allowed settings run the checks, and :Newcode approve asks again", function()
  config.setup({ tests = {} })
  local dir = demo()
  settings(dir, {
    tests = {
      {
        files = "**/*.test.ts",
        cmd = { "node", "--test", "--test-reporter=junit", "--test-reporter-destination={report}", "{path}" },
        format = "junit",
      },
    },
  })
  asked, answer = {}, 2
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "You did not allow the settings of this project yet")
  answer = 1
  vim.cmd("Newcode approve")
  eq(2, #asked)
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, "All checks pass")
  write_turn(code, no_window)
  wait_for(panel, "✗ 5 old failures: allowed")
  vim.cmd("Newcode")
  config.setup({})
end)
test("project: broken settings never stop the story", function()
  local dir = demo()
  settings(dir, "{ broken")
  notes, asked = {}, {}
  session(dir)
  has(table.concat(notes, "\n"), "config.json is not used")
  eq(0, #asked)
  vim.cmd("Newcode")
end)
test("project: the prompt knows the project, and can be copied", function()
  local dir = demo()
  write(dir .. "/Gemfile", "")
  vim.cmd.cd(dir)
  vim.cmd("edit src/config.ts")
  vim.cmd("Newcode setup")
  local prompt = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  has(prompt, "Project: " .. dir)
  has(prompt, "package.json, Gemfile")
  has(prompt, here .. "/skills/newcode-story/scripts/story.lua settings <test file>")
  assert(not prompt:find("@%u+@"), "a value is missing")
  press("y")
  eq(prompt, vim.fn.getreg('"'))
  eq("config.ts", vim.fs.basename(vim.api.nvim_buf_get_name(0)))
end)

test("runner: finds the application in a subfolder, and fills {path}", function()
  local dir = vim.fn.tempname()
  write(dir .. "/backend/vendor/bin/phpunit", "")
  write(dir .. "/backend/tests/A/BTest.php", "")
  local command = require("newcode.runner").command
  local cmd, at_dir, rule = command(config.options.tests, dir, "backend/tests/A/BTest.php")
  eq(
    { { "vendor/bin/phpunit", "--teamcity", dir .. "/backend/tests/A/BTest.php" }, dir .. "/backend", "teamcity" },
    { cmd, at_dir, rule.format }
  )
  local docker = { { files = "**/*.php", needs = "vendor/bin/phpunit", cmd = { "docker", "exec", "app", "{path}" } } }
  eq({ "docker", "exec", "app", "tests/A/BTest.php" }, (command(docker, dir, "backend/tests/A/BTest.php")))
  eq(nil, (command(config.options.tests, dir, "tests/OtherTest.php")))
end)

-- The PHP example -----------------------------------------------------------------

test("php: the story explains every change", function()
  local dir = php_demo()
  local story, errors = story_mod.load(dir .. "/.newcode/ticket-reminders/story.json")
  assert(story, vim.inspect(errors))
  eq({}, problems(dir, story))
end)
test("php: a wrong rule fails, the right one passes, and gaps keep the class whole", function()
  if vim.fn.executable("php") == 0 then
    return io.stdout:write("# no php here, nothing was run\n")
  end
  local dir = php_demo()
  vim.cmd.cd(dir)
  vim.cmd("edit src/Ticket.php")
  vim.cmd("Newcode")
  local panel, code = unpack(vim.api.nvim_tabpage_list_wins(0))
  press("]n]n]n")
  eq("ReminderPolicy.php:11", at(code))
  local function save_body(body)
    local buf = vim.api.nvim_win_get_buf(code)
    local place = {
      from = "    public function needsReminder(Ticket $ticket, \\DateTimeImmutable $now): bool\n    {",
      to = "    }",
    }
    local _, last, inner = anchor.resolve(vim.api.nvim_buf_get_lines(buf, 0, -1, false), place)
    vim.api.nvim_buf_set_lines(buf, inner, last - 1, false, body)
    vim.api.nvim_win_call(code, function()
      vim.cmd("silent write")
    end)
  end
  -- The likely mistake: forget the last reminder, so a mail goes out every day.
  save_body({ "        return $ticket->isOpen && $ticket->updatedAt <= $now->modify('-3 days');" })
  wait_for(panel, "✗ testDoesNotRemindAgainTheNextDay")
  has(text(panel), "Failed asserting that true is false.")
  has(text(panel), "✓ testRemindsAfterThreeDays")
  press("<Space>vh<Space>vh<Space>vh")
  press("<Esc>")
  has(text(code), "    {\n        $limit = $now->modify('-' . _1_ . ' days');")
  has(text(code), "$lastContact _3_;\n    }\n}")
  press("<Space>vh")
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, "All checks pass")
  vim.cmd("Newcode")
end)
test("php: when PHPUnit cannot start, you see why, and it is not your failed run", function()
  local dir = demo("php")
  local tool = dir .. "/vendor/bin/phpunit"
  write(
    tool,
    '#!/bin/sh\necho \'PHPUnit requires the "dom", "mbstring" extensions, but the "mbstring" extension is not available.\'\nexit 1\n'
  )
  vim.uv.fs_chmod(tool, 493)
  vim.cmd.cd(dir)
  vim.cmd("edit src/Ticket.php")
  vim.cmd("Newcode")
  local panel, code = unpack(vim.api.nvim_tabpage_list_wins(0))
  press("]n]n]n")
  vim.api.nvim_win_call(code, function()
    vim.cmd("silent write")
  end)
  wait_for(panel, 'No check could run. PHPUnit requires the "dom", "mbstring" extensions')
  assert(not text(panel):find("did not run", 1, true))
  has(text(panel), "○ 3  Decide who gets a mail")
  notes = {}
  press("<Space>vd")
  vim.wait(3000, function()
    return #notes > 0
  end, 20)
  has(notes[1], "step not marked. No check could run.")
  local saved = vim.json.decode(read(dir .. "/.newcode/ticket-reminders/record.json"))
  eq({ nil, {} }, { saved.steps.decide, saved.turns })
  vim.cmd("Newcode")
end)
test("turn: code that does not load shows the error, and an old pass is not valid", function()
  local dir = demo()
  local panel, code = session(dir)
  press("]n]n]n]n")
  write_turn(code, solution)
  wait_for(panel, "All checks pass")
  write_turn(code, { "  return ((" })
  wait_for(panel, "No check could run.")
  has(text(panel), "SyntaxError")
  eq({ nil, 0 }, { saved_record(dir).turns.decide.passed, saved_record(dir).turns.decide.failed_runs })
  has(text(panel), "○ 4  Decide who is blocked")
  vim.cmd("Newcode")
end)
test("check: a check without its test is reported", function()
  local dir = demo()
  local story = load(dir)
  table.insert(story.chapters[1].steps[4].your_turn.checks.tests, "ghost")
  eq({ 'Step "Decide who is blocked": test not found: ghost' }, problems(dir, story))
end)
test("view: the last step can be marked, also when the key is pressed twice", function()
  local dir = demo()
  local panel = session(dir)
  press("]n]n]n]n]n]n")
  notes = {}
  press("<Space>vd")
  eq("understood", saved_record(dir).steps["prove-it"].state)
  has(text(panel), "Step 1 of 6") -- goes to the first open step
  has(table.concat(notes, "\n"), "step 1 is still open")
  press("<Space>vd<Space>vd<Space>vd<Space>vs<Space>vd")
  has(text(panel), "Step 6 of 6") -- every step before it is done
  press("<Space>vd<Space>vd")
  has(text(panel), "▶ ○ Answers")
  eq("understood", saved_record(dir).steps["prove-it"].state)
  press("[n[n<Space>vu")
  eq("todo", saved_record(dir).steps["prove-it"].state)
  vim.cmd("Newcode")
end)
test("view: enter in the panel opens a step, a place and details", function()
  local dir = demo()
  local story, path = load(dir)
  story.chapters[1].details = { { summary = "A note", code = { { file = "src/note.txt" } } } }
  write(dir .. "/src/note.txt", "note\n")
  write(path, vim.json.encode(story))
  local panel, code = session(dir)
  vim.api.nvim_set_current_win(panel)
  vim.fn.search("Check before the password")
  press("<CR>")
  eq("login.ts:8", at(code))
  vim.fn.search("login.ts:15")
  press("<CR>")
  eq({ "login.ts:15", code }, { at(code), vim.api.nvim_get_current_win() })
  vim.api.nvim_set_current_win(panel)
  vim.fn.search("1 detail")
  press("za")
  vim.fn.search("A note")
  press("<CR>")
  eq("note.txt:1", at(code))
  vim.api.nvim_set_current_win(panel)
  press("q")
  eq(1, #vim.api.nvim_list_tabpages())
end)
test("view: marks leave the buffer and old keys come back on close", function()
  vim.keymap.set("n", "]n", "<Nop>", { desc = "mine" })
  local _, code = session(demo())
  press("]n]n]n]n]n") -- back in login.ts, which was open before the story
  local buf = vim.api.nvim_win_get_buf(code)
  local ns = vim.api.nvim_get_namespaces().newcode
  assert(#vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}) > 0)
  vim.cmd("Newcode")
  eq({}, vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
  eq("mine", vim.fn.maparg("]n", "n", false, true).desc)
  eq("", vim.fn.maparg("[n", "n"))
  vim.keymap.del("n", "]n")
end)
test("view: files opened only for the story are cleaned up, changed ones stay", function()
  local _, code = session(demo())
  press("]n]n]n")
  local config_buf, limit_buf = vim.fn.bufnr("src/config.ts"), vim.fn.bufnr("src/auth/rate-limit.ts")
  vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(code), 0, 0, false, { "// edited" })
  vim.cmd("Newcode")
  eq(false, vim.api.nvim_buf_is_loaded(config_buf))
  eq(true, vim.bo[limit_buf].modified)
  has(vim.api.nvim_buf_get_name(0), "login.ts")
  vim.api.nvim_buf_delete(limit_buf, { force = true })
end)
test("view: closing a window ends the session", function()
  local panel = session(demo())
  vim.api.nvim_win_close(panel, true)
  vim.wait(200, function()
    return not require("newcode.view").is_open()
  end)
  eq(false, require("newcode.view").is_open())
end)
test("view: deleted files and deleted lines can be read", function()
  local dir = demo()
  local story, path = load(dir)
  os.remove(dir .. "/src/http.ts")
  local login, line = dir .. "/src/auth/login.ts", 'import type { LoginRequest } from "./types.ts"'
  write(login, (read(login):gsub(vim.pesc(line) .. "\n", "")))
  table.insert(story.chapters[1].steps[1].code, { file = "src/http.ts", side = "old" })
  table.insert(story.chapters[1].steps[2].code, 1, { file = "src/auth/login.ts", side = "old", from = line })
  write(path, vim.json.encode(story))
  local panel, code = session(dir)
  assert(not text(panel):find("Problems", 1, true), text(panel))
  press("]n")
  has(text(code), "class HttpError")
  press("]n")
  eq("login.ts:3", at(code))
  vim.cmd("Newcode")
end)
test("view: deleted lines at the top of a file are visible", function()
  local dir = demo()
  local story, path = load(dir)
  local file, line = dir .. "/src/auth/session.ts", 'import type { User } from "./types.ts"'
  write(file, (read(file):gsub(vim.pesc(line) .. "\n", "")))
  table.insert(story.chapters[1].steps[1].code, { file = "src/auth/session.ts", side = "old", from = line })
  write(path, vim.json.encode(story))
  local _, code = session(dir)
  press("]n")
  eq("session.ts:1", at(code))
  eq(1, vim.api.nvim_win_call(code, vim.fn.winsaveview).topfill)
  vim.cmd("Newcode")
end)
test("view: saving a file checks the story again", function()
  local dir = demo()
  local panel, code = session(dir)
  vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(code), 0, 0, false, { "// surprise" })
  vim.cmd("silent write")
  has(text(panel), "Not in the story: 1 line, src/config.ts:1")
  vim.cmd("Newcode check")
  eq(1, #vim.fn.getqflist())
  vim.cmd("Newcode")
end)
-- Links and changes -------------------------------------------------------------

---Where a text goes, in a step with one file. Without `to`, the step has the whole file.
local function link(lines, text, entry)
  entry = entry or { file = "src/a.lua" }
  return require("newcode.links").find({ code = { entry } }, text, function()
    return lines
  end)
end

test("links: the definition wins over the places that use the name", function()
  local lines = { "local a = decide(1)", "function M.decide(x)", "  return x", "end", "decide(2)" }
  eq(2, (link(lines, "decide()") or {}).lnum)
  eq(2, (link(lines, "M.decide(x)") or {}).lnum)
end)
test("links: a name that is only used once goes there", function()
  eq(2, (link({ "a()", "b(limit)" }, "limit") or {}).lnum)
end)
test("links: a name with two meanings is not a link", function()
  eq(nil, link({ "x = limit", "y = limit" }, "limit"))
  eq(nil, link({ "function open()", "end", "function open()", "end" }, "open()"))
  eq(nil, link({ "nothing" }, "limit"))
end)
test("links: only whole words, names and the lines of the step", function()
  eq(2, (link({ "limits = 1", "limit = 2", "my_limit = 3" }, "limit") or {}).lnum)
  eq(nil, link({ "a b", "%a+" }, "a b"))
  eq(nil, link({ "%a+" }, "%a+"))
  eq(nil, link({ "limit = 1", "other" }, "limit", { file = "src/a.lua", from = "other" }))
  eq(nil, link({ "limit = 1" }, "limit", { file = "src/a.lua", side = "old" }))
  local entry = { file = "src/a.lua" }
  eq({ entry = entry }, link({ "x" }, "a.lua", entry))
end)
test("links: enter goes to the name in the text, p only shows it", function()
  local panel, code = session(demo())
  press("]n]n]n")
  vim.api.nvim_win_set_cursor(code, { 1, 0 })
  vim.api.nvim_set_current_win(panel)
  vim.fn.search("recordFailure()")
  press("p")
  eq({ "rate-limit.ts:5", panel }, { at(code), vim.api.nvim_get_current_win() })
  vim.api.nvim_win_set_cursor(code, { 1, 0 })
  press("<CR>")
  eq({ "rate-limit.ts:5", code }, { at(code), vim.api.nvim_get_current_win() })
  -- The same line, but not on the name.
  vim.api.nvim_win_set_cursor(code, { 1, 0 })
  vim.api.nvim_set_current_win(panel)
  vim.fn.search("saves the time")
  press("<CR>")
  eq({ "rate-limit.ts:1", panel }, { at(code), vim.api.nvim_get_current_win() })
  vim.cmd("Newcode")
end)
test("links: the code of a step is right below its text, with its notes", function()
  local panel = session(demo())
  press("]n]n]n]n]n")
  local shown = text(panel)
  local first, note = shown:find("src/auth/login.ts:8-", 1, true), shown:find("ask before the password", 1, true)
  assert(first and note and first < note and note < shown:find("Concept: The key", 1, true), shown)
  vim.cmd("Newcode")
end)
test("changes: first and last lines, also for deleted ones", function()
  local changes = require("newcode.changes")
  local list = changes.list({ "a", "b", "c", "d", "e" }, { "a", "B", "B2", "c", "e" })
  eq({ { first = 2, last = 3 }, { first = 4, last = 4 } }, list)
  eq({ 1, 1, 2 }, { changes.at(list, 2), changes.at(list, 3), changes.at(list, 4) })
  eq(nil, changes.at(list, 1))
  eq({ list[1], list[2] }, { changes.next(list, 1), changes.next(list, 3) })
  eq(nil, changes.next(list, 4))
  eq({ list[1], list[1] }, { changes.next(list, 3, true), changes.next(list, 4, true) })
  eq(nil, changes.next(list, 2, true))
  eq({ { first = 1, last = 1 } }, changes.list({ "x", "a" }, { "a" }))
end)
test("changes: keys go from change to change, and the bar says where you are", function()
  local panel, code = session(demo())
  press("]n]n]n]n]n")
  local function bar()
    return (vim.wo[code].winbar:gsub("%%#%w+#", ""))
  end
  vim.api.nvim_win_set_cursor(code, { 1, 0 }) -- the first change is here
  local seen = {}
  notes = {}
  for _ = 1, 9 do
    press("]g")
    seen[#seen + 1] = bar():match("change (%d+ of %d+)")
    if #notes > 0 then
      break
    end
  end
  eq({ "2 of 3", "3 of 3", "3 of 3" }, seen)
  has(notes[1], "last change")
  has(bar(), "]g next · [g previous")
  -- From the story, the code moves and you stay where you are.
  vim.api.nvim_set_current_win(panel)
  press("[g")
  has(bar(), "change 2 of 3")
  eq(panel, vim.api.nvim_get_current_win())
  vim.cmd("Newcode")
end)
test("changes: the bar never stays in your own windows", function()
  local dir = demo()
  local _, code = session(dir)
  press("]n]n]n]n]n")
  assert(vim.wo[code].winbar ~= "")
  vim.api.nvim_set_current_win(code)
  vim.cmd("edit " .. dir .. "/src/http.ts") -- you leave the story yourself
  eq("", vim.wo[code].winbar)
  press("[n]n")
  assert(vim.wo[code].winbar ~= "")
  vim.cmd("Newcode")
  vim.cmd("new")
  for _, file in ipairs({ "src/auth/login.ts", "src/auth/rate-limit.ts", "src/config.ts", "src/http.ts" }) do
    vim.cmd("edit " .. dir .. "/" .. file)
    eq({ file, "" }, { file, vim.wo.winbar })
  end
  vim.cmd("only")
end)
-- Only spaces ------------------------------------------------------------------

---Change the text of a project file and save it.
local function change(dir, file, pattern, to)
  local new, times = read(dir .. "/" .. file):gsub(pattern, to)
  assert(times > 0, pattern .. " not in " .. file)
  write(dir .. "/" .. file, new)
end
---What the check finds: the problems, and the lines where only spaces changed.
local function found(dir)
  local story = load(dir)
  local real, only_spaces = check.run(story, assert(check.source(dir, story.base, {})), config.options)
  local function texts(list)
    return vim.tbl_map(function(item)
      return item.text
    end, list)
  end
  return { texts(real), texts(only_spaces) }
end

test("spaces: an added line and an equal line do not count", function()
  local old, new = { "a", "  b", "c" }, { "x", "a", "b", "c" }
  eq({ 3 }, require("newcode.spaces").changed(old, new, { [2] = 1, [3] = 2, [4] = 3 }))
end)
test("spaces: one line for each file, and it is not a problem", function()
  local dir = demo()
  change(dir, "src/auth/session.ts", "\n  ", "\n    ")
  change(dir, "src/http.ts", "\n  ", "\n\t")
  local problems_now, only_spaces = unpack(found(dir))
  eq({}, problems_now)
  eq("Only spaces changed: 4 lines, src/auth/session.ts:6", only_spaces[1])
  has(only_spaces[2], "src/http.ts")
  eq(2, #only_spaces)
end)
test("spaces: real changes between them are still not explained", function()
  local dir = demo()
  change(dir, "src/auth/session.ts", "\n  ", "\n    ")
  change(dir, "src/auth/session.ts", "return id", "return user.id")
  change(dir, "src/auth/session.ts", "    sessions.delete%(sessionId%)\n", "")
  eq({
    { "Not in the story: 1 line, src/auth/session.ts:8", "Not in the story: 1 deleted line, src/auth/session.ts:12" },
    { "Only spaces changed: 2 lines, src/auth/session.ts:6" },
  }, found(dir))
end)
test("spaces: a new block is a real change, the old code inside it is not", function()
  local dir = demo()
  change(dir, "src/auth/session.ts", "  (sessions.delete%(sessionId%))\n", "  if (sessionId) {\n    %1\n  }\n")
  -- Without spaces, the two "}" at the end are equal. One is new, and the second one counts.
  eq({
    { "Not in the story: 1 line, src/auth/session.ts:12", "Not in the story: 1 line, src/auth/session.ts:15" },
    { "Only spaces changed: 2 lines, src/auth/session.ts:13" },
  }, found(dir))
end)
test("spaces: explained code stays explained when other lines of the file change", function()
  local dir = demo()
  eq({ {}, {} }, found(dir))
  -- Without spaces, the new "  }" of login() looks the same as the old one below it.
  change(dir, "src/auth/login.ts", "  await deleteSession", "      await deleteSession")
  eq({ {}, { "Only spaces changed: 1 line, src/auth/login.ts:23" } }, found(dir))
end)
test("spaces: the story shows them apart, and approve does not count them", function()
  local dir = demo()
  change(dir, "src/auth/session.ts", "\n  ", "\n    ")
  local panel, code = session(dir)
  assert(not text(panel):find("Problems in this story", 1, true))
  choose(panel, "Only spaces changed: 4 lines")
  eq("session.ts:6", at(code))
  notes = {}
  vim.cmd("Newcode check")
  eq({ "newcode: the story explains every change, except changes of spaces" }, notes)
  eq({ "I", 6 }, { vim.fn.getqflist()[1].type, vim.fn.getqflist()[1].lnum })
  vim.cmd("cclose")
  choose(panel, "Approve")
  has(text(panel), "Not now")
  assert(not text(panel):find("Not explained", 1, true))
  vim.cmd("Newcode")
end)
test("spaces: the command line says it, and nothing needs a fix", function()
  local dir = demo()
  change(dir, "src/auth/session.ts", "\n  ", "\n    ")
  local code, out = cli("check", dir .. "/.newcode/login-rate-limit/story.json")
  eq(0, code)
  has(out, "Only spaces changed: 4 lines, src/auth/session.ts:6\nOK: ")
end)
---The lines of the list of stories. With pick, the story with that text opens.
local function listed(dir, pick)
  vim.cmd.edit(dir .. "/src/auth/login.ts")
  local select, lines = vim.ui.select, {}
  vim.ui.select = function(items, opts, on_choice)
    local chosen
    for _, item in ipairs(items) do
      local line = opts.format_item(item)
      lines[#lines + 1] = line
      chosen = pick and line:find(pick, 1, true) and item or chosen
    end
    on_choice(chosen)
  end
  local ok, err = pcall(vim.cmd, "Newcode")
  vim.ui.select = select
  assert(ok, err)
  return lines
end
---A second story in the same project, older than the first one, with its record.
local function second_story(dir, change, saved)
  local story = load(dir)
  story.id, story.title = "second", "Second story"
  local folder = dir .. "/.newcode/second"
  if change then
    change(story)
  end
  write(folder .. "/story.json", vim.json.encode(story))
  vim.uv.fs_utime(folder .. "/story.json", 1000, 1000)
  if saved then
    saved = vim.tbl_extend(
      "keep",
      saved,
      { version = 1, story = "second", revision = 1, status = "open", steps = vim.empty_dict() }
    )
    write(folder .. "/record.json", vim.json.encode(saved))
  end
  return folder
end
local function seen(state)
  return { state = state, revision = 1 }
end
test("list: each story shows its title, its status and its folder, newest first", function()
  local dir = demo()
  second_story(dir, nil, { steps = { why = seen("understood"), numbers = seen("understood") } })
  eq({
    "Login rate limit · 0 of 6 steps understood · login-rate-limit",
    "Second story · 2 of 6 steps understood · second",
  }, listed(dir))
  eq(false, require("newcode.view").is_open())
  eq(nil, vim.uv.fs_stat(dir .. "/.newcode/login-rate-limit/record.json")) -- a list only reads
  listed(dir, "Second story")
  has(text(vim.api.nvim_tabpage_list_wins(0)[1]), "Step 3 of 6") -- only the second story was started
  vim.cmd("Newcode")
end)
test("list: a skipped step is not understood, and the list says so", function()
  local dir = demo()
  second_story(
    dir,
    nil,
    { steps = { why = seen("understood"), numbers = seen("skipped"), remember = seen("skipped") } }
  )
  eq("Second story · 1 of 6 steps understood, 2 skipped · second", listed(dir)[2])
end)
test("list: approved and sent back win over the steps, until the AI revises the story", function()
  local dir = demo()
  local steps = { why = seen("understood"), numbers = seen("understood") }
  second_story(dir, nil, { status = "approved", steps = steps })
  eq("Second story · approved · second", listed(dir)[2])
  second_story(dir, nil, { status = "sent_back", steps = steps })
  eq("Second story · sent back to the AI · second", listed(dir)[2])
  second_story(dir, function(story)
    story.revision = 2
    story.chapters[1].steps[2].revision = 2
  end)
  eq("Second story · 1 of 6 steps understood · second", listed(dir)[2])
end)
test("list: code you write counts after its checks pass, or when a swap gave it to the AI", function()
  local dir = demo()
  local steps = { decide = seen("understood") }
  second_story(dir, nil, { steps = steps })
  eq("Second story · 0 of 6 steps understood · second", listed(dir)[2])
  second_story(dir, nil, { steps = steps, turns = { decide = { passed = true } } })
  eq("Second story · 1 of 6 steps understood · second", listed(dir)[2])
  second_story(dir, nil, { steps = steps, swap = { from = { "decide" }, turns = {} } })
  eq("Second story · 1 of 6 steps understood · second", listed(dir)[2])
end)
test("list: a broken story stays in the list, and opening it says why", function()
  local dir = demo()
  local folder = second_story(dir, function(story)
    story.title = "Two\nlines"
  end)
  write(folder .. "/record.json", "{")
  eq("Two lines · cannot be opened · second", listed(dir)[2])
  write(folder .. "/story.json", "{")
  vim.uv.fs_utime(folder .. "/story.json", 1000, 1000)
  notes = {}
  eq("second · cannot be opened", listed(dir, "second")[2])
  has(table.concat(notes, "\n"), "not valid JSON")
  eq(false, require("newcode.view").is_open())
end)
test("command: clear messages without a story", function()
  vim.cmd("enew")
  vim.cmd.cd(vim.fn.fnamemodify(vim.fn.tempname(), ":h"))
  notes = {}
  vim.cmd("Newcode")
  vim.cmd("Newcode next")
  has(table.concat(notes, "\n"), "not inside a git repository")
  has(table.concat(notes, "\n"), "no story is open")
end)

io.stdout:write(("1..%d\n# %d passed, %d failed\n"):format(passed + failed, passed, failed))
quit(failed == 0 and 0 or 1)
