local api = vim.api
local function check()
  vim.cmd("set columns=90 lines=28 wrap nonumber norelativenumber")
  local source = {
    "> 1. Parent",
    "> 1.1 Child",
    "> 1.1.1 Grandchild",
    "> 8.2 Unrelated",
    ">    - Nested bullet",
    ">      1. Nested ordered item",
    "> 2. Next parent",
    "> 2.1 Next child",
    ">",
    "> ```text",
    "> 2.1 Literal code",
    "> ```",
    "",
    "2.1 Outside quote",
    "",
    "> 2.1 Separate quote",
    "> > 3. Nested quote parent",
    "> > 3.1 Nested quote child",
  }
  api.nvim_buf_set_lines(0, 0, -1, false, source)
  vim.bo.filetype = "markdown"
  api.nvim_win_set_cursor(0, { 13, 0 })
  require("render-markdown.state").get(api.nvim_get_current_buf()).debounce = 0
  require("render-markdown").render({ buf = api.nvim_get_current_buf() })
  local function grid(row)
    local cells = {}
    for col = 1, vim.o.columns do cells[col] = vim.fn.screenstring(row, col) end
    return table.concat(cells)
  end
  local function col(row, token)
    local text = grid(row)
    local start = assert(text:find(token, 1, true), text .. " missing " .. token)
    return vim.fn.strdisplaywidth(text:sub(1, start - 1))
  end
  assert(vim.wait(1500, function()
    vim.cmd("redraw!")
    return grid(1):find(vim.fn.nr2char(0x2588), 1, true) ~= nil
      or #api.nvim_buf_get_extmarks(0, -1, 0, -1, {}) > 1
  end))
  local base = col(1, "1.")
  assert(col(2, "1.1") == base + 3, "Child: " .. grid(2))
  assert(col(3, "1.1.1") == base + 6, "Grandchild: " .. grid(3))
  assert(col(4, "8.2") == base, "Unrelated number: " .. grid(4))
  assert(col(5, "Nested bullet") > col(1, "Parent"), grid(5))
  assert(col(6, "Nested ordered item") > col(5, "Nested bullet"), grid(6))
  assert(col(8, "2.1") == col(7, "2.") + 3, grid(8))
  local rows = {}
  for i = 9, 22 do rows[#rows + 1] = grid(i) end
  local function find(token)
    for i, text in ipairs(rows) do if text:find(token, 1, true) then return i + 8 end end
    error("Missing " .. token)
  end
  assert(col(find("Outside quote"), "2.1") == 0)
  assert(col(find("Separate quote"), "2.1") == base)
  assert(col(find("Nested quote child"), "3.1") == col(find("Nested quote parent"), "3.") + 3)
  assert(vim.deep_equal(source, api.nvim_buf_get_lines(0, 0, -1, false)))
end
local ok, err = xpcall(check, debug.traceback)
if not ok then api.nvim_err_writeln(err); vim.cmd("cquit") end
print("PASS native quote outline, Markdown nesting, and quote scoping")
vim.cmd("qa!")
