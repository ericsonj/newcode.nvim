-- Runs programs without blocking Neovim, and never leaves one behind.
local M = {}

local running = {}

local function kill(job)
  running[job] = nil
  -- The whole group: these programs start more processes.
  if not pcall(vim.uv.kill, -job.pid, "sigkill") then
    pcall(job.kill, job, 9)
  end
end

---Stop the programs of one kind ("tests", "agent"), or all of them.
function M.stop(kind)
  for job, its_kind in pairs(running) do
    if not kind or kind == its_kind then
      kill(job)
    end
  end
end

---@param opts table kind, cwd, timeout, stdin?, env?
---@param on_done function ({ code?, stdout, stderr, timed_out?, failed? }) called once
function M.run(cmd, opts, on_done)
  local job, timed_out
  local ok, result = pcall(
    vim.system,
    cmd,
    {
      cwd = opts.cwd,
      text = true,
      detach = true,
      stdin = opts.stdin,
      env = opts.env,
    },
    vim.schedule_wrap(function(res)
      if job then
        running[job] = nil
      end
      on_done({ code = res.code, stdout = res.stdout or "", stderr = res.stderr or "", timed_out = timed_out })
    end)
  )
  if not ok then
    return on_done({ failed = tostring(result), stdout = "", stderr = "" })
  end
  job = result
  running[job] = opts.kind
  vim.defer_fn(function()
    if running[job] then
      timed_out = true
      kill(job)
    end
  end, opts.timeout)
end

return M
