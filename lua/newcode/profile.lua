-- What the developer learned, in all projects. Private: one file on this computer.
local M = {}

function M.file()
  return vim.fs.joinpath(vim.fn.stdpath("data"), "newcode", "profile.json")
end

local function valid(result)
  return type(result) == "table"
    and type(result.key) == "string"
    and type(result.skill) == "string"
    and vim.list_contains({ 1, 2, 3, 4, 5 }, result.level)
    and type(result.score) == "number"
    and result.score >= 0
    and result.score <= 1
end

local function known(value)
  return value == nil
    or (
      type(value) == "table"
      and vim.iter(value):all(function(skill, level)
        return type(skill) == "string" and vim.list_contains({ 1, 2, 3, 4, 5 }, level)
      end)
    )
end

local function cards(value)
  return value == nil
    or (
      vim.islist(value)
      and vim.iter(value):all(function(card)
        return type(card) == "table" and type(card.key) == "string" and type(card.title) == "string"
      end)
    )
end

---@return table? profile { version, results, known?, cards? }
---@return string? error
function M.load()
  local handle = io.open(M.file(), "rb")
  if not handle then
    return { version = 1, results = {} }
  end
  local text = handle:read("*a")
  handle:close()
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  local fine = ok
    and type(data) == "table"
    and type(data.results) == "table"
    and vim.iter(data.results):all(valid)
    and known(data.known)
    and cards(data.cards)
  if not fine then
    return nil, "your rating is not saved, because this file is damaged: " .. M.file()
  end
  return data
end

local function save(profile)
  local path = M.file()
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  -- Write to another file first, so a crash never leaves half a profile.
  local tmp = path .. ".tmp"
  local handle, err = io.open(tmp, "wb")
  if not handle then
    return nil, err
  end
  handle:write(vim.json.encode(profile, { indent = "  ", sort_keys = true }), "\n")
  handle:close()
  local ok, rename_err = vim.uv.fs_rename(tmp, path)
  return ok and profile or nil, rename_err
end

---Save a result. The same exercise counts once: only a better result replaces the old
---one, in the same place. It reads the file again, because another Neovim can be open.
function M.put(result)
  local profile, err = M.load()
  if not profile then
    return nil, err
  end
  for i, old in ipairs(profile.results) do
    if old.key == result.key then
      local better = result.score > old.score or (old.skipped and not result.skipped)
      -- The story changed the kind or the level of the exercise, or an older version
      -- of the plugin saved it wrong: the old result is not about this exercise.
      local other = result.skill ~= old.skill or result.level ~= old.level
      if not better and not other then
        return profile
      end
      profile.results[i] = result
      return save(profile)
    end
  end
  table.insert(profile.results, result)
  return save(profile)
end

---Put an open card in the collection, once. It stays there after the story is gone.
function M.add_card(card)
  local profile, err = M.load()
  if not profile then
    return nil, err
  end
  profile.cards = profile.cards or {}
  for _, old in ipairs(profile.cards) do
    if old.key == card.key then
      return profile
    end
  end
  table.insert(profile.cards, card)
  return save(profile)
end

---Save when a card of the collection comes back again.
function M.update_card(key, changes)
  local profile, err = M.load()
  if not profile then
    return nil, err
  end
  for _, card in ipairs(profile.cards or {}) do
    if card.key == key then
      for name, value in pairs(changes) do
        card[name] = value
      end
      return save(profile)
    end
  end
  return profile
end

---Save how well the developer knows a skill before the first exercise. The results
---move the level later. You can change it: everything is calculated again.
function M.know(skill, level)
  local profile, err = M.load()
  if not profile then
    return nil, err
  end
  profile.known = profile.known or {}
  profile.known[skill] = level
  return save(profile)
end

---Forget a result, for example when the AI compared the answer badly.
function M.drop(key)
  local profile, err = M.load()
  if not profile then
    return nil, err
  end
  local count = #profile.results
  profile.results = vim.tbl_filter(function(result)
    return result.key ~= key
  end, profile.results)
  if #profile.results == count then
    return profile
  end
  return save(profile)
end

return M
