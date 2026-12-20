-- Draws boxes and arrows with text. Pure: it knows nothing about stories.
--
-- 1. Each box gets a column: one more than the deepest box that points to it.
-- 2. Boxes are sorted inside their column, close to the boxes they connect to.
-- 3. Lines run in the space between columns. Each start has its own lane.
local M = {}

local N, E, S, W = 1, 2, 4, 8
local lines_of = {
  [0] = " ",
  "│",
  "─",
  "└",
  "│",
  "│",
  "┌",
  "├",
  "─",
  "┘",
  "─",
  "┴",
  "┐",
  "┤",
  "┬",
  "┼",
}
local BOX = 4 -- rows: border, label, note, border
local MAX_TEXT = 30

local function clean(text)
  text = text:gsub("%c", " ")
  if vim.fn.strdisplaywidth(text) <= MAX_TEXT then
    return text
  end
  while vim.fn.strdisplaywidth(text) > MAX_TEXT - 1 do
    text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1)
  end
  return text .. "…"
end

---Unique edges between known boxes. An edge that closes a circle is turned
---around for the layout, and drawn with its arrow at the other end.
local function prepare(nodes, edges)
  local by_id, seen, list, next_of = {}, {}, {}, {}
  for _, node in ipairs(nodes) do
    by_id[node.id], next_of[node.id] = node, {}
  end
  for _, edge in ipairs(edges) do
    local from, to = edge[1], edge[2]
    local key = tostring(from) .. "\0" .. tostring(to)
    if by_id[from] and by_id[to] and from ~= to and not seen[key] then
      seen[key] = true
      local item = { from = from, to = to }
      list[#list + 1] = item
      table.insert(next_of[from], item)
    end
  end
  local state = {}
  local function visit(id)
    state[id] = "open"
    for _, edge in ipairs(next_of[id]) do
      if state[edge.to] == "open" then
        edge.back = true
      elseif not state[edge.to] then
        visit(edge.to)
      end
    end
    state[id] = "done"
  end
  for _, node in ipairs(nodes) do
    if not state[node.id] then
      visit(node.id)
    end
  end
  for _, edge in ipairs(list) do
    if edge.back then
      edge.from, edge.to = edge.to, edge.from
    end
  end
  return list
end

local function columns(nodes, edges)
  local into, out, column = {}, {}, {}
  for _, node in ipairs(nodes) do
    into[node.id], out[node.id] = {}, {}
  end
  for _, edge in ipairs(edges) do
    table.insert(into[edge.to], edge.from)
    table.insert(out[edge.from], edge.to)
  end
  local function depth(id)
    if not column[id] then
      local max = 0
      for _, from in ipairs(into[id]) do
        max = math.max(max, depth(from) + 1)
      end
      column[id] = max
    end
    return column[id]
  end
  for _, node in ipairs(nodes) do
    depth(node.id)
  end
  -- A box that nothing points to sits just before the first box it points to.
  for _, node in ipairs(nodes) do
    if #into[node.id] == 0 and #out[node.id] > 0 then
      local min = math.huge
      for _, to in ipairs(out[node.id]) do
        min = math.min(min, column[to])
      end
      column[node.id] = min - 1
    end
  end
  return column
end

---Sort each column by the average place of the neighbors, to avoid crossings.
local function sort_columns(cols, links)
  local function place(cols_at, item)
    local col = cols_at[item.column]
    for i, other in ipairs(col) do
      if other == item then
        return i / (#col + 1)
      end
    end
  end
  for pass = 1, 4 do
    local side = pass % 2 == 1 and "left" or "right"
    for step = 1, #cols do
      local c = side == "left" and step or #cols + 1 - step
      local weight, order = {}, {}
      for i, item in ipairs(cols[c]) do
        local sum, count = 0, 0
        for _, link in ipairs(links) do
          local near = side == "left" and link.to == item and link.from
            or side == "right" and link.from == item and link.to
          if near then
            sum, count = sum + place(cols, near), count + 1
          end
        end
        weight[item], order[item] = count > 0 and sum / count or place(cols, item), i
      end
      table.sort(cols[c], function(a, b)
        if math.abs(weight[a] - weight[b]) > 1e-9 then
          return weight[a] < weight[b]
        end
        return order[a] < order[b]
      end)
    end
  end
end

---Lane for each start of a line. A line that arrives at the row of another
---start must turn after that start has left the row, or they look connected.
local function lanes(links)
  local starts, after, seen = {}, {}, {}
  for _, link in ipairs(links) do
    if link.from.row ~= link.to.row and not seen[link.from] then
      seen[link.from] = true
      starts[#starts + 1] = link.from
    end
  end
  table.sort(starts, function(a, b)
    return a.row < b.row
  end)
  for _, start in ipairs(starts) do
    after[start] = {}
    for _, link in ipairs(links) do
      for _, other in ipairs(starts) do
        if link.from == start and other ~= start and link.to.row == other.row then
          table.insert(after[start], other)
        end
      end
    end
  end
  local lane, count, busy = {}, 0, {}
  local function assign(start)
    if lane[start] or busy[start] then
      return
    end
    busy[start] = true
    for _, other in ipairs(after[start]) do
      assign(other)
    end
    count = count + 1
    lane[start] = count
  end
  for _, start in ipairs(starts) do
    assign(start)
  end
  return lane, count
end

---@param nodes table[] { id, label, note, hl?, dashed? }
---@param edges table[] { from, to }
---@param selected any id of the selected box
---@return table { lines, marks, boxes, width, height }
function M.render(nodes, edges, selected)
  edges = prepare(nodes, edges)
  local column = columns(nodes, edges)

  -- Boxes, and an empty place in every column that a long line passes.
  local cols, boxes, links = {}, {}, {}
  local function add(item, c)
    item.column = c + 1
    for i = #cols + 1, c + 1 do
      cols[i] = {}
    end
    table.insert(cols[c + 1], item)
    return item
  end
  for _, node in ipairs(nodes) do
    local label, note = clean(node.label), clean(node.note or "")
    local width = math.max(vim.fn.strdisplaywidth(label), vim.fn.strdisplaywidth(note)) + 4
    boxes[node.id] =
      add({ id = node.id, node = node, label = label, note = note, width = width, height = BOX }, column[node.id])
  end
  for _, edge in ipairs(edges) do
    local from, to = boxes[edge.from], boxes[edge.to]
    for c = column[edge.from] + 1, column[edge.to] do
      local item = c == column[edge.to] and to or add({ width = 1, height = 1 }, c)
      links[#links + 1] = {
        from = from,
        to = item,
        owner = edge.back and edge.to or edge.from,
        head = item == to and not edge.back,
        tail = edge.back and from.id ~= nil,
      }
      from = item
    end
  end
  for i = 1, #cols do
    cols[i] = cols[i] or {}
  end
  sort_columns(cols, links)

  -- Places.
  local height = 0
  for _, col in ipairs(cols) do
    col.height, col.width = 0, 1
    for _, item in ipairs(col) do
      col.height, col.width = col.height + item.height, math.max(col.width, item.width)
    end
    height = math.max(height, col.height)
  end
  for _, col in ipairs(cols) do
    local y = math.floor((height - col.height) / 2)
    for _, item in ipairs(col) do
      item.y, item.row = y, item.height == BOX and y + 1 or y
      y = y + item.height
    end
  end
  local x = 0
  for c, col in ipairs(cols) do
    col.x = x
    for _, item in ipairs(col) do
      item.x = x
    end
    local here = vim.tbl_filter(function(link)
      return link.from.column == c
    end, links)
    col.links = here
    local count
    col.lanes, count = lanes(here)
    x = x + col.width + (c < #cols and math.max(5, count * 2 + 4) or 0)
  end
  local width = x

  -- Lines. A cell remembers who drew on it, to tell a crossing from a corner.
  local wires, grid = {}, {}
  for y = 0, height - 1 do
    wires[y], grid[y] = {}, {}
  end
  local function wire(at_x, at_y, mask, link)
    local cell = wires[at_y][at_x] or { masks = {} }
    wires[at_y][at_x] = cell
    cell.masks[link.from] = bit.bor(cell.masks[link.from] or 0, mask)
    cell.current = cell.current or link.owner == selected
  end
  local function across(from_x, to_x, y, link)
    for i = from_x, to_x do
      wire(i, y, bit.bor(E, W), link)
    end
  end
  for c, col in ipairs(cols) do
    for _, link in ipairs(col.links) do
      local from, to = link.from, link.to
      local first, last = col.x + col.width, cols[c + 1].x - 1
      if from.row == to.row then
        across(first, last, from.row, link)
      else
        local lane = first + col.lanes[from] * 2 - 1
        local down = to.row > from.row
        across(first, lane - 1, from.row, link)
        wire(lane, from.row, bit.bor(W, down and S or N), link)
        for y = math.min(from.row, to.row) + 1, math.max(from.row, to.row) - 1 do
          wire(lane, y, bit.bor(N, S), link)
        end
        wire(lane, to.row, bit.bor(down and N or S, E), link)
        across(lane + 1, last, to.row, link)
      end
      if link.head then
        wires[to.row][last].char = "▶"
      else
        -- The line goes on through the column of the empty place.
        if not to.id then
          across(to.x, to.x + cols[c + 1].width - 1, to.row, link)
        end
      end
      if link.tail then
        wires[from.row][first].char = "◀"
      end
    end
  end
  for y, row in pairs(wires) do
    for at_x, cell in pairs(row) do
      local all, upright, flat = 0, false, false
      for _, mask in pairs(cell.masks) do
        all = bit.bor(all, mask)
        upright, flat = upright or mask == bit.bor(N, S), flat or mask == bit.bor(E, W)
      end
      local crossing = all == 15 and upright and flat and vim.tbl_count(cell.masks) == 2
      grid[y][at_x] = {
        cell.char or (crossing and "│" or lines_of[all]),
        cell.current and "NewcodeCurrent" or "NewcodeMuted",
      }
    end
  end

  -- Boxes.
  local function put(at_x, y, text, hl)
    for _, char in ipairs(vim.fn.split(text, "\\zs")) do
      local cells = vim.fn.strdisplaywidth(char)
      if cells == 0 and grid[y][at_x - 1] then
        grid[y][at_x - 1][1] = grid[y][at_x - 1][1] .. char
      else
        grid[y][at_x] = { char, hl }
        for i = 1, cells - 1 do
          grid[y][at_x + i] = { "", hl }
        end
        at_x = at_x + cells
      end
    end
  end
  for _, box in pairs(boxes) do
    local w, node, on = cols[box.column].width, box.node, box.id == selected
    local b = on and { "┏", "━", "┓", "┃", "┗", "┛" }
      or node.dashed and { "┌", "╌", "┐", "┆", "└", "┘" }
      or { "╭", "─", "╮", "│", "╰", "╯" }
    local border = on and "NewcodeCurrent" or node.hl or "NewcodeMuted"
    put(box.x, box.y, b[1] .. b[2]:rep(w - 2) .. b[3], border)
    put(box.x, box.y + 3, b[5] .. b[2]:rep(w - 2) .. b[6], border)
    for i, text in ipairs({ box.label, box.note }) do
      local y = box.y + i
      put(box.x, y, b[4] .. (" "):rep(w - 2) .. b[4], border)
      put(box.x + 2, y, text, i == 1 and (on and "NewcodeStrong" or "NewcodeText") or node.hl or "NewcodeMuted")
    end
  end

  -- Text and colors.
  local out = { lines = {}, marks = {}, boxes = {}, width = width, height = height }
  local starts = {}
  for id, box in pairs(boxes) do
    out.boxes[id] = { row = box.row, column = box.column }
    starts[box.row] = starts[box.row] or {}
    starts[box.row][box.x + 2] = id
  end
  for y = 0, height - 1 do
    local line, run = "", nil
    for at_x = 0, width - 1 do
      local cell = grid[y][at_x] or { " " }
      if starts[y] and starts[y][at_x] then
        out.boxes[starts[y][at_x]].col = #line
      end
      if run and run.hl == cell[2] then
        run.to = #line + #cell[1]
      else
        run = { row = y, from = #line, to = #line + #cell[1], hl = cell[2] }
        out.marks[#out.marks + 1] = run
      end
      line = line .. cell[1]
    end
    out.lines[y + 1] = line
  end
  out.marks = vim.tbl_filter(function(mark)
    return mark.hl ~= nil
  end, out.marks)
  return out
end

---Nearest box in a direction: "h", "j", "k" or "l".
function M.neighbor(boxes, edges, id, direction)
  local from = boxes[id]
  if not from then
    return nil
  end
  local linked = {}
  for _, edge in ipairs(edges) do
    if edge[1] == id then
      linked[edge[2]] = true
    elseif edge[2] == id then
      linked[edge[1]] = true
    end
  end
  local best, best_score
  for other, box in pairs(boxes) do
    local dx, dy = box.column - from.column, box.row - from.row
    local score
    if direction == "j" or direction == "k" then
      local ahead = direction == "j" and dy or -dy
      score = dx == 0 and ahead > 0 and ahead or nil
    else
      local ahead = direction == "l" and dx or -dx
      score = ahead > 0 and ahead * 10000 + (linked[other] and 0 or 5000) + math.abs(dy) or nil
    end
    -- Same distance: the upper box, so the result is always the same.
    if score and (not best or score < best_score or (score == best_score and box.row < boxes[best].row)) then
      best, best_score = other, score
    end
  end
  return best
end

return M
