-- Runs the checks of "your turn" and reads the result of each test by name.
--
-- The exit code is not enough: Node and Vitest also exit with 0 when a test is
-- skipped or does not exist. So a check passes only if the output says so.
local junit = require("newcode.junit")
local process = require("newcode.process")

local M = {}

---Folder where a rule works: the nearest one above the test file that has `needs`.
---So an application in a subfolder of the repository works too.
local function folder(rule, root, file)
  if not rule.needs then
    return root
  end
  local needs = type(rule.needs) == "table" and rule.needs or { rule.needs }
  local dir = vim.fs.dirname(vim.fs.joinpath(root, file))
  while true do
    local here = vim.iter(needs):any(function(name)
      return vim.uv.fs_stat(vim.fs.joinpath(dir, name)) ~= nil
    end)
    if here then
      return dir
    elseif #dir <= #root then
      return nil
    end
    dir = vim.fs.dirname(dir)
  end
end

---Command for a test file, from the first rule that fits. Commands come only from
---the config, never from the story, because an AI writes the story.
---{file} is the full path. {path} is the path from the folder of the command.
---{report} and {report_path}: the same for the report, inside .newcode/, so git
---does not see it and a container that has the project can write it.
---@return string[]? command, string? folder, table? rule, table? extra env, report
function M.command(rules, root, file)
  for _, rule in ipairs(rules) do
    local dir = (not rule.files or vim.glob.to_lpeg(rule.files):match(file)) and folder(rule, root, file)
    if dir then
      local full, report = vim.fs.joinpath(root, file), vim.fs.joinpath(root, ".newcode", "tmp", "report.xml")
      local _, depth = dir:sub(#root + 2):gsub("[^/]+", "")
      local values = {
        file = full,
        path = full:sub(#dir + 2),
        report = report,
        report_path = ("../"):rep(depth) .. ".newcode/tmp/report.xml",
      }
      local function fill(text)
        return (text:gsub("{([%a_]+)}", values))
      end
      return vim.tbl_map(fill, rule.cmd), dir, rule, { env = vim.tbl_map(fill, rule.env or {}), report = report }
    end
  end
end

---A failed result wins when two tests have one name.
local function add(results, name, result)
  local old = results[name]
  if not old or result.state == "fail" or (result.state == "missing" and old.state == "pass") then
    results[name] = result
  end
end

---Text of the JUnit reports that this run wrote, or the output without any.
local function junit_text(rule, dir, report, started, output)
  local files = { report }
  if rule.report then
    vim.list_extend(files, vim.fn.glob(vim.fs.joinpath(dir, rule.report), true, true))
  end
  local parts = {}
  for _, path in ipairs(files) do
    local stat = vim.uv.fs_stat(path)
    -- An old report would show an old result.
    if stat and stat.mtime.sec + stat.mtime.nsec / 1e9 >= started - 0.05 then
      local handle = io.open(path, "rb")
      if handle then
        parts[#parts + 1] = handle:read("*a")
        handle:close()
      end
    end
  end
  return #parts > 0 and table.concat(parts, "\n") or output
end

---Read what a command wrote, by its format.
function M.read(format, text)
  if format == "junit" then
    return junit.parse(text, add)
  elseif format == "teamcity" then
    return M.parse_teamcity(text)
  end
  return M.parse(text)
end

---Read the TeamCity output of PHPUnit, the only one with one line for each test.
function M.parse_teamcity(output)
  local results, tests = {}, {}
  local escapes = { n = "\n", r = "", ["1"] = "|", ["2"] = "'", ["["] = "[", ["]"] = "]" }
  for kind, rest in output:gmatch("##teamcity%[(%a+)([^\n]*)") do
    local values = {}
    -- || and |' first, so the quotes that are left are the real ones.
    for key, value in rest:gsub("||", "|1"):gsub("|'", "|2"):gmatch("(%a+)='([^']*)'") do
      values[key] = value:gsub("|(.)", escapes)
    end
    local name = values.name
    if kind == "testStarted" then
      tests[name] = { state = "missing" } -- until it finishes
    elseif name and tests[name] and kind == "testFailed" then
      local message = vim.trim(values.message or ""):gsub("\n.*", "")
      tests[name] = { state = "fail", message = message }
      -- Arrays and objects have many lines. Then the message says enough.
      local expected, actual = values.expected, values.actual
      if expected and actual and not (expected .. actual):find("\n") then
        tests[name].expected, tests[name].actual = expected, actual
      end
    elseif kind == "testIgnored" and name then
      tests[name] = { state = "missing", ignored = true }
    elseif kind == "testFinished" and tests[name] and tests[name].state == "missing" and not tests[name].ignored then
      tests[name] = { state = "pass" }
    end
  end
  for name, result in pairs(tests) do
    add(results, name, result)
    -- With a data provider, the method passes only if every data set passes.
    local method = name:match("^(.-) with data set ")
    if method then
      add(results, method, result)
    end
  end
  return results
end

---Read TAP output into { [test name] = { state, expected?, actual? } }.
function M.parse(output)
  local results, last = {}, nil
  for line in vim.gsplit(output, "\n", { plain = true }) do
    local failed, label = line:match("^%s*(n?o?t? ?)ok %d+ %- (.*)$")
    if label then
      local state = failed == "" and "pass" or "fail"
      if label:find(" # SKIP", 1, true) or label:find(" # TODO", 1, true) then
        state = "missing"
      end
      label = label:gsub(" # %a.*$", ""):gsub("\\([#\\])", "%1")
      last = { state = state }
      -- Vitest adds the file and the group: "a.test.ts > group > name".
      for _, name in ipairs({ label, label:match(".* > (.-)$") }) do
        add(results, name, last)
      end
    elseif last then
      for _, key in ipairs({ "expected", "actual" }) do
        last[key] = last[key] or line:match("^%s+" .. key .. ": ([^|>].*)$")
      end
    end
  end
  return results
end

---The line of the output that says why no test ran.
function M.reason(output)
  local first
  for line in vim.gsplit(output, "\n", { plain = true }) do
    local text = vim.trim(line):gsub("^[#|]+%s*", "")
    local low = text:lower()
    local noise = text == "" or text:find("^teamcity%[") or low:find("^tap version") or low:find("^phpunit [%d.]+ by")
    if not noise then
      first = first or text
      -- The first one: a word that ends in "error", like SyntaxError.
      for _, word in ipairs({
        "error%f[%W]",
        "no module named",
        "requires",
        "not available",
        "not found",
        "cannot",
        "could not",
        "denied",
      }) do
        if low:find(word) then
          return vim.fn.strcharpart(text, 0, 220)
        end
      end
    end
  end
  return first and vim.fn.strcharpart(first, 0, 220) or "there was no output"
end

function M.stop()
  process.stop("tests")
end

---Run a test file. Calls on_done({ results?, output, error?, nothing_ran? }) once.
---With opts.names: an error if none of these tests is in the output, because then
---the problem is not one test. It can be the tool, or code that does not load.
function M.run(opts, on_done)
  local cmd, dir, rule, extra = M.command(opts.rules, opts.root, opts.file)
  if not cmd then
    return on_done({
      nothing_ran = true,
      no_command = true,
      error = opts.blocked or ("This project has no test command for %s."):format(opts.file),
    })
  end
  vim.fn.mkdir(vim.fs.dirname(extra.report), "p")
  os.remove(extra.report)
  local seconds, nanos = vim.uv.clock_gettime("realtime").sec, vim.uv.clock_gettime("realtime").nsec
  local started = seconds + nanos / 1e9
  process.run(cmd, {
    kind = "tests",
    cwd = dir,
    timeout = opts.timeout,
    env = vim.tbl_extend("force", { NO_COLOR = "1" }, extra.env),
  }, function(res)
    if res.failed then
      return on_done({
        nothing_ran = true,
        output = res.failed,
        error = "Cannot run " .. cmd[1] .. ". Is it installed?",
      })
    end
    local output = (res.stdout .. res.stderr):gsub("\27%[[%d;]*m", "")
    if res.timed_out then
      return on_done({
        output = output,
        error = ("The tests took more than %d seconds. Is there a loop that never ends?"):format(opts.timeout / 1000),
      })
    end
    local text = rule.format == "junit" and junit_text(rule, dir, extra.report, started, output) or output
    os.remove(extra.report)
    local done = { output = table.concat(cmd, " ") .. "\n\n" .. output, results = M.read(rule.format, text) }
    local any = vim.iter(opts.names or {}):any(function(name)
      return done.results[name] ~= nil
    end)
    if opts.names and not any then
      done.nothing_ran, done.error = true, "No check could run. " .. M.reason(output)
    end
    on_done(done)
  end)
end

return M
