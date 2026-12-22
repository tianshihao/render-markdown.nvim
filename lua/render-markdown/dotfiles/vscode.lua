-- VS Code indexes the original document, while Neovim's grid has already
-- removed concealed characters. Project render-markdown's marks onto source
-- ranges, keeping the grid unchanged (including on lines with wide text).
local M = {}
local api = vim.api
local Context = require("render-markdown.request.context")
local theme = require("render-markdown.dotfiles.theme")
local pipe_tables = require("render-markdown.dotfiles.tables")
local views = setmetatable({}, { __mode = "k" })

-- Only structured decoration data crosses the bridge. Editor ranges use UTF-16.
local decorate = [[
  const { uri, buf, first, last, editing, groups, inserts, hidden, tables, labels } = args;
  const { window, Range } = vscode;
  const key = Symbol.for("dotfiles.render-markdown");
  const state = globalThis[key] ??= { types: new Map(), views: new WeakMap() };
  // Restarting the Neovim backend can leave the extension host running.
  // Install each listener only once and let it use the current view data.
  if (!state.sync) {
    window.onDidChangeTextEditorVisibleRanges(e => state.sync(e.textEditor, e.visibleRanges));
  }
  if (!state.editListener) {
    state.editListener = vscode.workspace.onDidChangeTextDocument(({document, contentChanges}) => {
      // VS Code moves live decorations with edits. Even if a new range has
      // the same coordinates as before, reapply it when its text was edited.
      for (const ed of window.visibleTextEditors) {
        if (ed.document !== document) continue;
        const sent = state.views.get(ed)?.sent;
        if (!sent) continue;
        for (const {range, text} of contentChanges) {
          if (!range.isSingleLine || text.includes("\n")) {
            sent.clear();
            break;
          }
          const row = range.start.line;
          for (const [type, entry] of sent) {
            if (entry.ranges.some(item => {
              const r = item.range ?? item;
              return r.start.line <= row && r.end.line >= row;
            })) sent.delete(type);
          }
        }
      }
    });
  }
  if (!state.selectionListener && window.onDidChangeTextEditorSelection) {
    state.selectionListener = window.onDidChangeTextEditorSelection(({textEditor}) => {
      const view = state.views.get(textEditor);
      if (view && view.focusIndex?.() !== view.focused) view.draw?.(textEditor);
    });
  }
  if (!state.splitListener) {
    // VS Code can scroll away from the Neovim cursor without moving it.
    state.sync = (ed, ranges) => {
      const view = state.views.get(ed);
      if (!view || !ranges.length) return;
      const a = ranges[0].start.line;
      const b = Math.min(ed.document.lineCount - 1, ranges[ranges.length - 1].end.line);
      clearTimeout(view.timer);
      if (a >= view.first && b <= view.last) return;
      view.timer = setTimeout(() => {
        if (state.views.get(ed) !== view) return;
        // One Neovim buffer can be visible in multiple groups. Request all
        // those ranges together so scrolling one split cannot clear another.
        let top = a, bottom = b;
        for (const other of window.visibleTextEditors) {
          if (other.document !== ed.document) continue;
          for (const range of other.visibleRanges) {
            top = Math.min(top, range.start.line);
            bottom = Math.max(bottom, range.end.line);
          }
        }
        const code = "require('render-markdown.dotfiles.vscode').scroll(" + [view.buf,top,bottom].join(",") + ")";
        vscode.commands.executeCommand("vscode-neovim.lua", code);
      }, 100);
    };
    state.splitListener = window.onDidChangeVisibleTextEditors(editors => {
      // Splitting an existing document need not send a BufWinEnter event.
      for (const editor of editors) {
        if (state.views.has(editor)) continue;
        const source = editors.find(other => other.document === editor.document && state.views.has(other));
        if (source) state.views.get(source).draw?.(editor);
      }
    });
    vscode.workspace.onDidChangeConfiguration(event => {
      for (const ed of window.visibleTextEditors) {
        const view = state.views.get(ed);
        if (view?.layout && ["editor.wordWrap", "editor.wordWrapColumn", "editor.letterSpacing", "editor.minimap", "editor.scrollbar.verticalScrollbarSize"]
              .some(key => event.affectsConfiguration(key, ed.document))) view.layout();
      }
    });
  }
  if (groups && state.palette !== args.palette) {
    for (const type of state.types.values()) type.dispose();
    state.types.clear();
    state.views = new WeakMap();
    state.palette = args.palette;
  }
  const { types, views } = state;
  // All Markdown bands, rules and section labels share the same right edge.
  // The column cap only applies to the two column-based wrapping modes.
  function markdownEdge(document) {
    const config = vscode.workspace.getConfiguration("editor", document);
    const mode = config.get("wordWrap");
    const columns = config.get("wordWrapColumn");
    const spacing = config.get("letterSpacing", 0);
    // The scrollable element can extend underneath a right-side minimap.
    // Leave it a bounded gutter; keep the same safe edge for bands and grids.
    const minimap = config.get("minimap.enabled", true) && config.get("minimap.side", "right") === "right";
    const scale = config.get("minimap.scale", 1);
    const maxColumn = config.get("minimap.maxColumn", 120);
    const scrollbar = config.get("scrollbar.verticalScrollbarSize", 14);
    const mapGutter = minimap ? " - min(" + (14 * scale) + "cqw, " + (maxColumn * scale + 8) + "px)" : "";
    const pane = "max(1ch, 100cqw - 2ch - " + scrollbar + "px" + mapGutter + ")";
    if ((mode !== "wordWrapColumn" && mode !== "bounded") || !Number.isInteger(columns)) return pane;
    const extra = Number.isFinite(spacing) ? columns * spacing : 0;
    return "min(" + pane + ", " + columns + "ch + " + extra + "px)";
  }
  // Share one column layout across the table. Short columns keep their
  // natural widths. Longer ones share the space left after a small minimum.
  // CSS resolves the actual width separately in every split.
  function tableColumns(table, edge, offset) {
    const sizes = table.align.map(() => 4);
    for (const row of table.rows) {
      if (row.kind === "rule") continue;
      row.cells.forEach((cell, i) => sizes[i] = Math.max(sizes[i], cell.width + 2));
    }
    const min = sizes.map(n => Math.min(n, 11));
    const sum = xs => xs.reduce((a,b) => a+b, 0);
    const total = sum(sizes), base = sum(min);
    const width = "min(" + edge + ", " + offset(total) + ")";
    const start = "min(" + width + ", " + offset(base) + ")";
    const spare = "max(0px, " + width + " - " + offset(base) + ")";
    function part(a,b) {
      return "calc(" + start + " * " + a/base + " + " + spare + " * " + b/(total-base || 1) + ")";
    }
    let a = 0, b = 0;
    const columns = sizes.map((size,i) => {
      const column = {left:part(a,b), width:part(min[i],size-min[i])};
      a += min[i];
      b += size-min[i];
      return column;
    });
    return {width, columns};
  }
  function drawTables(editor, edge, offset, apply) {
    let slot = 0;
    for (const table of tables) {
      const {width, columns} = tableColumns(table, edge, offset);
      const colors = args.tableColors;
      for (const row of table.rows) {
        const r = row.row;
        if (r < first || r > last || r >= editor.document.lineCount) continue;
        const id = "--rm-table-" + slot++;
        if (r === editing) continue;
        const text = editor.document.lineAt(r).text;
        if (!text) continue;
        // Monaco measures wrapping on the source before adding decorations.
        // Anchor to its first and last actual visual rows, not an estimated
        // line count. Use editor-local, viewport-bounded names in split panes.
        const top = id + "-s", bottom = id + "-e";
        const anchor = (name,a,b) => apply({
          border: "none; anchor-name:" + name + "; @supports (anchor-scope:all) {" +
            " .lines-content:has(&) {" + name + ":1;}" +
            " .editor-scrollable:has(&) {container-type:inline-size; anchor-scope:all;} }"
        }, [new Range(r,a,r,b)]);
        const firstEnd = text.codePointAt(0) > 65535 ? 2 : 1;
        anchor(top,0,firstEnd);
        anchor(bottom,text.length - (/[\uDC00-\uDFFF]$/.test(text) ? 2 : 1),text.length);
        // If an endpoint is scrolled out or anchors are unsupported, keep
        // the source visible. Hover exposes the full row even in a tiny split.
        const visible = "var(" + top + ",0) * var(" + bottom + ",0)";
        const source = {range:new Range(r,0,r,text.length)};
        if (row.kind !== "rule") {
          const hover = new vscode.MarkdownString();
          row.cells.forEach((cell,i) => {
            if (i) hover.appendMarkdown("\n\n");
            if (row.kind === "body") hover.appendText(table.rows[0].cells[i].text + " · ");
            hover.appendText(cell.text);
          });
          source.hoverMessage = hover;
        }
        apply({opacity:"calc(1 - " + visible + ")"}, [source]);
        const rule = row.kind === "rule", head = row.kind === "head";
        const stroke = head || rule ? colors.head : colors.row;
        const ink = "linear-gradient(" + stroke + "," + stroke + ") ";
        const grid = columns.map(c => ink + c.left + " top / 2px 100% no-repeat");
        grid.push(ink + "right top / 2px 100% no-repeat");
        if (rule) grid.push(ink + "center / 100% 1px no-repeat");
        // The position is based on Monaco's first and last visual rows,
        // not the height of the unwrapped source.
        // Grid and labels both use this row container's width and height.
        const bounds = "position:fixed!important; left:0;" +
          " width:100cqw; container-type:size;" +
          " top:anchor(" + top + " top,100%)!important;" +
          " bottom:anchor(" + bottom + " bottom,anchor(" + top + " bottom,100%))!important;";
        const border = "pointer-events:none; position:absolute; inset:0 auto 0 0;" +
          " width:calc(" + width + "); opacity:calc(.72 * " + visible + ");" +
          " box-sizing:border-box; background:" + grid.join(",") + ";";
        const edges = (head ? " border-top:1px solid " + colors.head + ";" : "") +
          (row === table.rows[table.rows.length - 1] ? " border-bottom:1px solid " + colors.head + ";" : "");
        apply({textDecoration:"; @supports (anchor-scope:all) {" +
          " .view-line:has(:is(&)) > span {" + bounds + "}" +
          ' .view-line:has(:is(&)) > span::before {content:"";' + border + edges + "}" +
          " }"}, [new Range(r,0,r,firstEnd)]);
        if (rule) continue;
        const cells = row.cells.map((cell,i) => {
          // CJK fallback glyphs take 1em rather than the grid's two cells.
          // Leave room for whole English words near a wrap boundary.
          const wide = (cell.text.match(/[\u3000-\u9fff\uac00-\ud7a3\uff01-\uff60]/g) || []).length;
          const slack = cell.width > 20 && /[a-z] [a-z]/i.test(cell.text) ? 1.12 : 1;
          const size = "(" + offset(Math.max(0,cell.width - wide*2)) + " + " + wide + "em)";
          const inner = "max(1ch, " + columns[i].width + " - 1.2ch)";
          const need = "round(up, " + size + " * " + slack + " / " + inner + ", 1)";
          const count = "max(1, min(" + need + ", round(down, 100cqh / 1em, 1)))";
          const box = "none; position:absolute; left:" + columns[i].left + "; top:0; bottom:0;" +
            " opacity:calc(" + visible + "); pointer-events:none; padding-inline:0.55ch;" +
            " box-sizing:border-box; overflow:hidden; white-space:normal; overflow-wrap:anywhere;" +
            " display:-webkit-box!important; -webkit-box-orient:vertical; -webkit-line-clamp:" + count +
            "; line-height:min(1lh, 100cqh / " + count + "); text-align:" + table.align[i] + ";";
          const before = {
            contentText: cell.text || "\u00a0",
            color: cell.color || (head ? colors.head : colors.text),
            fontWeight: head ? "bold" : cell.fontWeight, fontStyle: cell.fontStyle,
            width: columns[i].width,
            textDecoration: box
          };
          return { range:new Range(r,0,r,0), renderOptions:{before} };
        });
        apply({}, cells);
      }
    }
  }
  function focusedLink(editor) {
    const pos = editor.selection?.active;
    if (!pos || editor.selections?.length > 1 || pos.line === editing) return -1;
    return (args.links ?? []).findIndex(([r,a,b,start,end]) =>
      pos.line === r && pos.character >= start && pos.character < end);
  }
  function draw(editor) {
    const old = views.get(editor);
    const focused = focusedLink(editor);
    const used = new Set();
    const pending = new Map();
    const sent = new Map();
    function decoration(style) {
      const id = JSON.stringify(style);
      if (!types.has(id)) types.set(id, window.createTextEditorDecorationType({
        ...style, rangeBehavior: vscode.DecorationRangeBehavior.ClosedClosed
      }));
      const type = types.get(id);
      used.add(type);
      return type;
    }
    function apply(style, ranges) {
      if (!ranges.length) return;
      const type = decoration(style);
      if (!pending.has(type)) pending.set(type, []);
      for (const range of ranges) pending.get(type).push(range);
    }
    if (groups) {
      // Keep a light palette legible even if the VS Code workbench is dark.
      // Scope the background to this rendered Markdown document.
      if (args.base) {
        const end = editor.document.lineAt(editor.document.lineCount - 1).range.end;
        apply({ ...args.base, isWholeLine: true }, [new Range(0, 0, end.line, end.character)]);
      }
      const edge = markdownEdge(editor.document);
      const limit = "max-width:calc(" + edge +
        "); .editor-scrollable:has(&) { container-type:inline-size; }";
      for (const {style, ranges} of groups) {
        // The whole-line overlay has an inline width of 100%. Constrain it
        // without changing the document, the glyphs or Monaco's line breaks.
        const band = style.isWholeLine ? { ...style, border: "none; " + limit } : style;
        apply(band, ranges.map(([r,a,s,b]) => new Range(r,a,s,b)));
      }
      const prefixes = new Map();
      const spacing = vscode.workspace.getConfiguration("editor", editor.document).get("letterSpacing", 0);
      const offset = n => spacing ? "calc(" + n + "ch + " + (n * spacing) + "px)" : n + "ch";
      if (tables.length) drawTables(editor, edge, offset, apply);
      for (const [r, rails, explicit, indent, extra = 0] of args.quotes ?? []) {
        if (r === editing || r >= editor.document.lineCount) continue;
        const line = editor.document.lineAt(r);
        const stripes = rails.map(([col, x, color]) => {
          if (explicit) {
            if (!prefixes.has(extra)) prefixes.set(extra, []);
            prefixes.get(extra).push(new Range(r, col, r, col + 1));
          }
          return "linear-gradient(" + color + "," + color + ") " + offset(x) + " 0 / 0.55ch 100% no-repeat";
        });
        const range = [new Range(r,0,r,line.text.length)];
        const rail = "pointer-events:none; background:" + stripes.join(",") + ";";
        if (!line.text.length) {
          // Empty model lines have no inline span to mark.
          apply({isWholeLine:true, border:"none; z-index:1; " + rail + " " + limit}, range);
          continue;
        }
        // Mark the text on every visual row, not a glyph at the model-line
        // start or an overlay that depends on the whole-line renderer.
        // Monaco splits the full inline range at soft wraps. Anchor the rail
        // to each marked row so its height and position follow the text.
        apply({textDecoration: "; .view-line:has(:is(&))::before {" +
          ' content:""; position:absolute; inset:0; ' + rail + " }" +
          " .view-line:has(:is(&)) > span {" +
          " padding-inline-start:var(--dotfiles-quote-indent," + offset(indent) + "); }"},
          range);
      }
      for (const [extra, ranges] of prefixes) {
        const firstIndent = extra ? offset(extra) : "0px";
        apply({opacity:"0", textDecoration: "; .view-line:has(:is(&)) { --dotfiles-quote-indent:" +
          firstIndent + "; }"}, ranges);
      }
      // Monaco exposes source positions, not the width of a pane or its
      // soft-wrapped rows. Measure the pane in CSS. The EOL decoration lives
      // only on the last visual row and takes no space in the wrap calculation.
      if (labels.length) {
        const ends = [];
        for (const [r, label] of labels) {
          if (r === editing || r >= editor.document.lineCount) continue;
          const end = editor.document.lineAt(r).range.end;
          ends.push({ range: new Range(end,end), renderOptions: { after: {
            ...label, width: "max(0px, calc(" + edge + " - 100% - 1ch))",
            textDecoration: "none; position:absolute; left:calc(100% + 1ch); text-align:right; " +
                            "white-space:pre; overflow:hidden; text-overflow:ellipsis; pointer-events:none"
          } } });
        }
        apply({after: {fontStyle:"normal"}}, ends);
      }
      const cjk = /[\u3000-\u9fff\uac00-\ud7a3\uff01-\uff60]+/g;
      // Use Monaco's actual visual rows to distinguish a compact link from a
      // wrapping one. The two endpoint markers share one decoration class.
      // A same-row sibling pair overrides the default expanded address.
      const linkRanges = new Map();
      for (const [i, [r,a,b,start,end,indent] ] of (args.links ?? []).entries()) {
        if (r === editing || r >= editor.document.lineCount) continue;
        const text = editor.document.lineAt(r).text;
        if (!text || b <= a || end <= start + 2) continue;
        const wide = "--rm-link-wrap-" + i, firstRow = "--rm-link-first-" + i;
        const targetRow = "--rm-link-target-" + i, focusStyle = "--rm-link-focus-" + i;
        const range = (x,y) => new Range(r,x,r,y);
        apply({textDecoration:"; .lines-content:has(&) {" + wide + ":1;}" +
          " .lines-content:has(& ~ &) {" + wide + ":0;" + focusStyle + ":dotted;}"},
          [range(start,start+1),range(end-1,end)]);
        apply({textDecoration:"; .view-line:has(&) {" + firstRow + ":1;}"},
          [range(start,start+1)]);
        const expanded = "var(" + wide + ",0)";
        const ink = args.linkAddressColor ?? "#bd8e89";
        const active = i === focused;
        const accent = args.linkColor ?? "#f5b0a6";
        const underline = active ? "text-decoration:underline dotted " + accent + " !important; text-underline-offset:3px;" : "text-decoration:none !important;";
        const fragments = [];
        let pos = a;
        for (const match of text.slice(a,b).matchAll(cjk)) {
          if (pos < a+match.index) fragments.push([pos,a+match.index,"ch"]);
          pos = a+match.index+match[0].length;
          fragments.push([a+match.index,pos,"em"]);
        }
        if (pos < b) fragments.push([pos,b,"ch"]);
        for (const [x,y,unit] of fragments) {
          // Restore the actual destination glyphs only when the source wraps.
          // The editor still owns wrapping, selection and mouse hit testing.
          apply({opacity:expanded,letterSpacing:"calc((1 - " + expanded + ") * -1" + unit + ")",
            textDecoration:"none; && {color:" + ink + " !important; " + underline + "}" +
              " .lines-content:has(&) {" + wide + ":1;}",
            fontStyle:"normal"},[range(x,y)]);
        }
        if (active) {
          // Monaco draws bracket-match rectangles at the concealed delimiters,
          // leaving a vertical sliver at each endpoint. Scope their removal
          // to the editor with a focused rendered link, not normal source/code.
          apply({textDecoration:"; && {text-decoration-style:var(" + focusStyle + ",solid) !important;}" +
            " .monaco-editor:has(&) .view-overlays .bracket-match {border:0!important;background:transparent!important;}"},
            [range(start,a)]);
        }
        // Place the turn marker without injecting a character into the text.
        // On standalone links only, hang the continuing rows under the body.
        const firstEnd = a + (text.codePointAt(a)>65535 ? 2 : 1);
        apply({textDecoration:'; & {position:relative; padding-inline-start:calc(2ch * ' + expanded + ');} &::before {content:"\u21b3";' +
          " position:absolute; left:0.35ch; color:" + ink + "; opacity:" + expanded +
          "; pointer-events:none; text-decoration:none;}" +
          " .view-line:has(&) {" + targetRow + ":1;}"}, [range(a,firstEnd)]);
        if (indent >= 0) {
          apply({textDecoration:"; .view-line:has(&) > span {padding-inline-start:calc(" +
            expanded + " * (1 - var(" + firstRow + ",0)) * (" + offset(indent+2) +
            " - 2ch * var(" + targetRow + ",0)));}"},
            [range(a,b)]);
        }
        if (!linkRanges.has(r)) linkRanges.set(r,[]);
        linkRanges.get(r).push([a,b]);
      }
      const narrow = [], full = [];
      for (const [r,a,b] of hidden) {
        if (r === editing || r >= editor.document.lineCount) continue;
        // The address decorations handle their own conceal, but the syntax
        // delimiters (including angle brackets) remain concealed independently.
        let parts = [ [a,b] ];
        for (const [x,y] of linkRanges.get(r) ?? []) {
          parts = parts.flatMap(([c,d]) => x >= d || y <= c ? [ [c,d] ] :
            [ [c,Math.max(c,x)],[Math.min(d,y),d] ].filter(([u,v]) => u < v));
        }
        for (const [c,d] of parts) {
          let start = c;
          for (const m of editor.document.lineAt(r).text.slice(c,d).matchAll(cjk)) {
            if (start < c+m.index) narrow.push(new Range(r,start,r,c+m.index));
            start = c+m.index+m[0].length;
            full.push(new Range(r,c+m.index,r,start));
          }
          if (start < d) narrow.push(new Range(r,start,r,d));
        }
      }
      apply({opacity:"0",letterSpacing:"-1ch",textDecoration:"none"}, narrow);
      apply({opacity:"0",letterSpacing:"-1em",textDecoration:"none"}, full);
      apply({}, inserts.filter(([r]) => r !== editing).map(([r,c,before]) => ({
        range: new Range(r,c,r,c), renderOptions: { before }
      })));
      const layout = () => draw(editor);
      views.set(editor, {buf,first,last,used,sent,layout,draw,focused,focusIndex:()=>focusedLink(editor)});
      for (const [type, ranges] of pending) {
        const signature = JSON.stringify(ranges);
        sent.set(type, {signature,ranges});
        if (old?.sent?.get(type)?.signature !== signature) editor.setDecorations(type, ranges);
      }
      // A redraw during a fast scroll can cancel the previous viewport timer.
      globalThis[key].sync(editor, editor.visibleRanges);
    } else views.delete(editor);
    if (old) {
      clearTimeout(old.timer);
      let prune = false;
      for (const type of old.used) {
        if (used.has(type)) continue;
        editor.setDecorations(type, []);
        prune = true;
      }
      // Both table edits and wrap settings can change column-dependent
      // styles. Release them only after all splits have stopped using them.
      if (prune) for (const [id, type] of types) {
        if (!window.visibleTextEditors.some(ed => views.get(ed)?.used.has(type))) {
          type.dispose();
          types.delete(id);
        }
      }
    }
  }
  for (const editor of window.visibleTextEditors) {
    if (editor.document.uri.toString() === uri) draw(editor);
  }
]]

local function color(n)
  if n then return ("#%06x"):format(n) end
end

local function style(groups, whole)
  local result = {}
  if whole then result.isWholeLine = true end
  for _, name in ipairs(type(groups) == "table" and groups or { groups }) do
    local hl = api.nvim_get_hl(0, { name = name, link = false })
    result.color = color(hl.fg) or result.color
    result.backgroundColor = color(hl.bg) or result.backgroundColor
    if hl.bold then result.fontWeight = "bold" end
    if hl.italic then result.fontStyle = "italic" end
    if name:match("^RenderMarkdownH%dBg$") or name == "RenderMarkdownCodeBorder" then
      -- Only the width-limited band paints the background, never an icon
      -- or a label extending past its edge.
      if not whole then
        result.backgroundColor = nil
      elseif name == "RenderMarkdownH1Bg" then
        result.borderColor = color(hl.sp)
        result.borderStyle = "solid"
        result.borderWidth = vim.g.markdown_h1_overline and "2px 0" or "0 0 2px 0"
      end
    elseif hl.underline then
      result.textDecoration = "underline"
    end
    if hl.strikethrough then result.textDecoration = "line-through" end
  end
  return result
end

-- Reuse the runtime queries for delimiter pairs, escapes, nesting and links.
local function syntax(ctx, language, marks)
  local query = vim.treesitter.query.get(language, "highlights")
  Context.get(ctx.buf).view:query(ctx.root, query, function(id, node, data)
    local name = query.captures[id]
    local r, a, s, b = node:range()
    local opts = { end_row = s, end_col = b }
    if language == "markdown_inline" and data.conceal then
      opts.conceal = data.conceal
    elseif name:match("^markup%.heading") or name == "markup.quote"
      or (language == "markdown_inline" and name:match("^markup%.")) then
      opts.hl_group = "@" .. name .. "." .. language
    else
      return
    end
    local mark = { start_row = r, start_col = a, opts = opts }
    local parent = node:parent()
    if data.conceal and node:type() == "link_destination" and parent and parent:type() == "inline_link" then
      local pr, pa, ps, pb = parent:range()
      if pr == ps and r == s then mark.link = { pa, pb } end
    end
    table.insert(marks, mark)
  end)
end

local quote_layout = vim.treesitter.query.parse("markdown", [[
  (inline) @text
  (list_item [
    (list_marker_plus) (list_marker_minus) (list_marker_star)
    (list_marker_dot) (list_marker_parenthesis)
  ] @marker)
]])

local function project(view, marks, layout)
  local buf, lines = view.buf, {}
  local function line(row)
    if not lines[row] then lines[row] = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "" end
    return lines[row]
  end
  local function col(row, byte)
    return vim.str_utfindex(line(row), "utf-16", byte, false)
  end
  local groups, positions = {}, {}
  local function highlight(name, r, a, s, b, whole)
    if not groups[name] then
      groups[name] = { style = style(name, whole), ranges = {} }
      if name == "RenderMarkdownBullet" then
        local accent = groups[name].style.color
        if accent then
          -- Win over the quote's default foreground regardless of which
          -- decoration type the extension host allocated first.
          groups[name].style.textDecoration = "; && { color:" .. accent .. " !important; }"
        end
      elseif name == "RenderMarkdownDash" then
        groups[name].style = { isWholeLine = true, borderColor = groups[name].style.color,
          borderStyle = "solid", borderWidth = "0 0 1px 0" }
      end
      if next(groups[name].style) then table.insert(view.groups, groups[name]) end
    end
    table.insert(groups[name].ranges, { r, col(r, a), s, col(s, b) })
  end
  local function insert(r, a, text, hl)
    -- Coalesce padding with the icon at the same column. VS Code does not
    -- guarantee the order of multiple before decorations at one position.
    local key = r .. ":" .. a
    local previous = positions[key]
    if previous and text:match("^ +$") then
      previous.contentText = ("\u{a0}"):rep(#text) .. previous.contentText
      return
    end
    local before = style(hl)
    before.contentText = text:gsub(" ", "\u{a0}")
    positions[key] = before
    table.insert(view.inserts, { r, col(r, a), before })
  end

  -- The Setext marker line is concealed by Neovim. Do not draw a second
  -- band and rule on its otherwise empty source line in VS Code.
  local concealed_lines, shaded, quotes, indents, quote_body = {}, {}, {}, {}, {}
  local link_bullets = {}
  for _, mark in ipairs(marks) do
    if mark.link then
      local row, source = mark.start_row, line(mark.start_row)
      local start, finish = unpack(mark.link)
      if source:sub(1,start):match("^%s*[-+*]%s+$") and source:sub(finish+1):match("^%s*$") then
        link_bullets[row] = true
      end
    end
    if mark.opts.conceal_lines then concealed_lines[mark.start_row] = true end
    if mark.opts.hl_eol then shaded[mark.start_row] = true end
  end
  for _, mark in ipairs(marks) do
    local o, r, a = mark.opts, mark.start_row, mark.start_col
    local s, b = o.end_row or r, o.end_col
    local kind, chunks = mark.conceal, o.virt_text
    if concealed_lines[r] then
      chunks = nil
    elseif o.hl_eol then
      highlight(o.hl_group, r, 0, r, 0, true)
    elseif o.hl_group and b then
      highlight(o.hl_group, r, a, s, b, false)
      if o.hl_group == "@markup.quote.markdown" then
        -- Use the block, not just '>' markers, so continuation lines are
        -- included. Its end row can contain the next list item's indentation.
        -- Nested quotes share one fill. Headings and code keep their own.
        local last = math.min(view.last, math.max(r, s - 1))
        for row = math.max(view.first, r), last do
          quotes[row] = quotes[row] or {}
          if not shaded[row] and not concealed_lines[row] then
            highlight("RenderMarkdownQuoteBg", row, 0, row, 0, true)
            shaded[row] = true
          end
        end
      end
    end
    local hide = o.conceal
    if chunks then
      local text, hl = chunks[1][1], chunks[1][2]
      if o.virt_text_pos == "eol_right_align" then
        if r >= view.first and r <= view.last then
          local label = style(hl)
          label.contentText = text
          table.insert(view.labels, { r, label })
        end
        text = ""
      elseif kind == "bullet" and link_bullets[r] then
        -- The source remains an unordered item, but its only content is a
        -- link. Replace the normal bullet with the chosen distinct symbol.
        text, hl, hide, b = vim.fn.nr2char(0x2192), "RenderMarkdownLink", "", a + 1
      elseif kind == "bullet" and layout.markers[r] then
        -- Keep the authored list marker. An injected replacement can share
        -- the invisible span of the concealed source marker in Monaco.
        text, hide = "", nil
      elseif kind == "link" then
        -- Do not inject a platform-dependent icon into the wrapped source.
        text, hide = "", nil
      elseif kind == "quote" then
        local rails = quotes[r] or {}
        quotes[r] = rails
        local source = line(r)
        local x = vim.fn.strdisplaywidth(source:sub(1, a))
        local body = source:match("^[ \t]*()", a + 2)
        quote_body[r] = math.max(quote_body[r] or 1, body)
        indents[r] = vim.fn.strdisplaywidth(source:sub(1, quote_body[r] - 1))
        rails[#rails + 1] = { col(r, a), x, style(hl).color or color(theme.current.quote) }
        text, hide = "", nil
      elseif kind == "code_language" or kind == "code_border" then
        if kind == "code_border" then text = "" end
        b, hide = #line(r), ""
      elseif kind == "dash" then
        highlight("RenderMarkdownDash", r, 0, r, 0, true)
        text, b, hide = "", #line(r), ""
      elseif kind == "callout" then
        if hide then text = text:match("^%S+") end
        hide = ""
      elseif kind == "check_icon" then
        -- Custom checkboxes may split padding into a separate inline mark.
        -- Only the overlay replaces source text. Never hide task body text.
        if o.virt_text_pos == "overlay" then
          if chunks[2] then text = text .. chunks[2][1] end
          b, hide = a + 3, ""
        elseif text:match("^ +$") then
          text = "" -- the custom marker already retains its separating space
        end
      elseif o.virt_text_pos == "overlay" then
        b = a + vim.fn.strdisplaywidth(text)
        hide = ""
      end
      if text ~= "" then insert(r, a, text, hl) end
    end
    if hide and b and s == r and b > a then
      if mark.link then
        local start, finish = unpack(mark.link)
        local source = line(r)
        local x, y = a, b
        if source:sub(a + 1, a + 1) == "<" and source:sub(b, b) == ">" then x, y = a + 1, b - 1 end
        if y > x then
          local prefix = source:sub(1, start)
          local standalone = source:sub(finish + 1):match("^%s*$")
            and (prefix:match("^%s*$") or prefix:match("^%s*[-+*]%s+$") or prefix:match("^%s*%d+[.)]%s+$"))
          local indent = standalone and vim.fn.strdisplaywidth(prefix) or -1
          table.insert(view.links, { r, col(r, x), col(r, y), col(r, start), col(r, finish), indent })
        end
      end
      table.insert(view.hidden, { r, col(r, a), col(r, b) })
      if hide ~= "" then insert(r, a, hide) end
    end
  end
  -- Lazy continuation lines have no '>' of their own. Inherit the previous
  -- row's rails without hiding any source characters on the continuation.
  view.quotes = {}
  local previous, indent, ordered, scope
  for row = view.first, view.last do
    local rails = quotes[row]
    if not rails then
      previous, indent, ordered, scope = nil, nil, nil, nil
    elseif not concealed_lines[row] then
      local explicit = #rails > 0
      if explicit then
        table.sort(rails, function(a, b) return a[1] < b[1] end)
        indent = indents[row]
      else
        rails = previous or { { 0, 0, color(theme.current.quote) } }
        indent = indent or 2
      end
      previous = rails
      local source, extra, wrap_indent = line(row), 0, indent
      -- Match an outline label only below its numbered parent and at the
      -- same source indent and quote depth. It remains plain Markdown text.
      local columns = {}
      for _, rail in ipairs(rails) do columns[#columns + 1] = rail[2] end
      local key = table.concat(columns, ":")
      if key ~= scope then ordered, scope = {}, key end
      local marker, body = layout.markers[row], quote_body[row]
      if marker then
        local a, b = marker[1], marker[2]
        local pos = vim.fn.strdisplaywidth(source:sub(1, a))
        local token = source:sub(a + 1, b)
        local number = token:match("^(%d+)[.)][ \t]+$")
        wrap_indent = vim.fn.strdisplaywidth(source:sub(1, b))
        local stop = a + #(token:gsub("[ \t]+$", ""))
        highlight("RenderMarkdownBullet", row, a, row, stop, false)
        for level in pairs(ordered) do
          if level >= pos then ordered[level] = nil end
        end
        if number then ordered[pos] = { number, math.max(wrap_indent - pos, 2) } end
      elseif body and layout.text[row] then
        local label, first, stop = source:sub(body):match("^((%d+)%.[%d.]+)[ \t]+()")
        local parent = ordered[indent]
        if label and parent and first == parent[1] then
          local path = label:gsub("%.$", "")
          if not path:find("..", 1, true) and path:match("%.%d+$") then
            local _, levels = path:gsub("%.", "")
            extra = levels * parent[2]
            wrap_indent = vim.fn.strdisplaywidth(source:sub(1, body + stop - 2)) + extra
            highlight("RenderMarkdownBullet", row, body - 1, row, body + #label - 1, false)
          end
        end
      elseif body then
        ordered = {}
      end
      table.insert(view.quotes, { row, rails, explicit, wrap_indent, extra })
    end
  end
end

-- Parse the editor viewport with a margin so normal scrolling needs no RPC.
local function parse(ctx)
  local buf = ctx.buf
  local context, parser = Context.get(buf), vim.treesitter.get_parser(buf)
  local rows = vim.b[buf].markdown_view or context.view.ranges[1]
  local bottom = api.nvim_buf_line_count(buf) - 1
  local prefetch_rows = 80
  local first = math.max(0, math.min(rows[1], bottom) - prefetch_rows)
  local last = math.min(bottom, rows[2] + prefetch_rows)
  local view = { buf = buf, first = first, last = last, groups = {}, hidden = {}, inserts = {}, labels = {}, links = {} }
  view.palette = theme.id
  local link, address = theme.vscode_link_colors(theme.current)
  view.linkColor, view.linkAddressColor = color(link), color(address)
  if not theme.is_night then
    view.base = { color = color(theme.current.fg), backgroundColor = color(theme.current.bg) }
  end
  local original = context.view.ranges
  -- Measure complete tables, including hidden inline link targets outside
  -- the prefetch margin. Only draw rows in the requested viewport.
  view.tables = pipe_tables.collect(ctx, first, last)
  local top, finish = first, last
  for _, block in ipairs(view.tables) do
    top = math.min(top, block.rows[1].row)
    finish = math.max(finish, block.rows[#block.rows].row)
  end
  context.view.ranges = { { top, finish + 1 } }
  parser:parse({ top, finish + 1 })
  local marks = {}
  local function collect(c, language)
    vim.list_extend(marks, require("render-markdown.handler." .. language).parse(c))
    syntax(c, language, marks)
  end
  local inline = parser:children().markdown_inline
  if inline then
    for _, tree in pairs(inline:trees()) do
      if context.view:overlaps(tree:root()) then
        collect({ buf = buf, root = tree:root() }, "markdown_inline")
      end
    end
  end
  collect(ctx, "markdown")
  local layout = { markers = {}, text = {} }
  context.view:nodes(ctx.root, quote_layout, function(capture, node)
    local r, a, s, b = node.start_row, node.start_col, node.end_row, node.end_col
    if capture == "marker" and r == s then
      if node:parent("block_quote") then layout.markers[r] = { a, b } end
    elseif capture == "text" then
      for row = math.max(r, first), math.min(last, b == 0 and s - 1 or s) do
        layout.text[row] = true
      end
    end
  end)
  vim.list_extend(marks, require("render-markdown.dotfiles.heading_details").parse(ctx))
  context.view.ranges = original
  project(view, marks, layout)
  if #view.tables > 0 then
    view.tableColors = { head = color(theme.current.heading), row = color(theme.current.row), text = color(theme.current.fg) }
    pipe_tables.prepare(view)
  end
  views[context] = view
  return {}
end

-- A theme change doesn't edit the buffer, so cached decorations must be rebuilt.
function M.refresh()
  local manager = require("render-markdown.core.manager")
  local seen = {}
  for _, win in ipairs(api.nvim_list_wins()) do
    local buf = api.nvim_win_get_buf(win)
    if not seen[buf] and manager.attached(buf) and vim.b[buf].vscode_uri then
      seen[buf] = true
      require("render-markdown").render({ buf = buf, win = win })
    end
  end
end

function M.scroll(buf, first, last)
  if not api.nvim_buf_is_loaded(buf) or not vim.b[buf].vscode_uri
    or not require("render-markdown.core.manager").attached(buf) then return end
  vim.b[buf].markdown_view = { first, last }
  require("render-markdown").render({ buf = buf })
end

function M.configure(opts)
  -- The plugin's leading-edge throttle can miss the last key before Esc.
  -- The editor bridge already skips unchanged decoration groups.
  opts.debounce = 0
  -- VS Code wraps independently of the hidden Neovim window's left column.
  opts.render = { horizontal_scroll = true }
  -- Native virtual padding and pipe glyphs cannot follow Monaco soft wraps.
  opts.pipe_table = { enabled = false }
  opts.change_events = { "BufWinEnter" }
  -- Inline injections must be processed before block layout (tables, callouts).
  opts.custom_handlers = {
    markdown = { parse = parse },
    markdown_inline = { parse = function() return {} end },
  }
  opts.on = {
    render = function(ev)
      local view = views[Context.get(ev.buf)]
      local uri = vim.b[ev.buf].vscode_uri
      if not view or not uri then return end
      local editing = vim.fn.mode() == "i" and api.nvim_win_get_cursor(ev.win)[1] - 1 or -1
      if view.editing == editing then return end
      view.editing, view.uri = editing, uri
      require("vscode").eval_async(decorate, { args = view })
    end,
    clear = function(ev)
      local ok, context = pcall(Context.get, ev.buf)
      local view = ok and views[context]
      -- render-markdown clears extmarks between parse() and on.render().
      -- A fresh view hasn't been sent yet. Keep the previous frame visible
      -- until its replacement arrives. A standalone disable still clears it.
      if view and view.editing == nil then return end
      if view then view.editing = nil end
      local uri = vim.b[ev.buf].vscode_uri
      if uri then require("vscode").eval_async(decorate, { args = { uri = uri } }) end
    end,
  }
end

return M
