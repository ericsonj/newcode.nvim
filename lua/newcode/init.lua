local M = {}

function M.setup(opts)
  local config = require("newcode.config")
  config.setup(opts)
  config.export()
end

local function notify(text, level)
  vim.notify("newcode: " .. text, level or vim.log.levels.INFO)
end

---Stories of a repository, newest first.
local function find_stories(root)
  local list = {}
  local base = vim.fs.joinpath(root, ".newcode")
  for name, kind in vim.fs.dir(base) do
    local path = vim.fs.joinpath(base, name, "story.json")
    local stat = kind == "directory" and vim.uv.fs_stat(path)
    if stat then
      list[#list + 1] = { name = name, dir = vim.fs.joinpath(base, name), path = path, time = stat.mtime.sec }
    end
  end
  table.sort(list, function(a, b)
    return a.time == b.time and a.name < b.name or a.time > b.time
  end)
  return list
end

---A story and its record, as a session shows them. It only reads.
---@return table? story
---@return table? record nil when the story or the record is broken
local function read(item)
  local story = require("newcode.story").load(item.path)
  local record = story and require("newcode.record").load(vim.fs.joinpath(item.dir, "record.json"), story)
  if record then
    -- A swap changes which steps need checks, so it changes what is understood.
    require("newcode.swap").apply(story, record)
    require("newcode.mode").apply(story, record.mode)
  end
  return story, record
end

---Title, status and folder of a story, for the list. It only reads.
---A broken story stays in the list, because opening it says what is wrong.
local function describe(item)
  local story, record = read(item)
  local status = "cannot be opened"
  if record then
    status = require("newcode.record").status(record, require("newcode.story").steps(story))
  end
  -- An AI writes the title. A line break in it would break the list.
  local title = story and vim.trim((story.title:gsub("%c+", " "))) or ""
  return table.concat(title ~= "" and { title, status, item.name } or { item.name, status }, " · ")
end

local function open_story(root, item)
  require("newcode.setup").enter(root, true)
  local options = require("newcode.config").options
  local git = require("newcode.git")
  local check = require("newcode.check")

  local story, errors = require("newcode.story").load(item.path)
  if not story then
    return notify(("%s cannot be shown:\n- %s"):format(item.path, table.concat(errors, "\n- ")), vim.log.levels.ERROR)
  end
  if not git.has_commit(root, story.base) then
    return notify(("the base commit %s is not in this repository"):format(story.base), vim.log.levels.ERROR)
  end
  local record, record_err = require("newcode.record").load(vim.fs.joinpath(item.dir, "record.json"), story)
  if not record then
    return notify(record_err, vim.log.levels.ERROR)
  end
  require("newcode.swap").apply(story, record)
  require("newcode.mode").apply(story, record.mode)
  if options.record == "private" then
    local ok, err = git.exclude(root)
    if not ok then
      notify("cannot keep .newcode/ out of git: " .. tostring(err), vim.log.levels.WARN)
    end
  end
  local cache = {}
  local source, err = check.source(root, story.base, cache)
  if not source then
    return notify(tostring(err), vim.log.levels.ERROR)
  end
  local problems, only_spaces = check.run(story, source, options)
  require("newcode.view").open({
    root = root,
    dir = item.dir,
    story = story,
    record = record,
    source = source,
    base_cache = cache,
    problems = problems,
    only_spaces = only_spaces,
  })
end

local function find_root()
  local root = vim.fs.root(0, ".git") or vim.fs.root(vim.fn.getcwd(), ".git")
  if not root then
    notify("not inside a git repository", vim.log.levels.WARN)
  end
  return root
end

---Show a prompt for an AI agent that writes the settings of this project.
function M.setup_project()
  local root = find_root()
  if root then
    require("newcode.setup").show(root)
  end
end

---Ask again to allow the settings of this project.
function M.approve()
  local root = find_root()
  if not root then
    return
  elseif not vim.uv.fs_stat(require("newcode.project").file(root)) then
    return notify("this project has no .newcode/config.json. See :Newcode setup")
  end
  local view = require("newcode.view")
  local open = view.is_open()
  require("newcode.setup").enter(root, true)
  if open then
    view.check_again()
  else
    require("newcode.config").options = require("newcode.config").user
  end
end

function M.open()
  local root = find_root()
  if not root then
    return
  end
  local stories = find_stories(root)
  if #stories == 0 then
    return notify("no story found in " .. vim.fs.joinpath(root, ".newcode"), vim.log.levels.WARN)
  end
  if #stories == 1 then
    return open_story(root, stories[1])
  end
  -- Once for each story: a picker can ask for the text again on every key.
  for _, item in ipairs(stories) do
    item.label = describe(item)
  end
  vim.ui.select(stories, {
    prompt = "Story",
    format_item = function(item)
      return item.label
    end,
  }, function(item)
    if item then
      open_story(root, item)
    end
  end)
end

function M.close()
  require("newcode.view").close()
end

function M.toggle()
  if require("newcode.view").is_open() then
    M.close()
  else
    M.open()
  end
end

for _, action in ipairs({
  "next",
  "prev",
  "done",
  "skip",
  "undo",
  "map",
  "help",
  "ask",
  "reply",
  "compare",
  "swap",
  "learn",
  "read_fast",
}) do
  M[action] = function()
    local view = require("newcode.view")
    if not view.is_open() then
      return notify("no story is open", vim.log.levels.WARN)
    end
    view[action]()
  end
end

---Your skills, your cards, and what you did in this project. Also without a story.
function M.progress()
  local saved, err = nil, "The rating is off: game = false."
  if require("newcode.config").options.game ~= false then
    saved, err = require("newcode.profile").load()
  end
  -- Outside a repository there is no project, but your skills are still there.
  local root = vim.fs.root(0, ".git") or vim.fs.root(vim.fn.getcwd(), ".git")
  local stories = {}
  for _, item in ipairs(root and find_stories(root) or {}) do
    local story, record = read(item)
    if record then
      stories[#stories + 1] = { story = story, record = record }
    end
  end
  local page = require("newcode.progress").build({
    profile = saved,
    error = err,
    root = root,
    stories = stories,
    today = os.date("%Y-%m-%d"),
  })
  require("newcode.view").progress(page)
end

---Compare the story with the change again and list the problems.
function M.check()
  local view = require("newcode.view")
  if not view.is_open() then
    return notify("no story is open", vim.log.levels.WARN)
  end
  view.check()
end

return M
