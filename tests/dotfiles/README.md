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
The source text, fenced examples and unquoted paragraphs must stay intact.
