local M = {}
local theme = require("render-markdown.dotfiles.theme")

local function highlights(p)
  local link, address = theme.link_colors(p)
  local groups = {
    ["@markup.strong.markdown_inline"] = { fg = p.strong, bold = true },
    ["@markup.italic.markdown_inline"] = { fg = p.italic, italic = true },
    ["@markup.strikethrough.markdown_inline"] = { strikethrough = true },
    ["@markup.raw.markdown_inline"] = { fg = p.raw },
    ["@markup.link.url.markdown_inline"] = { fg = link, underline = true },
    ["@markup.link.label.markdown_inline"] = { fg = link, underline = true },
    ["@markup.quote.markdown"] = { fg = p.quote, italic = true },
    ["@markup.heading.markdown"] = { fg = p.heading, bold = true },
    -- Night Owl captures [x] as @text.todo.checked. Its parent @text.todo
    -- supplies a pale background that would show through the combined icon.
    ["@text.todo.checked.markdown"] = { link = "RenderMarkdownChecked" },
    RenderMarkdownCode = { bg = p.code },
    RenderMarkdownCodeInline = { bg = p.inline },
    RenderMarkdownCodeFallback = { fg = p.fallback },
    RenderMarkdownInlineHighlight = { fg = p.mark, bg = p.mark_bg, bold = true },
    RenderMarkdownLink = { fg = link },
    RenderMarkdownLinkTitle = { fg = address },
    RenderMarkdownLinkFocused = { fg = link, sp = link, underdotted = true },
    RenderMarkdownLinkAddress = { fg = address },
    RenderMarkdownLinkAddressFocused = { fg = address, sp = link, underdotted = true },
    RenderMarkdownQuote = { fg = p.quote },
    RenderMarkdownQuoteBg = { bg = theme.quote_background(p) },
    -- Fill the cell behind the marker to avoid font-dependent gaps in GUIs.
    RenderMarkdownQuoteBar = { fg = p.quote, bg = p.quote },
    RenderMarkdownBullet = { fg = p.bullet },
    RenderMarkdownChecked = { fg = p.checked },
    RenderMarkdownUnchecked = { fg = p.unchecked },
    RenderMarkdownTodo = { fg = p.todo },
    RenderMarkdownDash = { fg = p.dash },
    RenderMarkdownTableHead = { fg = p.heading, bold = true },
    RenderMarkdownTableRow = { fg = p.row },
    RenderMarkdownInfo = { fg = p.info },
    RenderMarkdownHint = { fg = p.hint },
    RenderMarkdownSuccess = { fg = p.success },
    RenderMarkdownWarn = { fg = p.warn },
    RenderMarkdownError = { fg = p.error },
  }
  for level = 1, 6 do
    local background = p["bg" .. level]
    local name = "RenderMarkdownH" .. level
    groups["@markup.heading." .. level .. ".markdown"] = { link = "@markup.heading.markdown" }
    groups[name] = { fg = p["h" .. level], bold = level == 1 }
    groups[name .. "Bg"] = { bg = background }
    if level == 1 then
      -- VS Code reads sp for its CSS border; native frontends use only the background.
      groups[name .. "Bg"].sp = p.dash
    end
  end
  for name, style in pairs(groups) do vim.api.nvim_set_hl(0, name, style) end
end

-- nested=false only controls render-markdown. Prevent the runtime highlighter
-- from concealing the syntax of Markdown examples inside fenced code as well.
local function literal_markdown_fences()
  local query = vim.treesitter.query
  local parts = {}
  for _, path in ipairs(query.get_files("markdown", "injections")) do
    parts[#parts + 1] = table.concat(vim.fn.readfile(path), "\n")
  end
  local source, count = table.concat(parts, "\n"):gsub(
    "(%(code_fence_content%)%s+@injection%.content)(%s*%))",
    '%1\n  (#not-any-of? @injection.language "markdown" "md" "markdown_inline")%2', 1)
  if count > 0 then query.set("markdown", "injections", source) end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("MarkdownStyles", { clear = true })
  theme.setup(group, highlights)
  if not vim.g.vscode then
    vim.g.dotfiles_native_markdown_links = true
    require("render-markdown.dotfiles.native_links").setup(group)
    literal_markdown_fences()
    vim.api.nvim_create_autocmd("FileType", {
      group = group, pattern = "telekasten",
      callback = function(ev)
        local syntax = vim.bo[ev.buf].syntax
        vim.treesitter.start(ev.buf, "markdown")
        if syntax ~= "" then vim.bo[ev.buf].syntax = syntax end
      end,
    })
  end
end

-- A repeated overlay needs blank cells on each soft wrap. Measure the full
-- quote prefix, including nested or list-indented markers, with 'list:-1'.
-- Keep the filetype's existing list patterns for normal bullets and gq.
local quote_prefix = [[^\s*\%(\%([-+*]\|\d\+[.)]\)\s\+\|>\s*\)*>\s*\|]]

local function native_quotes(opts)
  opts.change_events = { "BufWinEnter" }
  opts.quote = { repeat_linebreak = true, highlight = "RenderMarkdownQuoteBar" }
  opts.win_options.breakindent = { default = vim.wo.breakindent, rendered = true }
  opts.win_options.breakindentopt = { default = vim.wo.breakindentopt, rendered = "list:-1,min:1" }
  opts.on = {
    render = function(ev)
      local bo = vim.bo[ev.buf]
      if not vim.startswith(bo.formatlistpat, quote_prefix) then
        bo.formatlistpat = quote_prefix .. bo.formatlistpat
      end
      require("render-markdown.dotfiles.native_links").focus(ev.win, ev.buf)
    end,
    clear = function(ev)
      local bo = vim.bo[ev.buf]
      if vim.startswith(bo.formatlistpat, quote_prefix) then
        bo.formatlistpat = bo.formatlistpat:sub(#quote_prefix + 1)
      end
      require("render-markdown.dotfiles.native_links").clear(ev.win)
    end,
  }
end

function M.options()
  local opts = {
    file_types = { "markdown", "telekasten" },
    nested = false,
    render_modes = { "n", "c", "t", "i" },
    -- Keep the current line rendered for reading. Reveal the source when editing.
    win_options = { concealcursor = { rendered = "nc" } },
    anti_conceal = { disabled_modes = { "n", "c" }, ignore = { head_background = true } },
    heading = {
      icons = function(heading)
        return ("▌"):rep(heading.level) .. " "
      end,
      position = "inline",
      sign = false,
      width = "full",
      left_pad = { 0, 2, 4, 6, 8, 10 },
    },
    -- Paint the complete fence with a background. Repeated block glyphs
    -- (█, ▀) can leave hairline gaps in Qt at fractional font sizes.
    code = {
      sign = false,
      border = "thick",
      language_border = "",
      background_inset = 0,
      highlight_language = "RenderMarkdownCodeFallback",
    },
    custom_handlers = { markdown = require("render-markdown.dotfiles.native_quote_lists") },
  }
  if vim.g.vscode then
    require("render-markdown.dotfiles.vscode").configure(opts)
  else
    native_quotes(opts)
  end
  return opts
end

return M
