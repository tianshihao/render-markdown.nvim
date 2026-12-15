-- From the fork root: nvim --headless -u NONE -i NONE -n -l tests/dotfiles/markdown_tables.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local api = vim.api
local tables = require("render-markdown.dotfiles.tables")
local buf = api.nvim_get_current_buf()
local parser = vim.treesitter.get_parser(buf, "markdown")

local function collect(lines, first, last)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local root = parser:parse()[1]:root()
  local result = tables.collect({ buf = buf, root = root }, first or 0, last or #lines - 1)
  assert(vim.deep_equal(lines, api.nvim_buf_get_lines(buf, 0, -1, false)), "Changed Markdown source")
  return result
end

local lines = {
  "# Test", "",
  "| Name | Size | Link |", "| :--- | ---: | :--: |",
  [[| 测试😀 | a\|b | [site](https://example.org) |]],
  "| a | | c |", "|a||c|", "||b|c|", "|a|b||", "",
  "No outer pipes | Two", "--- | ---", "a | b", "",
  "```markdown", "| a | b |", "|---|---|", "```", "",
  "> | Col | Value |", "> | --- | --- |", "> | a | b |", "",
  "- | One | Two |", "  | --- | --- |", "  | a | b |", "",
}
local result = collect(lines)
assert(#result == 2, vim.inspect(result))
assert(vim.deep_equal(result[1].align, { "left", "right", "center" }))
local rows = result[1].rows
assert(#rows == 7 and rows[1].kind == "head" and rows[1].row == 2 and rows[2].kind == "rule")
assert(rows[3].kind == "body" and rows[3].row == 4)
assert(vim.deep_equal(rows[3].cells, { { 2, 6 }, { 9, 13 }, { 16, 43 } }), vim.inspect(rows[3]))
for n, col in ipairs({ 2, 2, 1, 3 }) do
  local empty = rows[n + 3].cells[col]
  assert(empty[1] == empty[2], "Missing empty cell")
end
assert(vim.deep_equal(result[2].rows[3].cells, { { 0, 1 }, { 4, 5 } }))
assert(vim.deep_equal(result[2].align, { "left", "left" }))
assert(vim.deep_equal(collect(lines, 5, 5), { result[1] }), "Viewport changed table shape")
assert(#collect(lines, 9, 9) == 0, "Blank row selected adjacent table")

-- Never hide excess cells or try to lay out a pathological block.
assert(#collect({ "| A | B |", "| -- | -- |", "| x | y | z |" }) == 0)
local large = { "| A | B |", "| -- | -- |" }
for i = 1, 511 do large[#large + 1] = "| " .. i .. " | value |" end
assert(#collect(large, 300, 301) == 0)
assert(#collect({ "| A | B |", "| -- | -- |", "| x | " .. ("a"):rep(131072) .. " |" }) == 0)
print("PASS Markdown table parsing, UTF-16 ranges, alignment and bounds")
