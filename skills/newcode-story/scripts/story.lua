-- Command line for the agent that writes a story. It uses the plugin's own checks.
--
--   nvim --clean --headless -l story.lua rules [repository]
--   nvim --clean --headless -l story.lua check <story.json>
--   nvim --clean --headless -l story.lua prove <story.json>
--   nvim --clean --headless -l story.lua know <language> <new|little|well>
--   nvim --clean --headless -l story.lua setup [repository]
--   nvim --clean --headless -l story.lua settings <test file>
--   nvim --clean --headless -l story.lua read <junit|tap|teamcity> <file>
--
-- Exit code 0: fine. 1: there is something to fix. 2: wrong use.
local script = vim.uv.fs_realpath(debug.getinfo(1, "S").source:sub(2))
local plugin = vim.fs.dirname(script)
for _ = 1, 3 do
  plugin = vim.fs.dirname(plugin)
end
vim.opt.runtimepath:prepend(plugin)

local anchor = require("newcode.anchor")
local cards = require("newcode.cards")
local check = require("newcode.check")
local config = require("newcode.config")
local game = require("newcode.game")
local git = require("newcode.git")
local level_mod = require("newcode.level")
local profile = require("newcode.profile")
local project = require("newcode.project")
local record_mod = require("newcode.record")
local runner = require("newcode.runner")
local story_mod = require("newcode.story")

local function say(...)
  io.stdout:write(table.concat({ ... }, " "), "\n")
end
local function stop(code, ...)
  if ... then
    say(...)
  end
  io.stdout:flush()
  vim.cmd("cquit " .. code) -- `os.exit` would leave temporary files
end
local function root_of(path)
  local root = vim.fs.root(vim.fn.fnamemodify(path, ":p"), ".git")
  return root or stop(2, "Not inside a git repository: " .. path)
end

local custom = config.import()
local options = config.options

---Use the settings of the project, but only if the developer allowed them in
---Neovim. This script never runs a command that only an AI has seen.
local function enter(root)
  local found, errors = project.load(root)
  if errors then
    options = project.block(config.user, ".newcode/config.json has mistakes, so no test runs.")
    say(".newcode/config.json has mistakes, so it is not used:\n- " .. table.concat(errors, "\n- "))
  elseif found and not found.trusted then
    options = project.block(config.user, "The developer did not allow the project settings yet, so no test runs.")
    say("The developer did not allow .newcode/config.json yet, so it is not used. Neovim asks when a story opens.")
  elseif found then
    options = project.merge(config.user, found.data)
  end
  return found, errors
end

local function keep_private(root)
  if options.record == "private" then
    local ok, err = git.exclude(root)
    if not ok then
      say("Warning: cannot keep .newcode/ out of git: " .. tostring(err))
    end
  end
end

local function load(path)
  if not path then
    stop(2, "Give the path of story.json")
  end
  path = vim.fn.fnamemodify(path, ":p")
  local root = root_of(path)
  if not path:match("/%.newcode/[^/]+/story%.json$") then
    stop(1, "The file must be <repository>/.newcode/<id>/story.json")
  end
  local story, errors = story_mod.load(path)
  if not story then
    stop(1, "The story has the wrong shape:\n- " .. table.concat(errors, "\n- "))
  end
  if not git.has_commit(root, story.base) then
    stop(1, "The base commit is not in this repository: " .. story.base)
  end
  keep_private(root)
  enter(root)
  return story, root
end

---The levels of the developer, or nil when the rating is off or cannot be read.
---The AI sees only these numbers, never the results or the answers.
local function levels()
  local saved, err = nil, "off"
  if options.game then
    saved, err = profile.load()
  end
  return saved, err
end

local function say_levels(root)
  local saved, err = levels()
  if not saved then
    return say("levels:          " .. err .. ". Use level 2 for every exercise.")
  end
  local skills = { technical = true, ["business/" .. root] = true }
  for _, result in ipairs(saved.results) do
    skills[result.skill] = (result.skill:find("^code/") and true) or skills[result.skill]
  end
  for skill in pairs(saved.known or {}) do
    skills[skill] = true
  end
  say("levels, from 1 (easy) to 5 (hard):")
  for skill in vim.spairs(skills) do
    local now, guess = game.level(saved, skill)
    local ask = guess and skill:find("^code/") and "   a guess: ask the developer, then run `know`" or ""
    local name = game.label(skill)
    say(("  %s%s %d%s"):format(name, (" "):rep(30 - vim.fn.strdisplaywidth(name)), now, ask))
  end
  say('  another language: ask "How well do you know it: new, a little, or well?", then run `know`')
end

local function rules(path)
  local root = root_of(path or vim.fn.getcwd())
  keep_private(root)
  local settings = enter(root)
  local head =
    vim.trim(vim.system({ "git", "-C", root, "rev-parse", "--verify", "HEAD" }, { text = true }):wait().stdout or "")
  local turn = options.your_turn
  local function list(items)
    return #items == 0 and "none" or table.concat(items, "  ")
  end
  say("repository:      " .. root)
  say("HEAD:            " .. (head ~= "" and head or "no commit yet. Ask the developer to make a first commit."))
  local changed = head ~= "" and git.changed_files(root, head) or {}
  say(
    ("not committed:   %d files%s"):format(
      #changed,
      #changed > 0 and ": " .. table.concat(vim.list_slice(changed, 1, 10), ", ") or ""
    )
  )
  say("options:         " .. (custom and "from the developer's Neovim" or "defaults, the plugin did not run yet"))
  say(
    "project file:    "
      .. (not settings and "none" or settings.trusted and ".newcode/config.json, allowed" or "not allowed yet")
  )
  say("who picks turns: " .. turn.decide)
  say(("turn limits:     %d lines, %d words"):format(turn.max_lines, turn.max_words))
  say("always a turn:   " .. list(turn.always))
  say("never a turn:    " .. list(turn.never))
  say_levels(root)
  say("always main:     " .. list(options.always_main))
  say("big change:      more than " .. options.big_change_files .. " files")
  local found = false
  for _, rule in ipairs(options.tests) do
    -- The application can be in a subfolder of the repository.
    local at = not rule.needs and "" or nil
    for _, needs in ipairs(type(rule.needs) == "table" and rule.needs or { rule.needs }) do
      at = at or vim.uv.fs_stat(vim.fs.joinpath(root, needs)) and ""
      for name, kind in vim.fs.dir(root) do
        if not at and kind == "directory" and vim.uv.fs_stat(vim.fs.joinpath(root, name, needs)) then
          at = "   in " .. name .. "/"
        end
      end
    end
    if at then
      found = true
      say("test command:    " .. table.concat(rule.cmd, " ") .. (rule.files and "   for " .. rule.files or "") .. at)
    end
  end
  if not found then
    say("test command:    none. " .. (options.blocked or "Run `setup` and follow what it prints."))
  end
end

---Save how well the developer knows a language. Only what the developer said.
local function know(name, word)
  local value = level_mod.WORDS[word or ""]
  name = (name or ""):lower()
  if not value or not name:find("^[%w_+#-]+$") then
    stop(2, "Use: know <language> <new|little|well>, for example: know lua new")
  end
  local saved, err = profile.know("code/" .. name, value)
  if not saved then
    stop(1, tostring(err))
  end
  say(("%s is at level %d now."):format(game.label("code/" .. name), (game.level(saved, "code/" .. name))))
end

---Exercises that do not fit the developer. This is for the AI that writes the story:
---the developer does not see it as a problem.
local function wrong_size(story, root)
  local saved = levels()
  local problems, business, questions, advice, with_card = {}, 0, 0, {}, {}
  local function fit(exercise, skill)
    if not exercise.level then
      advice[#advice + 1] = ("Advice: %s has no level."):format(exercise.name)
    end
    vim.list_extend(problems, level_mod.fit(exercise, saved and (game.level(saved, skill)) or level_mod.NORMAL))
  end
  local function question(value, name)
    questions = questions + 1
    business = business + (value.kind == "business" and 1 or 0)
    local exercise = { name = name, level = value.level, ask = value.ask, ideas = #value.ideas }
    with_card[#with_card + 1] = { name = name, card = value.card }
    fit(exercise, game.question_skill(root, value))
  end
  for _, step in ipairs(story_mod.steps(story)) do
    local turn = step.your_turn
    if turn then
      local exercise = { name = ("The turn of %q"):format(step.title), level = turn.level, solution = turn.solution }
      fit(exercise, game.code_skill(step.code[1].file))
      for _, text in ipairs(level_mod.unclear(turn)) do
        problems[#problems + 1] = exercise.name .. " " .. text
      end
      with_card[#with_card + 1] = { name = exercise.name, card = turn.card }
    end
    if step.question then
      question(step.question, ("The question of %q"):format(step.title))
    end
  end
  if story.final_question then
    question(story.final_question, "The final question")
  end
  if options.game then
    local wrong, text = cards.problems(with_card)
    vim.list_extend(problems, wrong)
    advice[#advice + 1] = text
  end
  if questions > 0 and business == 0 then
    advice[#advice + 1] = "Advice: no question is about the business (kind: business)."
  end
  return problems, advice
end

local function check_story(path)
  local story, root = load(path)
  local source, err = check.source(root, story.base, {})
  if not source then
    stop(1, tostring(err))
  end
  local problems, only_spaces = check.run(story, source, options)
  for _, found in ipairs(only_spaces) do
    say(found.text)
  end
  local sizes, advice = wrong_size(story, root)
  for _, text in ipairs(sizes) do
    problems[#problems + 1] = { text = text }
  end
  for _, text in ipairs(advice) do
    say(text)
  end
  if #problems > 0 then
    say(("%d problem%s:"):format(#problems, #problems == 1 and "" or "s"))
    for _, problem in ipairs(problems) do
      say("- " .. problem.text)
    end
    stop(1)
  end
  local steps, details = #story_mod.steps(story), 0
  for _, chapter in ipairs(story.chapters) do
    details = details + #(chapter.details or {})
  end
  local function amount(n, word)
    return ("%d %s%s"):format(n, word, n == 1 and "" or "s")
  end
  say(
    ("OK: %s explained in %s and %s."):format(
      amount(#source.changed, "file"),
      amount(steps, "main step"),
      amount(details, "detail")
    )
  )
end

local function run_tests(root, step)
  local result
  runner.run({
    root = root,
    file = step.your_turn.checks.file,
    rules = options.tests,
    blocked = options.blocked,
    timeout = options.test_timeout,
    names = record_mod.tests(step),
  }, function(res)
    result = res
  end)
  vim.wait(options.test_timeout + 5000, function()
    return result ~= nil
  end, 20)
  runner.stop()
  return result or { error = "The tests did not finish." }
end

---Run the checks with the stub (all must fail) and with the solution (all must pass).
local function prove(path)
  local story, root = load(path)
  local bad, turns = false, 0
  local function problem(text)
    bad = true
    say("- " .. text)
  end
  for _, step in ipairs(story_mod.steps(story)) do
    local turn = step.your_turn
    if turn then
      turns = turns + 1
      say(("Step %q"):format(step.title))
    end
    local tests = record_mod.tests(step)
    if turn and not tests then
      say("  no checks: nothing can be proven")
    elseif turn then
      local place = step.code[1]
      local file = git.path(root, place.file)
      local text = git.disk_text(root, place.file) or ""
      local lines = git.split(text)
      local from, to, inner = anchor.resolve(lines, place)
      if not from or to ~= inner + 2 or lines[inner + 1] ~= turn.stub then
        -- Never write over code that the developer may have written.
        problem("the stub is not alone between from and to, so nothing was run")
      else
        local at, last = text:find(turn.stub, 1, true)
        local eol = text:sub(last + 1, last + 2) == "\r\n" and "\r\n" or "\n"
        local function expect(result, want, failure)
          if result.error then
            return problem(result.error)
          end
          for _, name in ipairs(tests) do
            local state = (result.results[name] or { state = "missing" }).state
            if state == "missing" then
              problem(("%s: the test did not run"):format(name))
            elseif state ~= want then
              problem(("%s: %s"):format(name, failure))
            end
          end
        end
        expect(run_tests(root, step), "fail", "it passes without any code, so it checks nothing")
        local function write(content)
          local handle = assert(io.open(file, "wb"))
          handle:write(content)
          handle:close()
        end
        local ok, err = pcall(function()
          write(text:sub(1, at - 1) .. table.concat(turn.solution, eol) .. text:sub(last + 1))
          expect(run_tests(root, step), "pass", "it fails with the solution of the story")
        end)
        write(text) -- always put the stub back
        if not ok then
          problem(tostring(err))
        end
      end
    end
  end
  if bad then
    stop(1, "Not proven. Fix the story, the stub or the tests.")
  end
  say(
    turns == 0 and "OK: this story has no turn." or "OK: every check fails with the stub and passes with the solution."
  )
end

---The instructions to write the settings of a project.
local function setup(path)
  local root = root_of(path or vim.fn.getcwd())
  keep_private(root)
  say(require("newcode.setup").prompt(root))
end

---Check .newcode/config.json and show the command for a test file. Nothing runs.
local function settings(path)
  if not path then
    stop(2, "Give the path of one test file")
  end
  local full = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  local root = root_of(full)
  keep_private(root)
  local found, errors = project.load(root)
  if errors then
    stop(1, "Mistakes in .newcode/config.json:\n- " .. table.concat(errors, "\n- "))
  elseif not found then
    stop(1, "There is no .newcode/config.json in " .. root)
  elseif not vim.uv.fs_stat(full) then
    stop(1, "This test file does not exist: " .. path)
  end
  local cmd, dir, rule, extra = runner.command(project.merge(config.user, found.data).tests, root, full:sub(#root + 2))
  if not cmd then
    stop(1, "No rule fits this file: " .. full:sub(#root + 2))
  end
  vim.fn.mkdir(vim.fs.dirname(extra.report), "p")
  local function word(text)
    return text:find("^[%w_@%%+=:,./-]+$") and text or vim.fn.shellescape(text)
  end
  local words = {}
  for key, value in vim.spairs(extra.env) do
    words[#words + 1] = key .. "=" .. word(value)
  end
  vim.list_extend(words, vim.tbl_map(word, cmd))
  say("The settings are correct. Nothing was run. The command for this file:\n")
  say(("cd %s && %s\n"):format(word(dir), table.concat(words, " ")))
  if rule.format == "junit" then
    say("Report: " .. (rule.report and vim.fs.joinpath(dir, rule.report) or extra.report .. ", or what it prints"))
  end
  say("Run it yourself, then read the result with: read " .. (rule.format or "tap") .. " <file>")
  say(
    found.trusted and "The developer allowed these settings."
      or "The developer must allow these settings in Neovim. It asks when a story opens."
  )
end

---Show the tests that the plugin finds in a report or in an output.
local function read(format, path)
  if not path or not vim.list_contains({ "junit", "tap", "teamcity" }, format) then
    stop(2, "Use: read <junit|tap|teamcity> <file>")
  end
  local handle = io.open(path, "rb") or stop(1, "Cannot read " .. path)
  local results = runner.read(format, handle:read("*a"))
  handle:close()
  if next(results) == nil then
    stop(1, "No test was found. Is the format right, and did the command write this file?")
  end
  for name, result in vim.spairs(results) do
    local state = result.state == "missing" and "did not run" or result.state
    say(("%-12s %s%s"):format(state, name, result.message and "   (" .. result.message .. ")" or ""))
  end
end

local commands = {
  rules = rules,
  check = check_story,
  prove = prove,
  know = know,
  setup = setup,
  settings = settings,
  read = read,
}
local command = commands[arg[1]]
if not command then
  stop(
    2,
    "Use: story.lua rules | check <story.json> | prove <story.json> | know <language> <new|little|well> | setup | settings <test file> | read <format> <file>"
  )
end
command(arg[2], arg[3])
stop(0)
