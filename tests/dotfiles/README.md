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
This is a visual convention, not rewritten Markdown.
Rendered prose links show their underlined labels rather than their URL.
Entering insert mode reveals source on the edited row. VS Code still
allocates wraps from the source line; a long inline destination can leave
empty visual rows even when concealed. Reference links keep a long URL out
of the prose line without modifying the editor's layout or cursor mapping.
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
