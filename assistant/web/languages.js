// How the general engine reads each language. Regular expressions run on code without comments and strings.
// Groups: n = name, t = declared type, v = constructed type, p = parents, r = receiver (Go), k = kind.
const c = { line: ["//"], block: [["/*", "*/"]], quotes: "\"'" };
const hash = { line: ["#"], block: [], quotes: "\"'" };

const TYPE = String.raw`[A-Za-z_][\w.:]*(?:<[^;={}()\n]*>)?(?:\[\])*[?!]?`;
const colonVar = (words) => new RegExp(String.raw`\b(?:${words})\s+(?<n>[A-Za-z_]\w*)[ \t]*(?::[ \t]*(?<t>[^=\n{;,)]+))?(?:=[ \t]*(?:(?:try[?!]?|await|new)[ \t]+)*(?<v>[A-Z][\w.]*)[ \t]*[({<])?`, "g");
const colonParameter = /(?<n>[A-Za-z_]\w*)[ \t]*:[ \t]*(?:inout |borrowing |consuming |@escaping |any |some |&'?\w* ?(?:mut )?|mut )*(?<t>[A-Z][\w.<>?]*)/g;
const arrow = /^[^{};=]*?->[ \t]*(?:&(?:'\w+ )?(?:mut )?|any |some |impl |dyn )?(?<t>[A-Za-z_][\w.:]*(?:<[^{\n]*?>)?\??)/;
const colon = /^\s*:\s*\??(?<t>[A-Za-z_][\w.]*(?:<[^{=\n]*>)?\??)/;

const cFamily = (types, extra = {}) => ({ ...c, scope: "brace", cStyle: true, types, separators: /(?:\?\.|\.|->|::)$/, ...extra });
const classes = String.raw`\b(?<k>class|interface|enum|record|struct|union|trait|module|namespace|mixin|extension|contract|library|object)\s+(?<n>[A-Za-z_]\w*)`;
const javaTypes = [new RegExp(classes + String.raw`(?:<[^{>]*>)?(?:\s*\([^)]*\))?(?<p>(?:\s*(?:extends|implements|with|on|:|,|public|private|protected|virtual|[\w.<>]+))*)\s*(?=\{)`, "g")];

export const languages = {
  swift: { ...c, scope: "brace", self: /^(?:self|Self)$/, block: [["/*", "*/"]], quotes: "\"",
    types: [/\b(?<k>class|struct|enum|actor|protocol|extension)\s+(?<n>[A-Z][\w.]*)(?:<[^>{]*>)?\s*(?::\s*(?<p>[^{]+?))?\s*(?=\{)/g],
    functions: [/\bfunc\s+(?<n>[A-Za-z_]\w*)/g], returns: arrow,
    variables: [colonVar("let|var")], parameters: colonParameter,
    cases: /\bcase\s+(?<n>[a-z]\w*(?:[ \t]*\([^)\n]*\))?(?:[ \t]*=[ \t]*[^,\n}]+)?(?:,\s*[a-z]\w*(?:[ \t]*\([^)\n]*\))?(?:[ \t]*=[ \t]*[^,\n}]+)?)*)(?=\s*(?:\n|\}|$))(?!\s*:)/g },
  kotlin: { ...c, scope: "brace", self: /^this$/,
    types: [/\b(?<k>class|interface|object)\s+(?<n>[A-Z]\w*)(?:<[^>{]*>)?(?:\s*(?:private |internal )?(?:constructor)?\s*\([^{}]*?\))?(?:\s*:\s*(?<p>[^{\n]+))?/g],
    functions: [/\bfun\s+(?:<[^>]*>\s*)?(?:(?<r>[A-Z]\w*)(?:<[^>]*>)?\??\.)?(?<n>\w+)/g], returns: colon,
    variables: [colonVar("val|var")], parameters: colonParameter },
  scala: { ...c, scope: "brace", self: /^this$/,
    types: [/\b(?<k>class|trait|object|enum)\s+(?<n>[A-Z]\w*)(?:\[[^\]]*\])?(?:\s*\([^{}]*?\))?(?:\s*extends\s+(?<p>[^{\n]+))?/g],
    functions: [/\bdef\s+(?<n>\w+)/g], returns: colon, variables: [colonVar("val|var|given")], parameters: colonParameter },
  rust: { ...c, quotes: "\"", scope: "brace", self: /^(?:self|Self)$/, separators: /(?:\.|::)$/,
    types: [/\bimpl(?:<[^{]*?>)?\s+(?:(?<p>[\w:]+)(?:<[^{]*?>)?\s+for\s+)?(?<n>[A-Z]\w*)[^{;]*(?=\{)/g,
            /\b(?<k>struct|enum|trait|union)\s+(?<n>[A-Z]\w*)/g],
    functions: [/\bfn\s+(?<n>\w+)/g], returns: arrow,
    variables: [/\b(?:let|const|static)\s+(?:mut\s+)?(?<n>[A-Za-z_]\w*)\s*(?::\s*(?<t>[^=;\n]+))?(?:=\s*&?(?:mut )?(?<v>[A-Z]\w*)\s*(?:::|\{|\())?/g],
    parameters: colonParameter, fields: /^[ \t]*(?:pub(?:\([^)]*\))?\s+)?(?<n>[a-z_]\w*)\s*:\s*(?<t>[^,\n]+),?[ \t]*$/gm,
    cases: /^[ \t]*(?<n>[A-Z]\w*)[ \t]*(?=[,({\n]|$)/gm },
  go: { ...c, quotes: "\"'`", scope: "brace",
    types: [/\btype\s+(?<n>[A-Za-z_]\w*)(?:\[[^\]]*\])?\s+(?<k>struct|interface)/g, /\btype\s+(?<n>[A-Za-z_]\w*)\s+(?!struct|interface)[\w.\[\]*]+/g],
    functions: [/\bfunc\s+(?:\(\s*\w*\s*\*?(?<r>[A-Za-z_]\w*)[^)]*\)\s*)?(?<n>[A-Za-z_]\w*)/g], returns: /^\s*\(?\s*\*?(?<t>[A-Za-z_][\w.]*)/,
    variables: [/\b(?:var|const)\s+(?<n>[A-Za-z_]\w*)(?:[ \t]+\*?(?<t>[A-Za-z_][\w.]*))?/g,
                /(?<n>[A-Za-z_]\w*)(?:\s*,\s*\w+)*\s*:=\s*(?:&?(?<v>[A-Za-z_][\w.]*)\s*\{|(?<call>[A-Za-z_][\w.]*)\()?/g],
    parameters: /(?<n>[a-z_]\w*)\s+\*?(?<t>[A-Za-z_][\w.]*)(?=\s*[,)])/g,
    fields: /^[ \t]*(?<n>[A-Za-z_]\w*)[ \t]+(?:\[\])?\*?(?<t>[A-Za-z_][\w.]*)[ \t]*$/gm },
  java: cFamily(javaTypes, { self: /^this$/, separators: /(?:\.|::)$/ }),
  groovy: cFamily(javaTypes, { self: /^this$/, functions: [/\bdef\s+(?<n>\w+)(?=\s*\()/g], variables: [/\bdef\s+(?<n>\w+)(?:\s*=\s*new\s+(?<v>\w+))?/g] }),
  dart: cFamily(javaTypes, { self: /^this$/, variables: [/\b(?:var|final|const|late)\s+(?:(?<t>[A-Z][\w<>?]*)\s+)?(?<n>[a-z_]\w*)\s*(?:=\s*(?:await |const |new )*(?<v>[A-Z]\w*)[.(])?/g] }),
  c: cFamily([/\b(?<k>struct|union|enum|class|namespace)\s+(?<n>[A-Za-z_]\w*)(?:\s*final)?(?:\s*:\s*(?<p>[^{;]+))?\s*(?=\{)/g],
    { self: /^this$/, scoped: /([A-Za-z_]\w*)(?:<[^>]*>)?::~?$/, macros: /^[ \t]*#[ \t]*define[ \t]+(?<n>\w+)/gm, typedefs: /\}\s*(?<n>[A-Za-z_]\w*)\s*;/g }),
  objc: cFamily([/@(?<k>interface|implementation|protocol)\s+(?<n>\w+)(?:\s*:\s*(?<p>\w+))?/g],
    { self: /^self$/, until: /@end\b/g, functions: [/^[ \t]*[-+]\s*\([^)]*\)\s*(?<n>\w+)/gm],
      variables: [/@property\s*(?:\([^)]*\))?\s*(?<t>\w+)[\s*<>\w]*?[\s*](?<n>\w+)\s*;/g], macros: /^[ \t]*#[ \t]*define[ \t]+(?<n>\w+)/gm }),
  solidity: cFamily(javaTypes, { functions: [/\b(?:function|modifier|event|error)\s+(?<n>\w+)/g] }),
  php: { line: ["//", "#"], block: [["/*", "*/"]], quotes: "\"'", scope: "brace", self: /^\$(?:this)$|^(?:self|static)$/, separators: /(?:\?->|->|::)$/, sigil: "$",
    types: [/\b(?<k>class|interface|trait|enum)\s+(?<n>[A-Z]\w*)(?<p>(?:\s*(?:extends|implements|,|:|[\w\\]+))*)\s*(?=\{)/g],
    functions: [/\bfunction\s+&?(?<n>\w+)/g], returns: colon,
    variables: [/(?:\b(?:public|private|protected|static|readonly|var)\s+)+\??(?<t>[\w\\]+)?\s*(?<n>\$\w+)/g, /(?<n>\$\w+)\s*=\s*(?:new\s+(?<v>[\w\\]+))?/g, /\bconst\s+(?<n>[A-Z_]\w*)\s*=/g],
    parameters: /\??(?<t>[A-Za-z_\\][\w\\]*)\s+&?(?<n>\$\w+)/g },
  ruby: { ...hash, block: [["\n=begin", "\n=end"]], scope: "indent", self: /^self$/, separators: /(?:&\.|\.|::)$/,
    types: [/\b(?<k>class|module)\s+(?<n>[A-Z][\w:]*)(?:\s*<\s*(?<p>[\w:]+))?/g], functions: [/\bdef\s+(?:self\.)?(?<n>[a-z_]\w*[?!]?)/g],
    variables: [/(?<![\w.])(?<n>@{0,2}[a-z_]\w*)\s*(?:\|\|)?=(?![=~>])\s*(?:(?<v>[A-Z][\w:]*)\.new)?/g, /^\s*(?<n>[A-Z][A-Z_0-9]+)\s*=/gm],
    symbols: /\battr_(?:accessor|reader|writer)\s+(?<list>:[^\n]+)/g },
  python: { ...hash, block: [["\"\"\"", "\"\"\""], ["'''", "'''"]], scope: "indent", self: /^(?:self|cls)$/,
    types: [/\b(?<k>class)\s+(?<n>\w+)(?:\((?<p>[^)]*)\))?/g], functions: [/\bdef\s+(?<n>\w+)/g], returns: arrow,
    variables: [/(?<![\w.=])(?<n>(?:self\.)?[A-Za-z_]\w*)\s*(?::\s*(?<t>[^=\n]+))?=(?!=)\s*(?:await )?(?<v>[A-Z][\w.]*)?/g], parameters: colonParameter },
  lua: { line: ["--"], block: [["--[[", "]]"], ["[[", "]]"]], quotes: "\"'", scope: "indent", self: /^self$/, separators: /[.:]$/,
    types: [], functions: [/\bfunction\s+(?:(?<r>[A-Za-z_]\w*)[.:])?(?<n>\w+)/g, /(?:(?<r>[A-Za-z_]\w*)\.)?(?<n>\w+)\s*=\s*function\b/g],
    variables: [/\blocal\s+(?<n>[A-Za-z_]\w*)(?:\s*=\s*(?:setmetatable\([^,]*,\s*)?(?<v>[A-Z]\w*))?/g, /(?<![\w.])(?<r>[A-Za-z_]\w*)\.(?<n>\w+)\s*=(?!=)/g] },
  elixir: { ...hash, block: [["\"\"\"", "\"\"\""]], scope: "indent", types: [/\b(?<k>defmodule|defprotocol|defimpl)\s+(?<n>[A-Z][\w.]*)/g],
    functions: [/\bdef(?:p|macro|macrop|delegate|guard)?\s+(?<n>[a-z_]\w*[?!]?)/g], variables: [/(?<![\w.])(?<n>@?[a-z_]\w*)\s*=(?![=~>])/g] },
  erlang: { line: ["%"], block: [], quotes: "\"", scope: "none", types: [/^-(?<k>record)\((?<n>\w+)/gm], functions: [/^(?<n>[a-z]\w*)(?=\()/gm], separators: /:$/ },
  haskell: { line: ["--"], block: [["{-", "-}"]], quotes: "\"", scope: "none", types: [/^(?<k>data|newtype|type|class)\s+(?:\([^)]*\)\s*=>\s*|\w+\s+\w+\s*=>\s*)?(?<n>[A-Z]\w*)/gm], functions: [/^(?<n>[a-z_][\w']*)\s*(?=::)/gm] },
  ocaml: { line: [], block: [["(*", "*)"]], quotes: "\"", scope: "none", types: [/\b(?<k>type|module)\s+(?:rec\s+)?(?<n>\w+)/g], functions: [/\blet\s+(?:rec\s+)?(?<n>[a-z_][\w']*)/g] },
  fsharp: { line: ["//"], block: [["(*", "*)"]], quotes: "\"", scope: "indent", types: [/\b(?<k>type|module)\s+(?:private |internal |rec )?(?<n>[\w.]+)/g],
    functions: [/\b(?:member|override|default)\s+(?:private )?\w+\.(?<n>\w+)/g, /\blet\s+(?:rec |inline |mutable |private )*(?<n>[a-z_]\w*)/g] },
  clojure: { line: [";"], block: [], quotes: "\"", scope: "none", word: "[\\w\\-!?*+<>=/.]", types: [/\((?<k>defrecord|deftype|defprotocol)\s+(?<n>[\w-]+)/g],
    functions: [/\((?:defn-?|defmacro|defmulti|def|defun|define|defvar|defparameter)\s+\(?(?<n>[\w\-!?*+<>=/]+)/g], separators: /(?!)/ },
  shell: { ...hash, line: ["#"], quotes: "'", scope: "none", types: [], functions: [/^[ \t]*(?:function\s+)?(?<n>[\w-]+)\s*\(\)/gm, /\bfunction\s+(?<n>[\w-]+)/g],
    variables: [/(?:^|[;\s])(?:export\s+|local\s+|readonly\s+|declare\s+(?:-\w+\s+)?)?(?<n>[A-Za-z_]\w*)=/gm, /\bfor\s+(?<n>\w+)\s+in\b/g], separators: /(?!)/ },
  powershell: { line: ["#"], block: [["<#", "#>"]], quotes: "\"'", scope: "brace", sigil: "$", types: [/\b(?<k>class|enum)\s+(?<n>\w+)(?:\s*:\s*(?<p>\w+))?/gi],
    functions: [/\b(?:function|filter)\s+(?<n>[\w-]+)/gi], variables: [/(?<n>\$\w+)\s*=\s*(?:\[(?<v>\w+)\]::new)?/g], word: "[\\w-]" },
  perl: { ...hash, quotes: "\"'", scope: "none", sigil: "$@%", types: [/\b(?<k>package)\s+(?<n>[\w:]+)/g], functions: [/\bsub\s+(?<n>\w+)/g],
    variables: [/\b(?:my|our|local)\s+\(?(?<n>[$@%]\w+)/g], separators: /->$/ },
  r: { ...hash, scope: "none", types: [], functions: [/(?<n>[A-Za-z_.][\w.]*)\s*(?:<-|=)\s*function\b/g], variables: [/(?<n>[A-Za-z_.][\w.]*)\s*(?:<-|(?<![<>!=])=(?!=))/g], separators: /[$@]$/ },
  julia: { ...hash, block: [["#=", "=#"]], quotes: "\"", scope: "indent", types: [/\b(?<k>struct|module|abstract type)\s+(?<n>\w+)/g], functions: [/\b(?:function|macro)\s+(?:\w+\.)?(?<n>\w+!?)/g, /^(?<n>\w+!?)\([^)\n]*\)\s*=(?!=)/gm],
    variables: [/(?<![\w.])(?<n>[A-Za-z_]\w*)\s*=(?!=)\s*(?:(?<v>[A-Z]\w*)\()?/g], fields: /^[ \t]+(?<n>\w+)::(?<t>[\w.]+)/gm },
  nim: { ...hash, quotes: "\"", scope: "indent", types: [/^\s*(?<n>[A-Z]\w*)\*?\s*=\s*(?:ref\s+)?(?<k>object|enum|tuple)/gm], functions: [/\b(?:proc|func|method|template|macro|iterator)\s+(?<n>\w+)/g], returns: colon,
    variables: [colonVar("let|var|const")], parameters: colonParameter },
  zig: { ...c, quotes: "\"", scope: "brace", types: [/\bconst\s+(?<n>[A-Z]\w*)\s*=\s*(?:packed |extern )?(?<k>struct|enum|union|error)\b/g], functions: [/\bfn\s+(?<n>\w+)/g],
    variables: [/\b(?:const|var)\s+(?<n>\w+)\s*(?::\s*(?<t>[\w.]+))?/g], parameters: colonParameter, fields: /^[ \t]*(?<n>[a-z_]\w*)\s*:\s*(?<t>[^,=\n]+)/gm },
  visualbasic: { line: ["'"], block: [], quotes: "\"", scope: "indent", self: /^Me$/i, types: [/\b(?<k>Class|Module|Structure|Interface|Enum)\s+(?<n>\w+)/gi], functions: [/\b(?:Sub|Function|Property)\s+(?<n>\w+)/gi],
    variables: [/\b(?:Dim|Public|Private|Const|Friend|Static)\s+(?!Sub|Function|Class|Property)(?:Shared |ReadOnly )*(?<n>\w+)\s+As\s+(?:New\s+)?(?<t>\w+)/gi] },
  pascal: { line: ["//"], block: [["{", "}"], ["(*", "*)"]], quotes: "'", scope: "indent", self: /^self$/i, types: [/\b(?<n>T\w+)\s*=\s*(?:packed\s+)?(?<k>class|record|interface)(?:\((?<p>[^)]*)\))?/gi],
    functions: [/\b(?:procedure|function|constructor|destructor)\s+(?:(?<r>\w+)\.)?(?<n>\w+)/gi], variables: [/^\s*(?<n>\w+)\s*:\s*(?<t>\w+)\s*;/gm] },
  fortran: { line: ["!"], block: [], quotes: "\"'", scope: "none", types: [/\b(?<k>module|type)\s*(?:::)?\s*(?<n>\w+)/gi], functions: [/\b(?:subroutine|function|program)\s+(?<n>\w+)/gi], variables: [/::\s*(?<n>\w+)/g], separators: /%$/ },
  sql: { line: ["--", "#"], block: [["/*", "*/"]], quotes: "'", scope: "none", types: [/\bcreate\s+(?:or\s+replace\s+)?(?:temp(?:orary)?\s+)?(?<k>table|view|type|materialized view)\s+(?:if\s+not\s+exists\s+)?[`"\[]?(?:\w+[`"\]]?\.[`"\[]?)?(?<n>\w+)/gi],
    functions: [/\bcreate\s+(?:or\s+replace\s+)?(?:function|procedure|trigger|index)\s+(?:if\s+not\s+exists\s+)?(?<n>\w+)/gi], columns: true },
  proto: { ...c, scope: "brace", types: [/\b(?<k>message|enum|service)\s+(?<n>\w+)/g], functions: [/\brpc\s+(?<n>\w+)/g], variables: [/(?<t>[\w.]+)\s+(?<n>\w+)\s*=\s*\d+/g] },
  graphql: { ...hash, scope: "brace", types: [/\b(?<k>type|interface|enum|input|union|scalar)\s+(?<n>\w+)/g], functions: [], fields: /^[ \t]*(?<n>\w+)(?:\([^)]*\))?\s*:\s*\[?(?<t>\w+)/gm },
  terraform: { line: ["#", "//"], block: [["/*", "*/"]], quotes: "", scope: "none", types: [/\b(?<k>resource|data)\s+"\w+"\s+"(?<n>\w+)"/g], functions: [],
    variables: [/\b(?:variable|output|module|provider)\s+"(?<n>\w+)"/g, /^[ \t]*(?<n>\w+)\s*=/gm] },
  css: { line: [], block: [["/*", "*/"]], quotes: "\"'", scope: "none", word: "[\\w-]", types: [], functions: [/@mixin\s+(?<n>[\w-]+)/g, /@function\s+(?<n>[\w-]+)/g],
    variables: [/(?<n>--[\w-]+)\s*:/g, /(?<n>[$@][\w-]+)\s*:/g], separators: /(?!)/ },
};

const extensions = {
  swift: "swift", kotlin: "kt kts", scala: "scala sc", rust: "rs", go: "go", java: "java", groovy: "groovy gradle", dart: "dart",
  c: "c h cc cpp cxx hh hpp hxx ino cu cl metal glsl hlsl vert frag d", objc: "m mm", solidity: "sol", php: "php phtml", ruby: "rb rake gemspec podspec", python: "py pyi pyx gd",
  lua: "lua luau", elixir: "ex exs", erlang: "erl hrl", haskell: "hs", ocaml: "ml mli", fsharp: "fs fsx", clojure: "clj cljs cljc edn lisp el scm rkt",
  shell: "sh bash zsh fish ksh", powershell: "ps1 psm1 psd1", perl: "pl pm t", r: "r", julia: "jl", nim: "nim cr", zig: "zig", visualbasic: "vb vbs bas",
  pascal: "pas pp dpr", fortran: "f f90 f95 f03 for", sql: "sql", proto: "proto", graphql: "graphql gql", terraform: "tf tfvars hcl", css: "css scss sass less",
};
const byExtension = new Map(Object.entries(extensions).flatMap(([name, list]) => list.split(" ").map((extension) => [extension, name])));

export const extensionOf = (path) => /\.([^./]+)$/.exec(path)?.[1].toLowerCase() ?? path.split("/").pop().toLowerCase();
export const languageOf = (path) => languages[byExtension.get(extensionOf(path))] ?? null;
export { TYPE };
