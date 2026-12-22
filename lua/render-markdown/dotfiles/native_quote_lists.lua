-- Dotted outline labels are plain Markdown, not list markers. Indent
-- their rendered label only when they belong to a real ordered quote item.
local M = { extends = true }
local query

local function quote(node)
  local scope, depth = nil, 0
  while node do
    if node:type() == "block_quote" then
      scope = scope or node:id()
      depth = depth + 1
    end
    node = node:parent()
  end
  return scope, depth
end

local function body_start(line, depth)
  local pos = 1
  for _ = 1, depth do
    local _, stop = line:find("^[ \t]*>", pos)
    if not stop then return end
    pos = stop + 1
  end
  return line:match("^[ \t]*()", pos)
end

function M.parse(ctx)
  local marks = require("render-markdown.dotfiles.heading_details").parse(ctx)
  query = query or vim.treesitter.query.parse("markdown", [[
    (inline) @text
    (list_item [
      (list_marker_plus) (list_marker_minus) (list_marker_star)
      (list_marker_dot) (list_marker_parenthesis)
    ] @marker)
  ]])
  local rows = {}
  local function entry(row)
    rows[row] = rows[row] or {}
    return rows[row]
  end
  for id, node in query:iter_captures(ctx.root, ctx.buf) do
    local scope, depth = quote(node)
    if scope then
      local row, col, last, stop = node:range()
      if query.captures[id] == "marker" and row == last then
        entry(row).marker = { col, stop, scope }
      elseif query.captures[id] == "text" then
        for r = row, stop == 0 and last - 1 or last do
          entry(r).text = { scope, depth }
        end
      end
    end
  end

  local ordered, previous = {}, nil
  local lines = vim.api.nvim_buf_get_lines(ctx.buf, 0, -1, false)
  for _, row in ipairs(vim.fn.sort(vim.tbl_keys(rows), "n")) do
    if previous ~= row - 1 then ordered = {} end
    previous = row
    local item, line = rows[row], lines[row + 1]
    local marker = item.marker
    if marker then
      local col, stop, scope = unpack(marker)
      local scopes = ordered[scope] or {}
      ordered[scope] = scopes
      for level in pairs(scopes) do
        if level >= col then scopes[level] = nil end
      end
      local number = line:sub(col + 1, stop):match("^(%d+)[.)][ \t]+$")
      if number then
        local width = vim.fn.strdisplaywidth(line:sub(1, stop)) - vim.fn.strdisplaywidth(line:sub(1, col))
        scopes[col] = { number, math.max(width, 2) }
      end
    elseif item.text then
      local scope, depth = unpack(item.text)
      local body = body_start(line, depth)
      local parent = body and ordered[scope] and ordered[scope][body - 1]
      local label, first
      if parent then label, first = line:sub(body):match("^((%d+)%.[%d.]+)[ \t]+") end
      if label and first == parent[1] then
        local path = label:gsub("%.$", "")
        if path:match("%.%d+$") and not path:find("..", 1, true) then
          local _, levels = path:gsub("%.", "")
          marks[#marks + 1] = {
            start_row = row, start_col = body - 1, conceal = true,
            opts = {
              end_row = row, end_col = body + #label - 1,
              virt_text = { { string.rep(" ", levels * parent[2]) } },
              virt_text_pos = "inline",
              hl_group = "RenderMarkdownBullet",
              priority = 200,
            },
          }
        end
      end
    end
  end
  return marks
end

return M
