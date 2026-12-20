-- Settings of one project: .newcode/config.json. An AI can write this file, and it
-- says which commands run on this machine. So nothing in it is used before the
-- developer sees the commands and allows them. Any change asks again.
local M = {}

local FORMATS = { tap = true, teamcity = true, junit = true }
local DECIDE = { ai = true, rules = true, me = true }

function M.file(root)
  return vim.fs.joinpath(root, ".newcode", "config.json")
end

local function trust_file()
  return vim.fs.joinpath(vim.fn.stdpath("state"), "newcode", "trusted.json")
end

local function read(path)
  local handle = io.open(path, "rb")
  local text = handle and handle:read("*a")
  if handle then
    handle:close()
  end
  return text
end

local function strings(value)
  return type(value) == "table"
    and vim.islist(value)
    and vim.iter(value):all(function(item)
      return type(item) == "string" and item ~= ""
    end)
end

local function globs(value)
  return strings(value) and vim.iter(value):all(function(item)
    return (pcall(vim.glob.to_lpeg, item))
  end)
end

local function number(min, max)
  return function(value)
    return type(value) == "number" and value >= min and value <= max
  end
end

---A path inside the project, for a report.
local function inside(value)
  return type(value) == "string"
    and value ~= ""
    and not value:find("^[/~]")
    and not vim.list_contains(vim.split(value, "/", { plain = true }), "..")
end

local turn_fields = {
  decide = {
    function(v)
      return DECIDE[v] == true
    end,
    '"ai", "rules" or "me"',
  },
  max_lines = { number(1, 100), "a number from 1 to 100" },
  max_words = { number(1, 1000), "a number from 1 to 1000" },
  always = { globs, "a list of path patterns" },
  never = { globs, "a list of path patterns" },
}

local rule_fields = {
  files = {
    function(v)
      return type(v) == "string" and globs({ v })
    end,
    "a path pattern",
  },
  needs = {
    function(v)
      return type(v) == "string" and v ~= "" or (strings(v) and #v > 0)
    end,
    "a file name, or a list",
  },
  cmd = {
    function(v)
      return strings(v) and #v > 0
    end,
    "a list: the program, then each argument",
  },
  format = {
    function(v)
      return FORMATS[v] == true
    end,
    '"tap", "teamcity" or "junit"',
  },
  report = { inside, "a path inside the project" },
  env = {
    function(v)
      return type(v) == "table"
        and vim.iter(v):all(function(key, value)
          return type(key) == "string" and key:find("^[%a_][%w_]*$") ~= nil and type(value) == "string"
        end)
    end,
    "an object with texts",
  },
}

local function check_fields(errors, value, fields, at)
  if type(value) ~= "table" then
    errors[#errors + 1] = at .. "must be an object"
    return
  end
  for key, item in vim.spairs(value) do
    local field = fields[key]
    if not field then
      errors[#errors + 1] = ("%s%s is not a project setting"):format(at, key)
    elseif not field[1](item) then
      errors[#errors + 1] = ("%s%s must be %s"):format(at, key, field[2])
    end
  end
end

---Errors in the settings of a project. Empty when they can be used.
function M.validate(data)
  local errors = {}
  if type(data) ~= "table" or (vim.islist(data) and #data > 0) then
    return { "the settings must be a JSON object" }
  end
  local any = function()
    return true
  end
  check_fields(errors, data, {
    tests = {
      function(v)
        return type(v) == "table" and vim.islist(v)
      end,
      "a list of rules",
    },
    test_timeout = { number(1000, 3600000), "milliseconds, from 1000 to 3600000" },
    always_main = { globs, "a list of path patterns" },
    big_change_files = { number(1, 100000), "a number" },
    your_turn = { any },
  }, "")
  if data.your_turn ~= nil then
    check_fields(errors, data.your_turn, turn_fields, "your_turn.")
  end
  for i, rule in ipairs(type(data.tests) == "table" and data.tests or {}) do
    local at = ("tests[%d]."):format(i)
    check_fields(errors, rule, rule_fields, at)
    if type(rule) == "table" and (not rule.cmd or not rule.files) then
      errors[#errors + 1] = at .. "cmd and files are required"
    end
  end
  return errors
end

---@return table? found { path, data, hash, trusted } or nil without a file
---@return string[]? errors
function M.load(root)
  local path = M.file(root)
  local text = read(path)
  if not text then
    return nil
  end
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  local errors = ok and M.validate(data) or { "not valid JSON: " .. tostring(data) }
  if #errors > 0 then
    return nil, errors
  end
  local hash = vim.fn.sha256(text)
  local known_ok, known = pcall(vim.json.decode, read(trust_file()) or "{}")
  local trusted = known_ok and type(known) == "table" and known[vim.uv.fs_realpath(path) or path] == hash
  return { path = path, data = data, hash = hash, trusted = trusted }
end

---Remember that the developer allowed exactly this text.
function M.trust(found)
  local file = trust_file()
  local ok, known = pcall(vim.json.decode, read(file) or "{}")
  known = ok and type(known) == "table" and known or {}
  known[vim.uv.fs_realpath(found.path) or found.path] = found.hash
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  local handle = assert(io.open(file, "wb"))
  handle:write(vim.json.encode(known))
  handle:close()
  found.trusted = true
end

local function shown(arg)
  -- Visible, also when the text has tricks: spaces, quotes, control characters.
  return (arg:find("^[%w%p]+$") and not arg:find("[\"'`\\]")) and arg or vim.inspect(arg)
end

---What the settings do, for the question to the developer.
function M.describe(data)
  local lines = {}
  for _, rule in ipairs(data.tests or {}) do
    local env = {}
    for key, value in vim.spairs(rule.env or {}) do
      env[#env + 1] = key .. "=" .. shown(value)
    end
    lines[#lines + 1] = ("Runs for %s:"):format(shown(rule.files))
    lines[#lines + 1] = "  " .. table.concat(vim.list_extend(env, vim.tbl_map(shown, rule.cmd)), " ")
  end
  for _, key in ipairs({ "test_timeout", "always_main", "big_change_files", "your_turn" }) do
    if data[key] ~= nil then
      lines[#lines + 1] = key .. ": " .. vim.json.encode(data[key])
    end
  end
  return table.concat(lines, "\n")
end

---Options for a project whose settings cannot be used now. No test runs at all:
---a project with its own settings is one where the general rules may be wrong,
---like running on this machine what must run in a container.
function M.block(options, reason)
  local blocked = vim.deepcopy(options)
  blocked.tests, blocked.blocked = {}, reason
  return blocked
end

---The options of the developer with the settings of the project on top.
function M.merge(options, data)
  local merged = vim.deepcopy(options)
  -- Project rules first, so the general ones are still there for other files.
  merged.tests = vim.list_extend(vim.deepcopy(data.tests or {}), merged.tests)
  merged.test_timeout = data.test_timeout or merged.test_timeout
  merged.big_change_files = data.big_change_files or merged.big_change_files
  merged.your_turn = vim.tbl_deep_extend("force", merged.your_turn, data.your_turn or {})
  -- Only more protected paths, never fewer.
  for _, pattern in ipairs(data.always_main or {}) do
    if not vim.list_contains(merged.always_main, pattern) then
      table.insert(merged.always_main, pattern)
    end
  end
  return merged
end

return M
