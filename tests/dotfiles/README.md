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
