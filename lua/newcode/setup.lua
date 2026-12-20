-- The prompt for an AI agent that writes the settings of a project.
local project = require("newcode.project")

local M = {}

local clues = {
  "README.md",
  "CLAUDE.md",
  "AGENTS.md",
  "CONTRIBUTING.md",
  "Makefile",
  "justfile",
  "Taskfile.yml",
  "docker-compose.yml",
  "compose.yaml",
  "package.json",
  "composer.json",
  "pyproject.toml",
  "setup.cfg",
  "tox.ini",
  "pytest.ini",
  "go.mod",
  "Cargo.toml",
  "pom.xml",
  "build.gradle",
  "build.gradle.kts",
  "Gemfile",
  "mix.exs",
  "Package.swift",
  "pubspec.yaml",
  "CMakeLists.txt",
  "bin",
  "scripts",
  ".github/workflows",
}

local function script()
  local here = debug.getinfo(1, "S").source:sub(2)
  local plugin = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.uv.fs_realpath(here) or here)))
  return vim.fs.joinpath(plugin, "skills", "newcode-story", "scripts", "story.lua")
end

local TEMPLATE = [[
Write the settings of newcode.nvim for this project, in the file .newcode/config.json.

newcode.nvim is a Neovim plugin. The developer writes a part of a change, and the plugin runs one test file to check it. It needs to know how this project runs ONE test file, and it reads the result of each test by its name.

Project: @ROOT@
@FOUND@

1. FIND how this project runs one test file. Read the README, CLAUDE.md or AGENTS.md, the CI files, and the scripts. Follow their rules. For example, if tests must run inside Docker, use that way.

2. WRITE .newcode/config.json:

{
  "tests": [
    {
      "files": "tests/**/*.py",
      "needs": "pyproject.toml",
      "cmd": ["python3", "-m", "pytest", "--junitxml={report}", "{file}"],
      "format": "junit"
    }
  ],
  "test_timeout": 30000,
  "always_main": ["**/migrations/**", "**/auth/**"]
}

- files: pattern for the test files. The first rule that fits is used.
- needs: a file or a list. The command runs in the nearest folder above the test that has it. Without it, in the project folder.
- cmd: the program, then each argument. There is no shell, so no pipes, no && and no variables.
  {file} = full path of the test file. {path} = its path from the folder of the command, for containers.
  {report} = full path of a file for the report. {report_path} = the same from the folder of the command.
- format: what the command writes.
  "junit": JUnit XML, in {report}, in the files of "report", or on the screen. Most tools can write it.
  "tap": TAP, on the screen. "teamcity": TeamCity, on the screen (PHPUnit).
- report: only for tools that always write their report in one place, like "target/surefire-reports/*.xml".
- env: variables for the command, like { "CI": "1" }.
- test_timeout: milliseconds. Give slow projects enough time.
- always_main: paths where a change is never a small detail: login, permissions, stored data, public API.

Examples of "cmd":
  Jest (needs the package jest-junit): ["npx", "--no-install", "jest", "--reporters=jest-junit", "--runTestsByPath", "{file}"]
      with "env": { "JEST_JUNIT_OUTPUT_FILE": "{report}", "JEST_JUNIT_TITLE": "{title}" }
  Go (needs gotestsum): ["gotestsum", "--junitfile", "{report}", "--", "-count=1", "./..."]
  Maven: ["mvn", "-q", "-o", "test"] with "report": "target/surefire-reports/*.xml"
  RSpec (needs rspec_junit_formatter): ["bundle", "exec", "rspec", "--format", "RspecJunitFormatter", "--out", "{report}", "{path}"]
  PHPUnit in Docker: ["docker", "compose", "exec", "-T", "php", "vendor/bin/phpunit", "--teamcity", "{path}"] with "format": "teamcity"

3. CHECK it. Choose one real test file:

nvim --clean --headless -l @SCRIPT@ settings <test file>

It finds mistakes in the file and prints the exact command. Run that command yourself. Then read the result:

nvim --clean --headless -l @SCRIPT@ read <junit|tap|teamcity> <file with the report or the output>

The names must be the names in the test file, without the file or the class before them. Fix the settings until this is true.

RULES
- The command only runs tests. It never installs, deploys, or deletes data.
- If the tool needs a new package to write a report, do not install it. Stop, and tell the developer which one and why.
- Never approve the settings yourself. The developer sees the commands in Neovim and allows them.
- Change only .newcode/config.json.

At the end, tell the developer in a few lines: the command you chose, where you found it, what you checked, and that Neovim will ask them to allow it when they open a story.]]

function M.prompt(root)
  local found = vim.tbl_filter(function(name)
    return vim.uv.fs_stat(vim.fs.joinpath(root, name)) ~= nil
  end, clues)
  local values = {
    ROOT = root,
    FOUND = #found > 0 and "Files that can help: " .. table.concat(found, ", ")
      or "No known project file was found in the main folder.",
    SCRIPT = script(),
  }
  return (TEMPLATE:gsub("@(%u+)@", values))
end

---Show the prompt in a float. y copies it.
function M.show(root)
  local lines = vim.split(M.prompt(root), "\n", { plain = true })
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  local width, height = math.floor(vim.o.columns * 0.85), math.floor(vim.o.lines * 0.8)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - height) / 2),
    border = "rounded",
    title = " Prompt for your AI agent: y copy, q close ",
  })
  vim.wo[win].wrap, vim.wo[win].linebreak = true, true
  local function map(lhs, action, desc)
    vim.keymap.set("n", lhs, action, { buffer = buf, nowait = true, desc = desc })
  end
  map("q", "<cmd>close<cr>", "Close")
  map("y", function()
    local text = table.concat(lines, "\n")
    vim.fn.setreg('"', text)
    pcall(vim.fn.setreg, "+", text)
    vim.cmd("close")
    vim.notify("newcode: copied. Paste it in your AI agent, inside this project")
  end, "Copy the prompt")
end

---Use the settings of a project, after the developer allowed them.
---@param ask boolean ask again when they are not allowed yet
function M.enter(root, ask)
  local config = require("newcode.config")
  config.options = config.user
  local found, errors = project.load(root)
  if errors then
    config.options = project.block(config.user, ".newcode/config.json has mistakes, so no test runs.")
    vim.notify("newcode: .newcode/config.json is not used:\n- " .. table.concat(errors, "\n- "), vim.log.levels.ERROR)
    return
  elseif not found then
    return
  end
  if not found.trusted and ask then
    local question = ("An AI agent may have written the settings of this project.\n%s\n\n%s\n\nAllow them? Neovim asks again when the file changes."):format(
      found.path,
      project.describe(found.data)
    )
    if vim.fn.confirm(question, "&Allow\n&Not now", 2, "Question") == 1 then
      project.trust(found)
    end
  end
  if found.trusted then
    config.options = project.merge(config.user, found.data)
  else
    config.options = project.block(config.user, "You did not allow the settings of this project yet, so no test runs.")
    config.options.can_allow = true
    vim.notify(
      "newcode: the project settings are not allowed, so no test runs. :Newcode approve asks again",
      vim.log.levels.WARN
    )
  end
end

return M
