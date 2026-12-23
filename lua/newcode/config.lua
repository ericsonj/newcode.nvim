local M = {}

local function pytest(python, needs)
  return {
    files = "**/*.py",
    needs = needs,
    cmd = { python, "-m", "pytest", "-q", "--junitxml={report}", "{file}" },
    format = "junit",
    env = { PYTHONDONTWRITEBYTECODE = "1" },
  }
end

M.defaults = {
  -- Width of the story panel, in columns.
  width = 52,
  -- Code in these paths is never a detail. Checked without AI.
  always_main = { "**/migrations/**", "**/auth/**" },
  -- The map opens by itself when a change has more files than this.
  big_change_files = 10,
  -- "private" keeps .newcode/ out of git. "git" lets you commit it.
  record = "private",
  -- How to run the checks of "your turn". The first rule that fits is used.
  -- A project can add its own rules, in .newcode/config.json.
  -- files:  pattern for the test file.
  -- needs:  a file, or a list, in a folder above the test. The command runs there.
  -- cmd:    {file} is the full path of the test, {path} the path from that folder.
  --         {report} and {report_path}: the same for a file to write the report in.
  -- format: "tap" (default), "teamcity" (PHPUnit) or "junit" (most tools).
  -- report: where the report is, for tools that do not let you choose.
  -- env:    variables for the command.
  tests = {
    {
      files = "**/*.{js,mjs,ts,mts,jsx,tsx}",
      needs = "node_modules/.bin/vitest",
      cmd = { "node_modules/.bin/vitest", "run", "--reporter=tap-flat", "{file}" },
    },
    {
      files = "**/*.php",
      needs = "vendor/bin/phpunit",
      cmd = { "vendor/bin/phpunit", "--teamcity", "{file}" },
      format = "teamcity",
    },
    pytest(".venv/bin/python", ".venv/bin/python"),
    pytest("venv/bin/python", "venv/bin/python"),
    pytest("python3", { "pyproject.toml", "pytest.ini", "setup.cfg", "tox.ini", "setup.py", "requirements.txt" }),
    { files = "**/*.{js,mjs,ts,mts}", cmd = { "node", "--test", "--test-reporter=tap", "{file}" } },
  },
  test_timeout = 30000,
  -- Claude Code answers your questions and compares your answers with the story.
  -- It can read the project, not change it. false: no AI, you compare yourself.
  agent = { cmd = "claude", model = "sonnet", timeout = 120000 },
  -- Ask on the first page of a story: learn with exercises, or read it fast.
  -- false: always learn.
  offer_fast = true,
  -- After how many tries a step can show the answer of its question. 0: at any time.
  -- false: only on the page with the answers, at the end of the story.
  answer_after = 2,
  -- A rating that grows with the exercises you solve. Private, only on this computer.
  -- false: no rating, and nothing about it is saved.
  game = true,
  your_turn = {
    -- Who picks the code you write: "ai", "rules" (only in `always` paths),
    -- or "me" (the AI proposes and you choose before it writes the story).
    decide = "ai",
    max_lines = 8,
    max_words = 60,
    always = {}, -- paths that always give you a turn when they change
    never = {}, -- paths that never give you a turn
  },
  -- Active only while a story is open. Set one to false to disable it.
  keys = {
    next = "]n",
    prev = "[n",
    next_change = "]g",
    prev_change = "[g",
    done = "<leader>vd",
    undo = "<leader>vu",
    skip = "<leader>vs",
    map = "<leader>vm",
    help = "<leader>vh",
    ask = "<leader>va",
    reply = "<leader>vr",
    compare = "<leader>vc",
    swap = "<leader>vx",
  },
}

---The options of the developer.
M.user = vim.deepcopy(M.defaults)
---The same, with the settings of the open project. See project.lua.
M.options = M.user

function M.setup(opts)
  M.user = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  M.options = M.user
end

function M.file()
  return vim.fs.joinpath(vim.fn.stdpath("state"), "newcode", "options.json")
end

---Save the options, so the agent that writes the story follows them too.
function M.export()
  local path, text = M.file(), vim.json.encode(M.user)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local handle = io.open(path, "wb")
  if handle then
    handle:write(text)
    handle:close()
  end
end

---Load the options that Neovim saved. Without them, the defaults stay.
function M.import()
  local handle = io.open(M.file(), "rb")
  if not handle then
    return false
  end
  local ok, saved = pcall(vim.json.decode, handle:read("*a"))
  handle:close()
  if ok and type(saved) == "table" then
    M.setup(saved)
  end
  return ok
end

return M
