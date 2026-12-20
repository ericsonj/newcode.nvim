-- Everything that touches git or reads files of the repository.
local M = {}

local function run(root, args)
  local res = vim.system(vim.list_extend({ "git", "-C", root }, args)):wait()
  if res.code ~= 0 then
    return nil, vim.trim(res.stderr or "")
  end
  return res.stdout or ""
end

---Split text into lines without line endings (LF or CRLF).
function M.split(text)
  if text == "" then
    return {}
  end
  local lines = vim.split(text, "\n", { plain = true })
  if lines[#lines] == "" then
    table.remove(lines)
  end
  for i, line in ipairs(lines) do
    lines[i] = line:gsub("\r$", "")
  end
  return lines
end

---Full path of a story file, or nil if it is outside the repository.
---The story is written by an AI, so its paths are not trusted.
function M.path(root, file)
  if file == "" or file:sub(1, 1) == "/" or file:find("\\", 1, true) or file:match("^%a:") then
    return nil
  end
  for part in vim.gsplit(file, "/", { plain = true }) do
    if part == ".." or part == ".git" then
      return nil
    end
  end
  local path = vim.fs.joinpath(root, file)
  local real, real_root = vim.uv.fs_realpath(path), vim.uv.fs_realpath(root)
  -- A link inside the repository can still point outside of it.
  if real and not vim.startswith(real, real_root .. "/") then
    return nil
  end
  return path
end

function M.has_commit(root, commit)
  return run(root, { "cat-file", "-e", commit .. "^{commit}" }) ~= nil
end

---Content of a file in the base commit, or nil if it did not exist.
function M.base_text(root, base, file)
  return (run(root, { "cat-file", "blob", base .. ":" .. file }))
end

---Content of a file on disk, or nil if it does not exist.
function M.disk_text(root, file)
  local path = M.path(root, file)
  local handle = path and io.open(path, "rb")
  if not handle then
    return nil
  end
  local text = handle:read("*a")
  handle:close()
  return text
end

---Files that differ from the base commit, untracked files included.
function M.changed_files(root, base)
  local out, err = run(root, { "diff", "--name-status", "-z", "--no-renames", "--no-ext-diff", base, "--" })
  if not out then
    return nil, err
  end
  local files = {}
  local parts = vim.split(out, "\0", { plain = true, trimempty = true })
  for i = 2, #parts, 2 do
    files[#files + 1] = parts[i]
  end
  out, err = run(root, { "ls-files", "-z", "--others", "--exclude-standard" })
  if not out then
    return nil, err
  end
  vim.list_extend(files, vim.split(out, "\0", { plain = true, trimempty = true }))
  return vim.tbl_filter(function(file)
    return not vim.startswith(file, ".newcode/")
  end, files)
end

---Text of the diff of some files, cut after a number of bytes.
function M.diff(root, base, files, max)
  if #files == 0 then
    return ""
  end
  local args = { "--literal-pathspecs", "diff", "--no-color", "--no-ext-diff", base, "--" }
  local out = run(root, vim.list_extend(args, files)) or ""
  return #out > max and out:sub(1, max) .. "\n(cut)" or out
end

---Stage files, deleted ones included.
function M.stage(root, files)
  local out, err = run(root, vim.list_extend({ "--literal-pathspecs", "add", "-A", "--" }, files))
  return out ~= nil, err
end

---Changed blocks as { old_start, old_count, new_start, new_count }.
---With ignore_spaces, like `git diff -w`: a line is the same if only its spaces changed.
function M.hunks(old, new, ignore_spaces)
  local function join(lines)
    return #lines == 0 and "" or table.concat(lines, "\n") .. "\n"
  end
  local diff = vim.text and vim.text.diff or vim.diff
  return diff(join(old), join(new), { result_type = "indices", ignore_whitespace = ignore_spaces or false })
end

---Keep .newcode/ out of git, only on this machine. No file of the team changes.
function M.exclude(root)
  if run(root, { "check-ignore", "-q", ".newcode/story" }) then
    return true
  end
  local out, err = run(root, { "rev-parse", "--git-path", "info/exclude" })
  if not out then
    return false, err
  end
  local path = vim.trim(out)
  if path:sub(1, 1) ~= "/" then
    path = vim.fs.joinpath(root, path)
  end
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local old = io.open(path, "rb")
  local text = old and old:read("*a") or ""
  if old then
    old:close()
  end
  local handle, open_err = io.open(path, "ab")
  if not handle then
    return false, open_err
  end
  handle:write((text ~= "" and text:sub(-1) ~= "\n") and "\n" or "", ".newcode/\n")
  handle:close()
  return true
end

return M
