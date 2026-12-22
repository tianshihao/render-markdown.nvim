-- Native UIs share Neovim's grid. Preserve true conceal for compact links;
-- reveal a destination when the original grid allocates extra wrap rows.
local M = {}
local api = vim.api
local focused = {}

local function link_at(buf, row, col)
  local ok, node = pcall(vim.treesitter.get_node, { bufnr = buf, pos = { row, col }, ignore_injections = false })
  if not ok then return end
  while node do
    local kind = node:type()
    if kind == "inline_link" or kind == "full_reference_link" or kind == "collapsed_reference_link" then
      return node
    end
    node = node:parent()
  end
end

function M.is_link_item(buf, scope)
  if not scope then return false end
  local node = link_at(buf, scope.start_row, scope.start_col)
  if not node then return false end
  local r, a, s, b = node:range()
  if r ~= s or a ~= scope.start_col then return false end
  local line = api.nvim_buf_get_lines(buf,r,r+1,false)[1] or ""
  local tail = line:sub(b+1)
  return tail:match("^%s*$") ~= nil
end

-- Only inline-link destinations are removed from the runtime conceal query.
-- All other syntax tokens, image destinations and reference links keep the
-- original parser behavior. The renderer then decides conceal per link.
local function destination_query()
  local parts = {}
  for _, path in ipairs(vim.treesitter.query.get_files("markdown_inline","highlights")) do
    parts[#parts+1] = table.concat(vim.fn.readfile(path),"\n")
  end
  local source, count = table.concat(parts,"\n"):gsub(
    '(%(inline_link%s*%[%s*.-)%(link_destination%)%s*', '%1', 1)
  if count == 1 then
    vim.treesitter.query.set("markdown_inline","highlights",source)
    M.dynamic = true
  end
end

local function destination_range(node, buf)
  local r,a,s,b=node:range()
  if r~=s then return end
  local line=api.nvim_buf_get_lines(buf,r,r+1,false)[1] or ""
  if line:sub(a+1,a+1)=="<" and line:sub(b,b)==">" then
    return r,a+1,b-1,a,b
  end
  return r,a,b,a,b
end

local function expands(buf, link)
  local r,a,s,b=link:range()
  if r~=s then return false end
  local block=vim.treesitter.get_node({bufnr=buf,pos={r,a},ignore_injections=true})
  while block do
    if block:type()=="pipe_table" or block:type()=="atx_heading" or block:type()=="setext_heading" then return false end
    block=block:parent()
  end
  local text=api.nvim_buf_get_lines(buf,r,r+1,false)[1] or ""
  local from=vim.fn.strdisplaywidth(text:sub(1,a))
  local to=vim.fn.strdisplaywidth(text:sub(1,b))
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.wo[win].wrap then
      local ok,h=pcall(api.nvim_win_text_height,win,{start_row=r,end_row=r,start_vcol=from,end_vcol=to})
      if ok and h.all>1 then return true end
    end
  end
  return false
end

function M.destination(context, marks, config, link, dest)
  if not M.dynamic or not dest then return end
  local r,a,b,first,last=destination_range(dest:get(),context.buf)
  if not r or b<=a then return end
  if not expands(context.buf,link:get()) then
    marks:over(config,"link",dest,{conceal=""})
    return
  end
  marks:add(config,"link",r,a,{end_row=r,end_col=b,hl_group="RenderMarkdownLinkAddress",priority=200})
  marks:add(config,"link",r,a,{virt_text={{" "..vim.fn.nr2char(0x21b3).." ","RenderMarkdownLinkAddress"}},virt_text_pos="inline"})
  if a>first then marks:add(config,"link",r,first,{end_col=a,conceal=""}) end
  if b<last then marks:add(config,"link",r,b,{end_col=last,conceal=""}) end
end

function M.clear(win)
  local old = focused[win]
  if not old then return end
  focused[win] = nil
  if api.nvim_win_is_valid(win) then pcall(vim.fn.matchdelete, old.id, win) end
end

function M.focus(win, buf)
  if not win or not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf then return end
  local mode = vim.fn.mode()
  if win ~= api.nvim_get_current_win() or mode:sub(1,1) ~= "n"
    or not require("render-markdown.core.manager").attached(buf)
    or not require("render-markdown.state").get(buf).enabled or vim.wo[win].conceallevel == 0 then
    M.clear(win)
    return
  end
  local pos = api.nvim_win_get_cursor(win)
  local node = link_at(buf, pos[1] - 1, pos[2])
  local label, destination
  if node then
    for child in node:iter_children() do
      if child:type() == "link_text" then label = child end
      if child:type() == "link_destination" then destination = child end
    end
  end
  if not label then M.clear(win); return end
  local r,a,s,b = label:range()
  local highlight = "RenderMarkdownLinkFocused"
  if M.dynamic and destination and expands(buf,node) then
    local row, x, y = destination_range(destination,buf)
    if row and y>x then r,a,s,b=row,x,row,y;highlight="RenderMarkdownLinkAddressFocused" end
  end
  if r ~= s or b <= a then M.clear(win); return end
  local key = table.concat({buf,r,a,b,highlight},":")
  if focused[win] and focused[win].key == key then return end
  M.clear(win)
  local id = vim.fn.matchaddpos(highlight, {{r+1,a+1,b-a}}, 20, -1, {window=win})
  focused[win] = {id=id,key=key}
end

function M.setup(group)
  destination_query()
  api.nvim_create_autocmd({"CursorMoved", "InsertLeave", "WinEnter"}, {
    group=group,
    callback=function()
      local win,buf = api.nvim_get_current_win(),api.nvim_get_current_buf()
      local ft=vim.bo[buf].filetype
      if ft=="markdown" or ft=="telekasten" then M.focus(win,buf) end
    end,
  })
  api.nvim_create_autocmd({"InsertEnter","BufLeave","WinLeave"}, {
    group=group,
    callback=function() M.clear(api.nvim_get_current_win()) end,
  })
  api.nvim_create_autocmd("OptionSet", {
    group=group, pattern={"wrap","linebreak"},
    callback=function()
      local buf=api.nvim_get_current_buf()
      if require("render-markdown.core.manager").attached(buf)
        and require("render-markdown.state").get(buf).enabled then
        require("render-markdown").render({buf=buf,win=api.nvim_get_current_win()})
      end
    end,
  })
  api.nvim_create_autocmd("WinClosed",{group=group,callback=function(ev) M.clear(tonumber(ev.match)) end})
end
return M
