///|
/// Shared inputs for the SDK checks and the real-directory Git oracle.
/// Expectations are literal path lists, never computed by the matcher.
#derive(ToJson)
priv struct GitCase {
  name : String
  rules : Map[String, String]
  files : Array[String]
  kept : Array[String]
  fold : Bool
  posix : Bool
}

///|
fn fixtures() -> Array[GitCase] {
  [
    {
      name: "folded candidates retain literal bracket members and escaped uppercase bytes",
      rules: {
        ".gitignore": "one/[A].txt\ntwo/[!A].txt\nthree/\\A.txt\nfour/[A-Z].txt\nfive/[A]/\n*.log\n",
        "five/a/.gitignore": "![a].log\n",
      },
      files: [
        "one/a.txt", "one/sub.txt", "two/A.txt", "three/a.txt", "four/a.txt", "five/a/A.log",
      ],
      kept: ["one/a.txt", "one/sub.txt", "three/a.txt", "five/a/A.log"],
      fold: true,
      posix: false,
    },
    {
      name: "later duplicate reinstates ignore after a narrower exception",
      rules: { ".gitignore": "*.log\n!keep.log\n*.log\n" },
      files: ["keep.log", "sub/keep.log", "other.log", "main.mbt"],
      kept: ["main.mbt"],
      fold: false,
      posix: false,
    },
    {
      name: "removing the earlier occurrence preserves the final decision",
      rules: { ".gitignore": "!keep.log\n*.log\n" },
      files: ["keep.log", "sub/keep.log", "other.log", "main.mbt"],
      kept: ["main.mbt"],
      fold: false,
      posix: false,
    },
    {
      name: "class slashes anchor a rule to its own directory",
      rules: { "src/.gitignore": "[!/]*.txt\n[a\\/].log\n" },
      files: [
        "a.txt", "src/a.txt", "src/sub/a.txt", "src/a.log", "src/b.log", "src/sub/a.log",
      ],
      kept: ["a.txt", "src/sub/a.txt", "src/b.log", "src/sub/a.log"],
      fold: false,
      posix: false,
    },
    {
      name: "wildcard parent blocks the file exception",
      rules: { ".gitignore": "logs/*/\n!logs/*/keep.log\n" },
      files: ["logs/api/keep.log", "logs/web/keep.log", "logs/keep.log"],
      kept: ["logs/keep.log"],
      fold: false,
      posix: false,
    },
    {
      name: "opening one wildcard parent leaves its sibling blocked",
      rules: { ".gitignore": "logs/*/\n!logs/*/keep.log\n!logs/api/\n" },
      files: ["logs/api/keep.log", "logs/web/keep.log", "logs/keep.log"],
      kept: ["logs/api/keep.log", "logs/keep.log"],
      fold: false,
      posix: false,
    },
    {
      name: "whole multi-star segments span zero, one or many directories",
      rules: { ".gitignore": "a/***/y\n****/drop.txt\n!a/i/*****/y\n" },
      files: [
        "a/y", "a/i/y", "a/i/j/y", "b/y", "drop.txt", "b/drop.txt", "a/i/drop.txt",
      ],
      kept: ["a/i/y", "a/i/j/y", "b/y"],
      fold: false,
      posix: false,
    },
    {
      name: "a trailing multi-star excludes contents but not the parent",
      rules: { ".gitignore": "dist/****\n!dist/keep.wasm\n" },
      files: [
        "dist/drop.wasm", "dist/keep.wasm", "dist/sub/drop.wasm", "dist/sub/keep.wasm",
        "keep.wasm",
      ],
      kept: ["dist/keep.wasm", "keep.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "escaped separator requires depth and embedded stars stay local",
      rules: { "pkg/.gitignore": "a/***\\/y\nb/i***/z\n" },
      files: [
        "pkg/a/y", "pkg/a/i/y", "pkg/a/i/j/y", "pkg/b/item/z", "pkg/b/i/j/z", "a/i/y",
      ],
      kept: ["pkg/a/y", "pkg/b/i/j/z", "a/i/y"],
      fold: false,
      posix: false,
    },
    {
      name: "ignore contents and keep a direct child",
      rules: { ".gitignore": "dist/**\n!dist/keep.wasm\n" },
      files: [
        "dist/drop.wasm", "dist/keep.wasm", "dist/sub/drop.wasm", "dist/sub/keep.wasm",
        "keep.wasm",
      ],
      kept: ["dist/keep.wasm", "keep.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "ignoring the parent blocks a direct child exception",
      rules: { ".gitignore": "dist/\n!dist/keep.wasm\n" },
      files: [
        "dist/drop.wasm", "dist/keep.wasm", "dist/sub/drop.wasm", "dist/sub/keep.wasm",
        "keep.wasm",
      ],
      kept: ["keep.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "a descendant directory can still block its child exception",
      rules: { ".gitignore": "dist/**\n!dist/sub/keep.wasm\n" },
      files: [
        "dist/drop.wasm", "dist/keep.wasm", "dist/sub/drop.wasm", "dist/sub/keep.wasm",
        "keep.wasm",
      ],
      kept: ["keep.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "reopen the descendant directory before keeping its child",
      rules: { ".gitignore": "dist/**\n!dist/sub/\n!dist/sub/keep.wasm\n" },
      files: [
        "dist/drop.wasm", "dist/keep.wasm", "dist/sub/drop.wasm", "dist/sub/keep.wasm",
        "keep.wasm",
      ],
      kept: ["dist/sub/keep.wasm", "keep.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "a middle globstar still spans zero or more segments",
      rules: {
        ".gitignore": "apps/**/dist/**\n!apps/dist/keep.wasm\n!apps/web/dist/keep.wasm\n",
      },
      files: [
        "apps/dist/drop.wasm", "apps/dist/keep.wasm", "apps/web/dist/drop.wasm",
        "apps/web/dist/keep.wasm", "other/apps/dist/drop.wasm",
      ],
      kept: [
        "apps/dist/keep.wasm", "apps/web/dist/keep.wasm", "other/apps/dist/drop.wasm",
      ],
      fold: false,
      posix: false,
    },
    {
      name: "nested rules apply only within their scope and can override the root",
      rules: {
        ".gitignore": "keep.wasm\n",
        "lib/.gitignore": "dist/**\n!dist/keep.wasm\n",
      },
      files: [
        "dist/drop.wasm", "dist/keep.wasm", "lib/dist/drop.wasm", "lib/dist/keep.wasm",
      ],
      kept: ["dist/drop.wasm", "lib/dist/keep.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "a directory-only trailing globstar leaves direct files alone",
      rules: { ".gitignore": "dist/**/\n" },
      files: [
        "dist/drop.wasm", "dist/keep.wasm", "dist/sub/drop.wasm", "dist/sub/keep.wasm",
        "keep.wasm",
      ],
      kept: ["dist/drop.wasm", "dist/keep.wasm", "keep.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "UTF-8 BOM and CRLF on both root and nested rule files",
      rules: {
        ".gitignore": "\u{feff}*.log\r\n",
        "docs/.gitignore": "\u{feff}!keep.log\r\n",
      },
      files: [
        "app.log", "keep.log", "docs/app.log", "docs/keep.log", "docs/readme.md",
      ],
      kept: ["docs/keep.log", "docs/readme.md"],
      fold: false,
      posix: false,
    },
    {
      name: "BOM before a first-line comment, literal U+FEFF on the next line",
      rules: { ".gitignore": "\u{feff}# comment\n\u{feff}marked.log\n" },
      files: ["# comment", "marked.log", "\u{feff}marked.log"],
      kept: ["# comment", "marked.log"],
      fold: false,
      posix: false,
    },
    {
      name: "POSIX bracket classes match ASCII names without swallowing brackets",
      rules: {
        ".gitignore": "release-[[:digit:]].zip\nlogs/[![:digit:]].log\ncache/[x[:xdigit:]].tmp\nbad-[![:unknown:]x].tmp\n",
      },
      files: [
        "release-7.zip", "release-d].zip", "logs/7.log", "logs/q.log", "cache/F.tmp",
        "cache/g.tmp", "cache/x.tmp", "bad-q.tmp",
      ],
      kept: ["release-d].zip", "logs/7.log", "cache/g.tmp", "bad-q.tmp"],
      fold: false,
      posix: false,
    },
    {
      name: "repeated separators in rules do not exclude ordinary directories or files",
      rules: {
        ".gitignore": "dist//keep.wasm\n//dist/public.wasm\ndist/sub//\n",
      },
      files: ["dist/keep.wasm", "dist/public.wasm", "dist/sub/keep.wasm"],
      kept: ["dist/keep.wasm", "dist/public.wasm", "dist/sub/keep.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "an escaped interior slash still separates path segments",
      rules: { ".gitignore": "dist\\/drop.wasm\n\\/dist/keep.wasm\n" },
      files: ["dist/drop.wasm", "dist/keep.wasm", "src/dist/drop.wasm"],
      kept: ["dist/keep.wasm", "src/dist/drop.wasm"],
      fold: false,
      posix: false,
    },
    {
      name: "question marks count UTF-8 bytes across ASCII, accented, CJK and supplementary names",
      rules: {
        ".gitignore": "one/?.log\ntwo/??.log\nthree/???.log\nfour/????.log\n",
      },
      files: [
        "one/a.log", "one/é.log", "one/测.log", "two/é.log", "two/测.log", "three/测.log",
        "three/🦊.log", "four/🦊.log", "four/测.log",
      ],
      kept: [
        "one/é.log", "one/测.log", "two/测.log", "three/🦊.log", "four/测.log",
      ],
      fold: false,
      posix: false,
    },
    {
      name: "UTF-8 byte classes and Unicode literals coexist with directory scopes",
      rules: {
        ".gitignore": "single/[é].log\ndouble/[é][é].log\n否定/[!0-9][!0-9].log\n日志/测?.tmp\n",
        "日志/.gitignore": "!测a.tmp\n",
      },
      files: [
        "single/é.log", "single/e.log", "double/é.log", "double/ee.log", "否定/é.log",
        "否定/15.log", "日志/测a.tmp", "日志/测b.tmp", "日志/测é.tmp",
      ],
      kept: [
        "single/é.log", "single/e.log", "double/ee.log", "否定/15.log", "日志/测a.tmp",
        "日志/测é.tmp",
      ],
      fold: false,
      posix: false,
    },
    {
      name: "tabs alone form a literal Git pattern",
      rules: { ".gitignore": "\t  \r\n \t\r\n" },
      files: ["\t", " \t", "sub/\t", "x\t"],
      kept: ["x\t"],
      fold: false,
      posix: true,
    },
    {
      name: "a literal tab in file and directory names survives the CLI scan",
      rules: {
        ".gitignore": "*.log\n",
        "logs\tdaily/.gitignore": "!keep.log\n",
      },
      files: [
        "keep\tname.txt", "logs\tdaily/keep.log", "logs\tdaily/drop.log", "logs\tother/keep.log",
      ],
      kept: ["keep\tname.txt", "logs\tdaily/keep.log"],
      fold: false,
      posix: true,
    },
    {
      name: "literal backslashes stay distinct from directory separators and rule scopes",
      rules: {
        ".gitignore": "box/item.txt\nliteral\\\\drop.txt\nscope\\\\part/*\nscope/part/keep.txt\n",
        "scope\\part/.gitignore": "!keep.txt\n",
      },
      files: [
        "box/item.txt", "box\\item.txt", "literal/drop.txt", "literal\\drop.txt",
        "scope\\part/keep.txt", "scope\\part/drop.txt", "scope/part/keep.txt", "tail\\",
      ],
      kept: [
        "box\\item.txt", "literal/drop.txt", "scope\\part/keep.txt", "tail\\",
      ],
      fold: false,
      posix: true,
    },
  ]
}

///|
fn main {
  println(ToJson::to_json(fixtures()).stringify())
}
