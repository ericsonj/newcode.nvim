-- A small place to write, below the story. <cr> sends.
local M = {}

function M.close(S)
  local input = S.input
  S.input = nil
  if input and vim.api.nvim_win_is_valid(input.win) then
    vim.api.nvim_win_close(input.win, true)
  end
end

---@param opts table title, text?, empty? (an empty text is fine), on_send(text)
function M.open(S, opts)
  M.close(S)
  local back = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "newcode-input"
  -- Completion would take <cr>.
  vim.b[buf].completion = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(opts.text or "", "\n", { plain = true }))
  local win = vim.api.nvim_open_win(buf, true, { split = "below", win = S.panel_win, height = 6 })
  S.input = { win = win, buf = buf }
  local wo = vim.wo[win][0]
  wo.wrap, wo.linebreak, wo.number, wo.relativenumber, wo.spell = true, true, false, false, false
  wo.signcolumn, wo.foldcolumn, wo.statuscolumn, wo.colorcolumn = "no", "0", "", ""
  wo.winbar = ("%%#NewcodeHeading# %s%%#NewcodeMuted#  <cr> send   q close"):format(opts.title:gsub("%%", "%%%%"))
  vim.wo[win].winfixheight = true
  vim.wo[win].winfixbuf = true

  local function leave()
    vim.cmd.stopinsert()
    M.close(S)
    if vim.api.nvim_win_is_valid(back) then
      vim.api.nvim_set_current_win(back)
    end
  end
  local function send()
    local text = vim.trim(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
    if text == "" and not opts.empty then
      return
    end
    leave()
    opts.on_send(text)
  end
  vim.keymap.set({ "n", "i" }, "<cr>", send, { buffer = buf, nowait = true, desc = "Send" })
  vim.keymap.set("n", "q", leave, { buffer = buf, nowait = true, desc = "Close without sending" })
  vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(buf), 0 })
  vim.cmd("startinsert!")
end

return M
