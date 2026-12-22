# Dotfiles rendering profile

This opt-in profile is the customization used by tianshihao/dotfiles.
Call require("render-markdown.dotfiles").setup() when the plugin loads,
then pass require("render-markdown.dotfiles").options() to plugin setup.
The UI-specific options for the VS Code bridge are part of that
profile. Unconfigured consumers keep the upstream defaults.

The Lua regression scripts run with the dotfiles configuration and
the Markdown parsers installed. Run the JavaScript layout regression
with node tests/dotfiles/markdown_layout.cjs.

When running the VS Code Lua regression, set vim.g.vscode and a mocked
vscode module before initialization, just as the extension does. Early
startup of the profile preserves the parser's literal Markdown fence rule.

For a visual check, wrap a long Chinese quotation and follow it with a
second quoted line, an empty `>` and a nested `> >`. In VS Code the left
rules are full-height overlays. The existing marker width anchors the
first row and the other visual rows use a hanging indent. Enter insert
mode to expose the original markers. In native clients, repeated markers
use the space reserved by `breakindent` on lines with an explicit prefix.
In VS Code, the quote chrome is a continuous rail and a subtle background;
the quoted content keeps its own list hierarchy, emphasis, links and code.
Wrapped list rows align to their item text. A dotted outline number such as
`1.1` is indented only under a matching ordered parent in the same quote.
Native Neovim clients also indent dotted outline labels under a matching ordered item. This is a visual convention, not rewritten Markdown. Run the native grid regression with `nvim --headless -l tests/dotfiles/markdown_native_quote_lists.lua` using the active dotfiles configuration.
A prose link rendered on one visual row shows only its warm-coral underlined label.
A link-only unordered list item uses a right arrow; ordinary list items
keep their bullet.
Focused link addresses use dotted underlining instead of the native bracket
rectangles. Source brackets in Insert mode and outside links remain native.
A link that actually wraps reveals the target in muted theme-colored text
with a turn marker, no block background or vertical rail. Standalone
links and list links hang their continuation rows under the body. Inline
prose and quote indentation stay intact. Entering insert mode reveals the
source. VS Code still allocates wraps from the original document; this
style follows the existing rows instead of forcing another line or
changing the source. Reference links remain compact. The native Neovim UIs use the same coral colors, right-arrow marker and dotted focus, with native conceal for compact destinations. A source link that takes multiple visual rows exposes its muted destination instead of leaving empty wrap rows. Run the dedicated native grid regression with `nvim --headless -n -i NONE -c "luafile tests/dotfiles/markdown_native_links.lua"`nusing the active dotfiles configuration.
The source text, fenced examples and unquoted paragraphs must stay intact.

For VS Code tables, run `nvim --headless -u NONE -i NONE -n -l tests/dotfiles/markdown_tables.lua`
from the fork root. In a Markdown file, try a standalone table with three
or four columns, long Chinese and English descriptions, a link and an
escaped pipe. Resize the editor and split it. The top rule sits on the first
visual row of the header and the bottom rule on the final visual row of the
table, including when the last cell wraps. Vertical boundaries stay aligned
and within the Markdown wrap width.
Short tables keep their natural width. A cell that cannot fit in the
source row's height shows an ellipsis. Hover for the row contents or enter
insert mode to see the original line. Nested, malformed and very large
tables (over 512 rows, 32 columns or 128 KiB) retain their source layout.
