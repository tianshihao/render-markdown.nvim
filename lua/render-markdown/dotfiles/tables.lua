-- Map standalone Markdown pipe tables onto the original VS Code document.
-- All input offsets are UTF-8 bytes. Cell ranges sent to VS Code are UTF-16.
local M = {}
local query
local max_columns = 32
local kinds = { pipe_table_header = "head", pipe_table_delimiter_row = "rule", pipe_table_row = "body" }

-- Some Markdown parser versions report a bare pipe in an empty cell (a||b)
-- as an error node. Recover only literal separators, never arbitrary errors.
local function separators(node, line, pipes)
  local row, a, last, b = node:range()
  if row ~= last or b <= a or not line:sub(a + 1, b):match("^|+$") then return false end
  if #pipes + b - a > max_columns + 1 then return false end
  for i = a, b - 1 do pipes[#pipes + 1] = i end
  return true
end

local function cells(node, line, pipes, align)
  -- Only direct separators split cells. In particular, an escaped pipe in
  -- a link, code span or other inline text belongs to the surrounding cell.
  for child in node:iter_children() do
    local kind = child:type()
    if kind == "|" or kind == "ERROR" then
      if not separators(child, line, pipes) then return end
    elseif child:has_error() or child:missing() then
      -- A compact trailing empty cell can contain a zero-width missing node.
      local _, a, _, b = child:range()
      if kind ~= "pipe_table_cell" or a ~= b then return end
    end
  end
  if #pipes == 0 then return end
  if line:sub(1, pipes[1]):find("%S") then table.insert(pipes, 1, -1) end
  if line:sub(pipes[#pipes] + 2):find("%S") then pipes[#pipes + 1] = #line end
  if #pipes < 2 or #pipes > max_columns + 1 then return end

  local result = {}
  for i = 1, #pipes - 1 do
    local start, stop = pipes[i] + 1, pipes[i + 1]
    local text = line:sub(start + 1, stop)
    local a = start + text:match("^%s*()") - 1
    local b = start + (text:match("^.*%S()") or (#text + 1)) - 1
    if align then
      local rule = line:sub(a + 1, b)
      if not rule:match("^:?-+:?$") then return end
      local right = rule:sub(-1) == ":"
      align[i] = right and (rule:sub(1, 1) == ":" and "center" or "right") or "left"
    end
    result[i] = { vim.str_utfindex(line, "utf-16", a), vim.str_utfindex(line, "utf-16", b) }
  end
  return result
end

local function parse(buf, node)
  local parent = node:parent()
  while parent do
    if parent:type() ~= "section" and parent:type() ~= "document" then return end
    parent = parent:parent()
  end
  -- Use complete tables so column widths do not shift during scrolling.
  -- Keep exceptionally large blocks as source rather than sending them on
  -- every edit or scroll event.
  local first, _, from, last, col, to = node:range(true)
  if col > 0 then last = last + 1 end
  if last - first > 512 or to - from > 128 * 1024 then return end
  local lines = vim.api.nvim_buf_get_lines(buf, first, last, false)
  local rows, align, pipes = {}, {}, {}
  for child in node:iter_children() do
    local row, _, finish = child:range()
    local line = lines[row - first + 1]
    if not line or row ~= finish or row ~= first + #rows then return end
    if child:type() == "ERROR" then
      -- An empty first cell can place its opening pipe just before the row.
      if not separators(child, line, pipes) then return end
    else
      local kind = kinds[child:type()]
      if kind ~= (#rows == 0 and "head" or #rows == 1 and "rule" or "body") then return end
      local spans = cells(child, line, pipes, kind == "rule" and align or nil)
      if not spans or (#rows > 0 and #spans ~= #rows[1].cells) then return end
      rows[#rows + 1] = { row = row, kind = kind, cells = spans }
      pipes = {}
    end
  end
  if #rows >= 2 and #rows == #lines then return { align = align, rows = rows } end
end

function M.collect(ctx, first, last)
  query = query or vim.treesitter.query.parse("markdown", "(pipe_table) @table")
  local tables = {}
  for _, node in query:iter_captures(ctx.root, ctx.buf, first, last + 1) do
    local result = parse(ctx.buf, node)
    if result then tables[#tables + 1] = result end
  end
  return tables
end

-- A cell is displayed by a single VS Code attachment. Resolve concealed
-- markup before measuring it (especially link targets and code delimiters).
local function display(row, first, last)
  -- Inline and syntax handlers can conceal overlapping spans. Slice from
  -- the unmodified line so no marker can remove the same bytes twice.
  local parts, cursor = {}, first
  for _, span in ipairs(row.hidden) do
    local a, b = span[1], span[2]
    if a >= last then break end
    if a > cursor then parts[#parts + 1] = row.line:sub(cursor + 1, a) end
    cursor = math.max(cursor, b)
  end
  if cursor < last then parts[#parts + 1] = row.line:sub(cursor + 1, last) end
  local text = table.concat(parts):gsub("\\|", "|"):gsub("\t", "  ")
  local result = { text = text, width = vim.fn.strdisplaywidth(text) }
  for _, mark in ipairs(row.styles) do
    if mark[1] <= first and mark[2] >= last then
      local style = mark[3]
      result.color = style.color or result.color
      result.fontWeight = style.fontWeight or result.fontWeight
      result.fontStyle = style.fontStyle or result.fontStyle
    end
  end
  return result
end

function M.prepare(view)
  if #view.tables == 0 then return end
  local rows = {}
  for _, block in ipairs(view.tables) do
    for _, entry in ipairs(block.rows) do
      local line = vim.api.nvim_buf_get_lines(view.buf, entry.row, entry.row + 1, false)[1]
      rows[entry.row] = { line = line, hidden = {}, styles = {} }
    end
  end
  local function byte(row, col)
    return vim.str_byteindex(row.line, "utf-16", col, false)
  end
  -- Keep the original text for selection, editing and wrapping. Applying
  -- the ordinary inline replacements too would duplicate the cell contents.
  view.hidden = vim.tbl_filter(function(span)
    local row = rows[span[1]]
    if not row then return true end
    table.insert(row.hidden, { byte(row, span[2]), byte(row, span[3]) })
    return false
  end, view.hidden)
  view.inserts = vim.tbl_filter(function(item) return not rows[item[1]] end, view.inserts)
  if view.links then view.links = vim.tbl_filter(function(item) return not rows[item[1]] end, view.links) end
  for _, group in ipairs(view.groups) do
    group.ranges = vim.tbl_filter(function(range)
      local row = rows[range[1]]
      if not row or range[1] ~= range[3] then return true end
      table.insert(row.styles, { byte(row, range[2]), byte(row, range[4]), group.style })
      return false
    end, group.ranges)
  end
  for _, block in ipairs(view.tables) do
    for _, entry in ipairs(block.rows) do
      local row = rows[entry.row]
      table.sort(row.hidden, function(a, b) return a[1] < b[1] end)
      for i, cell in ipairs(entry.cells) do
        entry.cells[i] = display(row, byte(row, cell[1]), byte(row, cell[2]))
      end
    end
  end
end

return M
