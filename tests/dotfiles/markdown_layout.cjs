// Run with node tests/dotfiles/markdown_layout.cjs. Exercise the JS sent to VS Code.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const source = fs.readFileSync(path.join(__dirname, "../../lua/render-markdown/dotfiles/vscode.lua"), "utf8");
const decorate = new Function("vscode", "args", source.match(/local decorate = \[\[([\s\S]*?)\]\]/)[1]);

let split, change, edit, selection;
const uri = "file:///example.md";
const text = "## " + "长标题 😀 ".repeat(25);
const end = { line: 0, character: text.length };
const quoteText = "> " + "\u4e2d\u6587\u{1f642}".repeat(40);
const rowText = line => line === 3 ? quoteText : line === 7 ? ">" : text;
const document = { uri, lineCount: 8, lineAt: line => ({
  text: rowText(line), range: { end: line ? {line, character: rowText(line).length} : end }
}) };
function editor() {
  return {
    document, visibleRanges: [], applied: new Map(), writes: 0,
    setDecorations(type, ranges) {
      this.writes++;
      if (ranges.length) this.applied.set(type, ranges);
      else this.applied.delete(type);
      if (type.after) this.labels = ranges;
    },
  };
}
const first = editor(), second = editor();
const config = { wordWrap: "wordWrapColumn", wordWrapColumn: 73 };
const vscode = {
  MarkdownString: class {
    value = "";
    appendText(value) { this.value += value; }
    appendMarkdown(value) { this.value += value; }
  },
  Range: class {
    constructor(a,b,c,d) {
      this.start = c === undefined ? a : { line: a, character: b };
      this.end = c === undefined ? b : { line: c, character: d };
    }
  },
  DecorationRangeBehavior: { ClosedClosed: 1 },
  window: {
    visibleTextEditors: [first],
    createTextEditorDecorationType: options => ({...options, dispose() { this.disposed = true; }}),
    onDidChangeTextEditorVisibleRanges() {},
    onDidChangeTextEditorSelection(callback) { selection=callback; return {}; },
    onDidChangeVisibleTextEditors(callback) { split = callback; return {}; },
  },
  workspace: {
    onDidChangeTextDocument(callback) { edit = callback; return {}; },
    onDidChangeConfiguration(callback) { change = callback; },
    getConfiguration(section, scope) {
      assert.equal(section, "editor");
      assert.equal(scope, document);
      return { get: (key, fallback) => config[key] ?? fallback };
    },
  },
};
const groups = [
  {style: {isWholeLine:true, backgroundColor:"#24435c",borderWidth:"0 0 2px 0"}, ranges:[[0,0,0,0]]},
  {style: {isWholeLine:true, backgroundColor:"#382f50"}, ranges:[[1,0,1,0]]},
  {style: {isWholeLine:true, backgroundColor:"#102b3e"}, ranges:[[2,0,2,0]]},
  {style: {isWholeLine:true, backgroundColor:"#16252f"}, ranges:[[3,0,3,0]]},
  {style: {isWholeLine:true, borderStyle:"solid",borderWidth:"0 0 1px 0"}, ranges:[[4,0,4,0]]},
  {style: {backgroundColor:"#17364a"}, ranges:[[5,3,5,12]]},
];
const payload = { uri, groups, tables: [], inserts: [], hidden: [], labels: [[0, { contentText: "§ 1" }]] };
decorate(vscode, payload);
vscode.window.visibleTextEditors.push(second);
split(vscode.window.visibleTextEditors);
for (const [mode, column, spacing] of [["wordWrapColumn", 73, 0], ["bounded", 104, 1.5], ["on", 56, 0], ["off", 95, 0]]) {
  Object.assign(config, { wordWrap: mode, wordWrapColumn: column, letterSpacing: spacing });
  change({ affectsConfiguration: (key, scope) => key === "editor.wordWrapColumn" && scope === document });
  for (const ed of [first, second]) {
    assert.equal(ed.labels.length, 1);
    const [{ range, renderOptions: { after } }] = ed.labels;
    assert.equal(range.start, end);
    assert.equal(range.end, end);
    assert.match(after.width, /100cqw/);
    assert.equal(after.width.includes(column + "ch"), ["bounded", "wordWrapColumn"].includes(mode));
    assert.match(after.textDecoration, /position:absolute/);
    const bands = [...ed.applied.keys()].filter(t => t.border);
    assert.equal(bands.length, 5, "Expected H1, H2, code, quote and horizontal rule");
    assert.ok(bands.some(t => t.borderWidth === "0 0 1px 0" && t.borderStyle === "solid"));
    assert.ok(bands.some(t => t.borderWidth === "0 0 2px 0"));
    for (const band of bands) {
      assert.ok(band.isWholeLine && !band.disposed);
      const edge = band.border.match(/max-width:calc\((.+)\); /)[1];
      assert.ok(after.width.includes(edge), "Markdown band and label use different wrap metrics");
      if (spacing) assert.ok(edge.includes(column * spacing + "px"));
    }
    assert.ok([...ed.applied.keys()].some(t => t.backgroundColor === "#17364a" && !t.border));
  }
}
const counts = [first.writes, second.writes];
for (const letter of "abc中文") {
  edit({document, contentChanges:[{range:{isSingleLine:true, start:{line:6}},text:letter}]});
  decorate(vscode, {...payload,editing:6});
}
assert.deepEqual([first.writes,second.writes],counts,"Unrelated decorations reset while typing");
edit({document,contentChanges:[{range:{isSingleLine:true,start:{line:2}},text:"x"}]});
decorate(vscode, payload);
assert.equal(first.writes, counts[0]+1, "Edited row should refresh only its own group");
decorate(vscode, { ...payload, editing: 0 });
assert.deepEqual(first.labels, []);
assert.deepEqual(second.labels, []);
decorate(vscode, { ...payload, base: { backgroundColor: "#f5f5f5" } });
for (const ed of [first, second]) {
  const base = [...ed.applied.keys()].find(t => t.backgroundColor === "#f5f5f5");
  assert.ok(base.isWholeLine && !base.border, "Document canvas must stay full width");
}
console.log("PASS Markdown wrap, split editors and stable decorations while typing");

const gold = "#ffcb8b", blue = "#8cf8f7";
const quotes = [
  [3, [[0, 0, gold]], true, 2],
  [4, [[0, 0, gold]], false, 2], // implicit continuation without a leading '>'
  [5, [[0, 0, gold], [2, 2, blue]], true, 4],
  [7, [[0, 0, gold]], true, 1], // empty quoted paragraph
];
const quoted = { ...payload, quotes };
decorate(vscode, quoted);
for (const ed of [first, second]) {
  const entries = [...ed.applied.entries()];
  const rails = entries.filter(([style]) => style.textDecoration?.includes("::before"));
  assert.equal(rails.length, 3);
  for (const [style] of rails) {
    assert.ok(!style.isWholeLine, "A nonempty rail follows inline spans, not Monaco's line overlay");
    assert.match(style.textDecoration, /pointer-events:\s*none;/, "Quote rails must pass mouse clicks to the editor");
    assert.ok(style.textDecoration.includes("position:absolute; inset:0"));
  }
  const [[outer, lines], [nested, nestedLines], [, emptyMarker]] = rails;
  assert.deepEqual(lines.map(r => [r.start.line, r.start.character, r.end.line, r.end.character]),
    [[3,0,3,quoteText.length], [4,0,4,text.length]],
    "Mark the full UTF-16 source range so every visual row carries the rail");
  assert.equal(nestedLines[0].end.character, text.length);
  assert.equal(emptyMarker[0].end.character, 1);
  assert.ok(outer.textDecoration.includes("0ch 0 / 0.55ch 100% no-repeat"));
  assert.ok(nested.textDecoration.includes(blue) && nested.textDecoration.includes("2ch 0 / 0.55ch 100%"));
  const [, markers] = entries.find(([s]) => s.opacity === "0" && !s.letterSpacing);
  assert.deepEqual(markers.map(r => [r.start.line, r.start.character, r.end.character]),
    [[3,0,1], [5,0,1], [5,2,3], [7,0,1]]);
  const indents = entries.filter(([s]) => s.textDecoration?.includes("padding-inline-start"));
  assert.equal(indents.length, 3);
  for (const [style, ranges] of indents) {
    assert.ok(style.textDecoration.includes(".view-line:has("));
    assert.ok(style.textDecoration.includes(({5:"4ch", 7:"1ch"})[ranges[0].start.line] ?? "2ch"));
    assert.ok(ranges.every(r => r.end.character === rowText(r.start.line).length));
  }
}
config.letterSpacing = 1.5;
decorate(vscode, quoted);
assert.ok([...first.applied.keys()].some(t => t.textDecoration?.includes("calc(4ch + 6px)")));
assert.ok([...first.applied.keys()].some(t => t.textDecoration?.includes("calc(2ch + 3px) 0 / 0.55ch")));
decorate(vscode, { ...quoted, editing: 5 });
for (const [style, ranges] of first.applied) {
  if (style.textDecoration?.includes("--dotfiles-quote-indent")) {
    assert.ok(ranges.every(r => r.start.line !== 5), "Quote decoration hides editable Markdown");
  }
}
decorate(vscode, { ...payload, quotes: [[3, [[0, 0, gold]], true, 9, 3]] });
const visualPrefix = [...first.applied].find(([style]) => style.opacity === "0" &&
  style.textDecoration?.includes("--dotfiles-quote-indent:calc(3ch + 4.5px)"));
assert.equal(visualPrefix[1][0].start.character, 0, "The outline inset applies only to the opening row");
assert.ok([...first.applied.keys()].some(style =>
  style.textDecoration?.includes("var(--dotfiles-quote-indent,calc(9ch + 13.5px))")));
decorate(vscode, payload);
assert.ok(![...first.applied.keys()].some(t => t.textDecoration?.includes("::before")));
console.log("PASS continuous quote rails, mouse passthrough, wrapped indentation and insert mode");

const long = "长说明 ".repeat(32) + "end";
const cell = (text, width = text.length) => ({text, width});
const table = {
  align: ["left", "center", "right"],
  rows: [
    {row:0, kind:"head", cells:[cell("Name"),cell("Details"),cell("Size")]},
    {row:1, kind:"rule", cells:[cell("----"),cell(":---:"),cell("---:")]},
    {row:2, kind:"body", cells:[cell("A|B"),cell(long,163),cell("200")]},
  ],
};
const tabular = { ...payload, groups:[], labels:[], first:0, last:7,
  tableColors:{head:"#afc6ff",row:"#aaaaaa",text:"#ffffff"}, tables:[table] };
const grids = ed => [...ed.applied.keys()].filter(t => t.textDecoration?.includes("linear-gradient"));
const edged = ed => grids(ed).filter(t => /border-(top|bottom):1px solid/.test(t.textDecoration));
const items = ed => [...ed.applied.values()].flat();
const cells = ed => items(ed).filter(v => v.renderOptions?.before);
Object.assign(config, {wordWrap:"bounded", wordWrapColumn:80, letterSpacing:0});
decorate(vscode, tabular);
for (const ed of [first,second]) {
  const rails = grids(ed);
  assert.equal(rails.length, 3);
  for (const type of rails) {
    assert.ok(!type.isWholeLine && type.textDecoration.includes("80ch"));
    assert.ok(type.textDecoration.includes("container-type:size"));
    assert.ok(type.textDecoration.includes("bottom:anchor("));
    assert.equal(type.textDecoration.match(/2px 100% no-repeat/g).length, 4);
  }
  assert.equal(rails.filter(t => t.textDecoration.includes("100% 1px no-repeat")).length, 1);
  assert.equal(edged(ed).length, 2);
  const top = edged(ed).find(t => t.textDecoration.includes("border-top"));
  const bottom = edged(ed).find(t => t.textDecoration.includes("border-bottom"));
  assert.equal(ed.applied.get(top)[0].start.line, 0);
  assert.equal(ed.applied.get(bottom)[0].start.line, 2);
  assert.ok(edged(ed).every(t => t.textDecoration.includes("pointer-events:none")));

  const anchors = [...ed.applied.keys()].filter(t => t.border?.includes("anchor-name:"));
  assert.equal(anchors.length, 6);
  assert.equal(ed.applied.get(anchors[5])[0].end.character, text.length);
  const before = cells(ed).map(item => item.renderOptions.before);
  assert.equal(before.length, 6);
  assert.equal(before[4].contentText, long);
  assert.ok(items(ed).some(item => item.hoverMessage?.value.includes("Details · " + long)));
  for (const [i, alignment] of table.align.entries()) {
    assert.equal(before[i].width, before[i+3].width);
    assert.ok(before[i+3].textDecoration.includes("text-align:" + alignment));
    assert.ok(before[i+3].textDecoration.includes("100cqh"));
  }
}
assert.ok(grids(first).every(t => t.textDecoration.includes("min(14cqw, 128px)")));
config["minimap.enabled"] = false;
change({affectsConfiguration: key => key === "editor.minimap"});
assert.ok(grids(first).every(t => !t.textDecoration.includes("14cqw")));
const original = grids(first);
config.wordWrapColumn = 48;
change({affectsConfiguration: key => key === "editor.wordWrapColumn"});
assert.ok(original.every(t => t.disposed));
for (const ed of [first,second]) assert.ok(grids(ed).every(t => !t.disposed && t.textDecoration.includes("48ch")));
decorate(vscode, {...tabular, editing:2});
for (const ed of [first,second]) {
  assert.equal(cells(ed).length, 3);
  assert.ok(items(ed).every(v => (v.range ?? v).start.line !== 2), "Edited table row is still decorated");
}
decorate(vscode, payload);
assert.ok(!grids(first).length && !grids(second).length);
console.log("PASS wrapped table grids, shared columns, hover, resizing and insert mode");

// The destination is dynamically concealed or revealed by actual visual rows.
const linkPayload = {...payload, groups:[], labels:[], tables:[], links:[[3,2,12,0,13,2]], hidden:[[3,0,13]], linkAddressColor:"#7893a5"};
decorate(vscode, linkPayload);
for (const ed of [first,second]) {
  const entries = [...ed.applied.entries()];
  const ends = entries.find(([style]) => style.textDecoration?.includes(".lines-content:has(& ~ &)"));
  assert.ok(ends && ends[1].length === 2);
  assert.ok(entries.some(([style,ranges]) => style.opacity?.includes("--rm-link-wrap-0") && ranges.every(r=>r.start.character>=2 && r.end.character<=12)));
  assert.ok(entries.some(([style]) => style.textDecoration?.includes("padding-inline-start") && style.textDecoration?.includes("--rm-link-target-0")));
  const syntax = entries.filter(([style]) => style.opacity==="0" && style.letterSpacing).flatMap(([,ranges])=>ranges);
  assert.ok(syntax.every(r=>r.end.character<=2 || r.start.character>=12));
}
decorate(vscode, {...linkPayload, editing:3});
assert.ok([...first.applied.keys()].every(style=>!style.textDecoration?.includes("--rm-link-wrap-0")));
console.log("PASS link endpoint detection, destination/markup separation, hanging inset and insert mode");

// Focus only the actual link; the bracket decoration outside rendered links remains native.
first.selection={active:{line:3,character:4}};
second.selection={active:{line:0,character:0}};
decorate(vscode, {...linkPayload,linkColor:"#f5b0a6"});
assert.ok([...first.applied.keys()].some(t=>t.textDecoration?.includes("underline dotted #f5b0a6")));
assert.ok([...first.applied.keys()].some(t=>t.textDecoration?.includes(".bracket-match {border:0")));
assert.ok([...second.applied.keys()].every(t=>!t.textDecoration?.includes(".bracket-match {border:0")));
first.selection.active={line:0,character:0};selection({textEditor:first});
assert.ok([...first.applied.keys()].every(t=>!t.textDecoration?.includes(".bracket-match {border:0")));
console.log("PASS coral link focus, editor-local bracket styling and selection changes");
