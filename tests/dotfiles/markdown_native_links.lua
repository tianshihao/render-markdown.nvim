-- Run in the native dotfiles configuration; all native clients consume this grid.
local api = vim.api
local function row(n)
  local cells={}
  for col=1,vim.o.columns do cells[col]=vim.fn.screenstring(n,col) end
  return table.concat(cells)
end
local function check()
  vim.cmd("set columns=72 lines=28 wrap nonumber norelativenumber")
  api.nvim__inspect_cell(1,0,0)
  local long = "https://example.org/" .. ("path/"):rep(23) .. "end"
  local source={
    "- [Short](https://example.org)", "- Ordinary",
    "- Before [embedded](https://example.org) after",
    "- [Long report](<" .. long .. ">)", "", "Next paragraph",
    "1. [Numeric](https://example.org)", "", "> Quote [link](https://example.org)",
  }
  api.nvim_buf_set_lines(0,0,-1,false,source)
  vim.bo.filetype="markdown"
  api.nvim_win_set_cursor(0,{2,0})
  local state=require("render-markdown.state")
  state.get(api.nvim_get_current_buf()).debounce=0
  local function render(wrapped)
    require("render-markdown").render({buf=api.nvim_get_current_buf()})
    assert(vim.wait(1500,function()
      vim.cmd("redraw!")
      return vim.trim(row(1))==vim.fn.nr2char(0x2192).." Short" and row(4):find("Long report",1,true) and (wrapped==nil or (row(4):find("https://",1,true)~=nil)==wrapped)
    end,10),"Link rendering timed out")
  end
  local arrow, turn=vim.fn.nr2char(0x2192),vim.fn.nr2char(0x21b3)
  render()
  assert(vim.trim(row(1))==arrow.." Short",row(1))
  assert(not row(2):find(arrow,1,true) and row(2):find("Ordinary"),row(2))
  assert(not row(3):find(arrow,1,true) and row(3):find("Before embedded after"),row(3))
  local color=api.nvim_get_hl(0,{name="RenderMarkdownLink",link=false}).fg
  assert(color==0xf5b0a6,"Expected coral title")
  assert(api.nvim__inspect_cell(1,0,0)[2].foreground==color,"Arrow color differs from title")
  assert(row(4):find(arrow,1,true) and row(4):find(turn,1,true) and row(4):find("https://",1,true),row(4))
  local pixels={}
  for i=4,12 do pixels[#pixels+1]=vim.trim(row(i)) end
  assert(table.concat(pixels):find("path/end",1,true),"Destination end not visible")
  local focus=require("render-markdown.dotfiles.native_links")
  local win,buf=api.nvim_get_current_win(),api.nvim_get_current_buf()
  api.nvim_win_set_cursor(win,{1,4});focus.focus(win,buf);vim.cmd("redraw!")
  assert(api.nvim__inspect_cell(1,0,3)[2].underdotted,"Short focused link missing dotted underline")
  api.nvim_win_set_cursor(win,{4,20});focus.focus(win,buf);vim.cmd("redraw!")
  assert(vim.iter(vim.fn.getmatches()):any(function(x) return x.group=="RenderMarkdownLinkAddressFocused" end),"Long address focus missing")
  api.nvim_win_set_cursor(win,{2,0});focus.focus(win,buf)
  assert(not vim.iter(vim.fn.getmatches()):any(function(x) return x.group:match("^RenderMarkdownLink.*Focused") end),"Focus leaked to ordinary item")
  vim.wo.wrap=false
  render(false)
  assert(vim.trim(row(4))==arrow.." Long report",row(4))
  vim.wo.wrap=true
  render(true)
  assert(row(4):find("https://",1,true),"Resizing/wrap did not restore long address")
  assert(vim.deep_equal(source,api.nvim_buf_get_lines(0,0,-1,false)),"Source was modified")
  require("render-markdown").buf_disable()
  assert(vim.wait(1000,function() return not vim.iter(vim.fn.getmatches()):any(function(x) return x.group:match("^RenderMarkdownLink.*Focused") end) end))

end

local ok,err=xpcall(check,debug.traceback)
if not ok then api.nvim_err_writeln(err);vim.cmd("cquit") end
print("PASS native link arrow, coral title, compact and wrapped destinations, dotted focus, wrap toggling")
vim.cmd("qa!")
