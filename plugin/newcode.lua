if vim.g.loaded_newcode then
  return
end
vim.g.loaded_newcode = true

local actions = {
  "toggle",
  "open",
  "close",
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
  "check",
  "setup",
  "approve",
  "learn",
  "fast",
  "progress",
}

vim.api.nvim_create_user_command("Newcode", function(cmd)
  local action = cmd.args == "" and "toggle" or cmd.args
  if not vim.list_contains(actions, action) then
    vim.notify("newcode: unknown action: " .. action, vim.log.levels.ERROR)
    return
  end
  -- setup() is the function for your config, so the command has another name there.
  local names = { setup = "setup_project", fast = "read_fast" }
  require("newcode")[names[action] or action]()
end, {
  nargs = "?",
  desc = "Read an AI change as a story",
  complete = function(lead)
    return vim.tbl_filter(function(a)
      return vim.startswith(a, lead)
    end, actions)
  end,
})
