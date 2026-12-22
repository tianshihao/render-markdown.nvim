-- Run with the installed config: nvim --headless -n -i NONE -c "luafile tests/markdown_vscode.lua"
-- Capture the VS Code API payload after the actual render-markdown parse.
local api = vim.api
local function check()
  local payload, clears = nil, 0
  vim.g.vscode = 1
  package.loaded.vscode = { eval_async = function(_, opts)
    payload = opts.args
    if not payload.groups then clears = clears + 1 end
  end }
  local buf = api.nvim_get_current_buf()
  vim.b.vscode_uri = "file:///markdown-test.md"
  local lines = {
    "中😀**绿** and __bold__", [[\*literal\* and `**inline**`]], "",
    "## 标题 " .. ("Long text "):rep(16) .. "尾", "", "- [x] done", "", "> [!NOTE]", "> sample", "",
    "```markdown", "**raw**", "```", "", "- [-] task", "",
    "# 2026-12-13 Sun", "", "Setext", "======", "",
    "> Quote", "continued", ">", "> > nested", "",
    "> ## Inside", "> ```lua", "> local n = 1", "> ```", "",
    "---", "", "- > Quote", "  continued", "  ", "  Next paragraph", "",
    "```markdown", "> literal", "```", "",
    "> " .. ("测试"):rep(60), "> tail", ">", "> > nested", "continuation", "",
    ">紧凑", ">>nested", "",
  }
  for _ = 1, 200 do table.insert(lines, "") end
  table.insert(lines, "**end**")
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo.filetype = "markdown"
  local state = require("render-markdown.state")
  assert(#state.validate() == 0, vim.inspect(state.validate()))
  assert(vim.wait(1500, function() return payload and payload.groups end), "No decoration update")
  assert(payload.uri == vim.b.vscode_uri)

  local function hidden(r, col)
    for _, range in ipairs(payload.hidden) do
      if range[1] == r and range[2] <= col and range[3] > col then return true end
    end
    return false
  end
  for _, col in ipairs({3, 4, 6, 7, 13, 14, 19, 20}) do
    assert(hidden(0, col), "Expected hidden marker at UTF-16 column " .. col)
  end
  assert(not hidden(0, 5) and not hidden(1, 1) and not hidden(1, 17) and not hidden(11, 0))
  assert(not hidden(14, 6), "Checkbox padding hid the first character of the task")
  local bold
  for _, group in ipairs(payload.groups) do
    if group.style.fontWeight == "bold" and group.style.color == "#c5e478" then bold = group end
  end
  assert(bold and vim.deep_equal(bold.ranges[1], { 0, 3, 0, 8 }), vim.inspect(bold))
  local labels = vim.tbl_map(function(item) return item[3].contentText end, payload.inserts)
  for _, text in ipairs({ "▌▌", "Note", state.get(buf).checkbox.checked.icon:match("^%S+") }) do
    assert(table.concat(labels):find(text, 1, true), "Missing " .. text)
  end
  assert(not table.concat(labels):find("§"), "Section number shifts the heading text")
  assert(#payload.labels == 4 and payload.labels[1][1] == 3)
  assert(payload.labels[1][2].contentText == "§ 0.1")
  local function assert_transparent(style)
    assert(not style.textDecoration and not style.backgroundColor, vim.inspect(style))
  end
  for _, item in ipairs(payload.inserts) do
    if item[1] == 16 or item[1] == 18 or item[1] == 10 or item[1] == 27 then
      assert_transparent(item[3])
    end
    assert(item[1] ~= 19, "Extra icon on Setext marker line")
  end
  for _, item in ipairs(payload.labels) do
    if item[1] == 16 or item[1] == 18 then assert_transparent(item[2]) end
  end
  local bands, code_rows, quote_rows, rules = {}, {}, {}, {}
  local function rows(group, result)
    assert(group.style.isWholeLine, vim.inspect(group))
    for _, range in ipairs(group.ranges) do result[#result + 1] = range[1] end
  end
  for _, group in ipairs(payload.groups) do
    if group.style.backgroundColor == "#24435c" then
      assert(group.style.borderStyle == "solid" and group.style.borderWidth == "0 0 2px 0")
      assert(group.style.borderColor == "#6589a3" and not group.style.textDecoration)
      rows(group, bands)
    elseif group.style.backgroundColor == "#382f50" then
      assert(group.style.isWholeLine and not group.style.borderWidth, "Missing H2 band or unexpected rule")
    elseif group.style.backgroundColor == "#102b3e" then
      rows(group, code_rows)
    elseif group.style.backgroundColor == "#16252f" then
      assert(not group.style.color and not group.style.fontStyle)
      rows(group, quote_rows)
    elseif group.style.borderWidth == "0 0 1px 0" then
      rows(group, rules)
    end
  end
  assert(vim.deep_equal(bands, { 16, 18 }), vim.inspect(bands))
  assert(vim.deep_equal(code_rows, { 10, 11, 12, 27, 28, 29, 38, 39, 40 }), vim.inspect(code_rows))
  assert(vim.deep_equal(quote_rows, { 7, 8, 21, 22, 23, 24, 33, 34, 42, 43, 44, 45, 46, 48, 49 }), vim.inspect(quote_rows))
  assert(vim.deep_equal(rules, { 31 }), vim.inspect(rules))
  local rails = {}
  for _, item in ipairs(payload.quotes) do rails[item[1]] = item end
  assert(rails[7][2][1][3] == "#8cf8f7", "Callout lost its accent")
  assert(rails[33][2][1][2] == 2 and not rails[34][3], "List quote or continuation lost")
  assert(rails[26] and rails[27] and not rails[39], "Quote membership in fenced content")
  assert(rails[42][3] and rails[43][3] and rails[44][3], "Missing wrapped or empty quote")
  assert(#rails[45][2] == 2 and rails[45][2][2][1] == 2)
  assert(not rails[46][3] and vim.deep_equal(rails[45][2], rails[46][2]))
  assert(rails[42][4] == 2 and rails[45][4] == 4 and rails[46][4] == 4)
  assert(rails[48][4] == 1 and rails[49][4] == 2, "Compact quote prefix inflated")
  assert(not hidden(42, 0), "The quote prefix must retain its advance width")
  assert(not table.concat(labels):find("▋", 1, true), "Quote bars must not use a font glyph")

  local render = require("render-markdown")
  local initial_clears = clears
  for _, text in ipairs({ "a", "ab", "abc", "" }) do
    local current = payload
    api.nvim_buf_set_lines(buf, 4, 5, false, { text })
    render.render({ buf = buf })
    assert(vim.wait(1000, function() return payload ~= current and payload.groups end, 5))
    assert(clears == initial_clears, "Cleared the document during an edit")
  end
  render.buf_disable()
  assert(vim.wait(1000, function() return not payload.groups end), "Stale decorations after disable")
  assert(clears == initial_clears + 1)
  render.buf_enable()
  assert(vim.wait(1000, function() return payload.groups end), "Did not re-render")
  vim.g.markdown_h1_overline = true
  render.render({ buf = buf })
  assert(vim.wait(1000, function()
    for _, group in ipairs(payload.groups or {}) do
      if group.style.isWholeLine and group.style.borderWidth == "2px 0" then return true end
    end
    return false
  end), "Missing optional VS Code top border")
  require("render-markdown.dotfiles.vscode").scroll(buf, #lines - 8, #lines - 1)
  assert(vim.wait(1000, function() return hidden(#lines - 1, 0) end), "Offscreen bold not updated")
  assert(#payload.labels == 0, "Offscreen labels kept")
  assert(vim.deep_equal(lines, api.nvim_buf_get_lines(buf, 0, -1, false)), "Markdown source changed")

  local long = ("中文说明 "):rep(20) .. "结尾"
  local source = {
    "| 项目 | 说明 | 数量 |", "| :--- | :---: | ---: |",
    "| **粗体** | " .. long .. " | 12 |",
    [[| A\|B | [文档😀](https://example.com/long/path) | |]],
    "", "**outside**",
  }
  api.nvim_buf_set_lines(buf, 0, -1, false, source)
  require("render-markdown.dotfiles.vscode").scroll(buf, 0, #source - 1)
  assert(vim.wait(1000, function() return payload.tables and payload.tables[1] end), "Missing table")
  local block = payload.tables[1]
  assert(vim.deep_equal(block.align, { "left", "center", "right" }))
  local a, b = block.rows[3].cells, block.rows[4].cells
  assert(a[1].text == "粗体" and a[1].fontWeight == "bold", vim.inspect(a[1]))
  assert(a[2].text == long and a[2].width == vim.fn.strdisplaywidth(long))
  assert(b[1].text == "A|B" and b[2].text == "文档😀" and b[3].text == "", vim.inspect(b))
  assert(b[2].width == vim.fn.strdisplaywidth("文档😀"))
  assert(hidden(5, 0), "Lost inline rendering outside the table")
  for _, list in ipairs({ payload.hidden, payload.inserts, payload.links }) do
    for _, span in ipairs(list) do assert(span[1] > 3, "Duplicated cell decoration") end
  end
  assert(vim.deep_equal(source, api.nvim_buf_get_lines(buf, 0, -1, false)), "Table source changed")

  -- Scrolling past the header must not change the width of a column with
  -- a long link outside the prefetch window.
  local tall = { source[1], source[2], source[4] }
  for i = 1, 95 do tall[#tall + 1] = "| A | B | C |" end
  api.nvim_buf_set_lines(buf, 0, -1, false, tall)
  require("render-markdown.dotfiles.vscode").scroll(buf, 94, 97)
  assert(vim.wait(1000, function()
    return payload.first and payload.first > 2 and payload.tables[1] and #payload.tables[1].rows == #tall
  end), "No complete table when scrolling")
  assert(payload.tables[1].rows[3].cells[2].text == "文档😀", "Offscreen URL changed column width")

  local url = "https://example.org/" .. ("part/"):rep(30) .. "end"
  local fixture = {
    "Before [reference](" .. url .. ")",
    "After",
    "",
    "> 1. Parent",
    "> 1.1 Child",
    "> 1.1.1 Grandchild",
    "> 8.2 Unrelated number",
    ">    - Actual nested Markdown list",
    "> 2. Next parent",
    "> 2.1 Child of the next parent",
    ">",
    "> ```text",
    "> 2.1 Literal code",
    "> ```",
    "",
    "2.1 Outside the quote",
  }
  api.nvim_buf_set_lines(buf, 0, -1, false, fixture)
  local version = payload
  require("render-markdown.dotfiles.vscode").scroll(buf, 0, #fixture - 1)
  assert(vim.wait(1000, function() return payload ~= version and payload.quotes end))
  rails = {}
  for _, item in ipairs(payload.quotes) do rails[item[1]] = item end
  assert(rails[3][4] == 5 and rails[3][5] == 0, "Parent list must hang at the body")
  assert(rails[4][4] == 9 and rails[4][5] == 3, "Dotted outline child lost its indent")
  assert(rails[5][4] == 14 and rails[5][5] == 6, "Outline grandchild lost its indent")
  assert(rails[6][5] == 0 and rails[7][4] == 7 and rails[7][5] == 0, "Source indent or unrelated number changed")
  assert(rails[9][5] == 3 and rails[12][5] == 0 and not rails[15], "Outline leaked beyond its quote item")
  assert(not hidden(3, 2) and not hidden(7, 5), "Quoted source list marker was hidden")
  assert(not hidden(0, 8), "Link label should remain visible")
  local dest = assert(fixture[1]:find("https://", 1, true))
  assert(hidden(0, dest - 1) and hidden(0, #fixture[1] - 2), "Raw link destination leaked")
  for _, item in ipairs(payload.inserts) do assert(item[1] ~= 0, "Link icon changes inline metrics") end
  assert(#payload.links == 1, vim.inspect(payload.links))
  assert(vim.deep_equal(payload.links[1], { 0, dest - 1, #fixture[1] - 1, 7, #fixture[1], -1 }))
  local address = "- [file](</tmp/" .. ("part/"):rep(20) .. "\u{4e2d}.docx>)"
  api.nvim_buf_set_lines(buf, 0, -1, false, { address, "[short](x)", "next" })
  require("render-markdown.dotfiles.vscode").scroll(buf, 0, 2)
  assert(vim.wait(1000, function() return payload.links and #payload.links == 2 end))
  local item = payload.links[1]
  assert(item[1] == 0 and item[2] == 10 and item[4] == 2 and item[6] == 2, vim.inspect(item))
  assert(vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), { address, "[short](x)", "next" }))


  local icons = { "- [short](x)", "- Ordinary item", "- Before [inline](x) after" }
  api.nvim_buf_set_lines(buf, 0, -1, false, icons)
  local previous = payload
  require("render-markdown.dotfiles.vscode").scroll(buf, 0, 2)
  assert(vim.wait(1000, function() return payload ~= previous and payload.links and #payload.links == 2 end))
  local markers = {}
  for _, item in ipairs(payload.inserts) do
    if item[2] == 0 then markers[item[1]] = item[3] end
  end
  assert(markers[0] and markers[0].contentText == vim.fn.nr2char(0x2192))
  assert(markers[0].color == "#f5b0a6" and hidden(0, 0))
  assert(markers[1] and markers[2] and markers[1].contentText == markers[2].contentText)
  assert(markers[1].contentText ~= markers[0].contentText, "Ordinary list icons changed")
  assert(payload.linkColor == "#f5b0a6" and payload.linkAddressColor == "#bd8e89")
  assert(vim.deep_equal(icons, api.nvim_buf_get_lines(buf, 0, -1, false)))

  -- vscode-neovim scrolls its nowrap window even when VS Code wraps the text.
  vim.o.columns = 300
  local paragraph = ("正文"):rep(100) .. "尾"
  api.nvim_buf_set_lines(buf, 0, -1, false, { "## Heading", "", "> Quote", "", paragraph })
  vim.wo.wrap = false
  api.nvim_win_set_cursor(0, { 5, 0 })
  local bridge = require("render-markdown.dotfiles.vscode")
  bridge.scroll(buf, 0, 4)
  assert(vim.wait(1000, function() return payload.quotes and #payload.quotes == 1 end), "Missing initial quote")
  local before = clears
  for _, key in ipairs({ "End", "Home" }) do
    vim.cmd('execute "normal! \\<' .. key .. '>"')
    vim.cmd("redraw!")
    assert((vim.fn.winsaveview().leftcol > 0) == (key == "End"), "Unexpected scroll after " .. key)
    local previous = payload
    render.render({ buf = buf })
    assert(vim.wait(1000, function() return payload ~= previous end), "No update after " .. key)
    assert(clears == before and payload.groups, "Cleared decorations after " .. key)
    assert(payload.quotes[1][1] == 2 and payload.labels[1][1] == 0, "Lost quote or heading after " .. key)
  end
end

local ok, err = xpcall(check, debug.traceback)
if not ok then api.nvim_err_writeln(err); vim.cmd("cquit") end
print("PASS VS Code Markdown decorations")
vim.cmd("qa!")
