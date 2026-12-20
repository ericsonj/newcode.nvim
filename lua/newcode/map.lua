-- The map window: the parts of the change and how they connect.
local graph = require("newcode.graph")
local record_mod = require("newcode.record")

local M = {}
local ns = vim.api.nvim_create_namespace("newcode_map")

local words = {
  todo = { "○", "", "NewcodeMuted" },
  understood = { "✓", " understood", "NewcodeDone" },
  skipped = { "○", " skipped", "NewcodeWarn" },
  changed = { "↻", " read again", "NewcodeWarn" },
  fail = { "✗", " checks fail", "NewcodeFail" },
}

---Boxes with the live state of their steps.
local function nodes(S)
  local steps = {}
  for i, page in ipairs(S.pages) do
    if page.step then
      steps[page.step.id] = { step = page.step, number = i - 1, current = i == S.index }
    end
  end
  return vim.tbl_map(function(node)
    local at = steps[node.step]
    if not at then
      return { id = node.id, label = node.label, note = "not changed", dashed = true }
    end
    local word = words[record_mod.look(S.record, at.step)] or words.todo
    local owner = record_mod.owner(S.record, at.step)
    return {
      id = node.id,
      label = node.label,
      note = ("%s %d%s%s"):format(at.current and "▶" or word[1], at.number, word[2], owner and ", " .. owner or ""),
      hl = word[3],
    }
  end, S.story.overview.map.nodes)
end

local function node_by(S, key, value)
  for _, node in ipairs(S.story.overview.map.nodes) do
    if node[key] == value then
      return node
    end
  end
end

function M.is_open(S)
  return S.map ~= nil and vim.api.nvim_win_is_valid(S.map.win)
end

function M.render(S)
  if not M.is_open(S) then
    return
  end
  local map = S.map
  local drawing = graph.render(nodes(S), S.story.overview.map.edges, map.selected)
  map.boxes = drawing.boxes
  vim.bo[map.buf].modifiable = true
  vim.api.nvim_buf_set_lines(map.buf, 0, -1, false, drawing.lines)
  vim.bo[map.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(map.buf, ns, 0, -1)
  for _, mark in ipairs(drawing.marks) do
    vim.api.nvim_buf_set_extmark(map.buf, ns, mark.row, mark.from, { end_col = mark.to, hl_group = mark.hl })
  end
  local box = map.boxes[map.selected]
  vim.api.nvim_win_set_cursor(map.win, { box.row + 1, box.col })
  return drawing
end

---Select the box of the current step. A box without a step stays selected only
---while you look at it.
function M.follow(S)
  local step = S.pages[S.index].step
  if not M.is_open(S) or not step then
    return
  end
  local selected = node_by(S, "id", S.map.selected)
  if selected.step ~= step.id then
    local node = node_by(S, "step", step.id)
    S.map.selected = node and node.id or S.map.selected
  end
end

function M.close(S)
  local map = S.map
  S.map = nil
  if map and vim.api.nvim_win_is_valid(map.win) then
    vim.api.nvim_win_close(map.win, true)
  end
end

---@param actions table show(step_id), open(), close()
function M.open(S, actions)
  local step = S.pages[S.index].step
  local start = step and node_by(S, "step", step.id) or S.story.overview.map.nodes[1]
  local buf = vim.api.nvim_create_buf(false, true)
  local win = vim.api.nvim_open_win(buf, true, { split = "above", win = -1, height = 5 })
  S.map = { win = win, buf = buf, selected = start.id }
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "newcode-map"
  local wo = vim.wo[win][0]
  wo.wrap, wo.number, wo.relativenumber, wo.list, wo.spell = false, false, false, false, false
  wo.signcolumn, wo.foldcolumn, wo.colorcolumn, wo.statuscolumn = "no", "0", "", ""
  wo.cursorline, wo.foldenable, wo.sidescrolloff = false, false, 20
  wo.winbar = "%#NewcodeHeading# Map%#NewcodeMuted#  h j k l move   <cr> open code   q close"
  vim.wo[win].winfixheight = true
  vim.wo[win].winfixbuf = true

  local drawing = M.render(S)
  vim.api.nvim_win_set_height(win, math.min(drawing.height + 1, math.floor(vim.o.lines / 2)))
  vim.api.nvim_win_call(win, function()
    vim.cmd("normal! zb")
  end)

  local function map(lhs, action, desc)
    vim.keymap.set("n", lhs, action, { buffer = buf, nowait = true, desc = desc })
  end
  for lhs, direction in pairs({
    h = "h",
    j = "j",
    k = "k",
    l = "l",
    ["<Left>"] = "h",
    ["<Down>"] = "j",
    ["<Up>"] = "k",
    ["<Right>"] = "l",
  }) do
    map(lhs, function()
      local id = graph.neighbor(S.map.boxes, S.story.overview.map.edges, S.map.selected, direction)
      if id then
        S.map.selected = id
        local node = node_by(S, "id", id)
        if node.step then
          actions.show(node.step)
        else
          M.render(S)
        end
      end
    end, "Move on the map")
  end
  map("<cr>", function()
    if node_by(S, "id", S.map.selected).step then
      actions.open()
    else
      vim.notify("newcode: this part did not change, so it has no step")
    end
  end, "Open the code of this box")
  map("q", actions.close, "Close map")
end

return M
