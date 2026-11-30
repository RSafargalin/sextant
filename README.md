# sextant

[![CI](https://github.com/RSafargalin/sextant/actions/workflows/ci.yml/badge.svg)](https://github.com/RSafargalin/sextant/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/RSafargalin/sextant?sort=semver)](https://github.com/RSafargalin/sextant/releases/latest)
[![Licence](https://img.shields.io/badge/licence-Apache--2.0-blue)](LICENSE)
[![Swift](https://img.shields.io/badge/swift-6.2%2B-orange)](https://swift.org)
[![Platform](https://img.shields.io/badge/platform-macOS-lightgrey)](#installation)

[![MCP Badge](https://lobehub.com/badge/mcp/rsafargalin-sextant)](https://lobehub.com/mcp/rsafargalin-sextant)

**English** | [Русский](README.ru.md)

Code intelligence for local Swift projects: a repository map, structural search (a grep
replacement) and semantics — where a symbol is defined, who uses it, what a package exposes.
The point is to give an LLM agent precise, on-demand access to code instead of grep: better
answers, fewer tokens.

Reusable by design — it works against the root of any project rather than being wired into one.

## What it looks like

One question, one answer — instead of a grep-and-read-five-files loop. Both runs below are
sextant against its own repository; the lists are trimmed where marked `…`, everything else is
verbatim:

```console
$ sextant context ProjectConfig
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`)]
── ProjectConfig  [struct]
   def: Sources/SextantCore/ProjectConfig.swift:4  public struct ProjectConfig: Codable, Sendable {
   usages: 12
     • Sources/SextantCore/ProjectConfig.swift:21  case loaded(ProjectConfig)
     • Sources/sextant/IndexCommands.swift:47  switch ProjectConfig.read(projectRoot: root) {
     • Sources/sextant/MCPServer.swift:63  switch ProjectConfig.read(projectRoot: project) {
     • Sources/sextant/main.swift:41  func loadConfig(_ arguments: [String]) -> ProjectConfig? {
     …
   bases and protocols: Sendable

$ sextant blast SourceLocation
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`)]
── blast radius: SourceLocation [struct]
   a change would touch: 9 files · 37 usages · 0 calls
     Sources/SextantCore/BlastRadius.swift
     Sources/SextantCore/IndexStore.swift
     Sources/SextantCore/SymbolContext.swift
     …
```

Add `--json` to any of it and an agent gets the same answer as structured data. The same
queries are exposed to Claude Code as MCP tools — see [MCP](#mcp--connecting-to-claude-code).

## Languages

The semantic commands (`refs`, `defs`, `callers`, `context`, `blast`, `hierarchy`, …) read the
compiler's index store, which is written by the whole clang family. They therefore work across
**Swift, Objective-C, C and C++**, including across a language boundary: a Swift call spelled
`greet(withName:)` is found as a caller of the Objective-C selector `greetWithName:` it
actually calls.

`map` and `api` cover the same four languages. `map` and the Objective-C and C parts of `api`
read declarations from the index rather than from a second parser, which is why they need a
built index. C++ headers go through clang instead: the index carries no access level, and a
surface that cannot tell a private member from a public one is not a public surface.

The structural commands — `search` and `lint` — parse source text, which an index does not hold.
Swift goes through its own parser; Objective-C, C and C++ go through clang, with the exact flags
each file was built with ([ADR-0004](docs/adr/0004-structural-layer-for-c-family.md)). Those
flags come from `sextant index`, so without a built index those files are not read — and are
named, rather than passed over in silence. `changed` reads the same four languages: a past revision's text is
parsed against the flags the file is built with today. `construct` is a heuristic and knows the
shape each language builds an object with.

### What it does not read: Interface Builder

`.storyboard` and `.xib` files are **not** read — not now and not later. A class, an outlet or an
action named only from a nib is invisible: `refs` and `blast` count the references written in
code, and a binding made in Interface Builder is not one of them.

Concretely, on the reference project: 56 storyboards, 270 xibs and 376 classes bound from them —
and **zero** classes that exist only there. So the cost is an undercount when weighing the impact
of a change, never a confident "nobody uses this" about a class a nib instantiates. Where a nib is
the only user, the tool will say a symbol has no references and be wrong about it; if that is your
layout, `grep` the nibs.

The reason is scope, not difficulty: in 2026 bare Interface Builder is a rare way to build an Apple
app, and reading it would mean a second parser, a second notion of a reference and a second thing
to keep honest ([ADR-0007](docs/adr/0007-no-interface-builder.md)).

## What it saves

Measured on five public Swift packages (Alamofire, swift-argument-parser, swift-numerics,
swift-nio, swift-syntax) at pinned commits. Full numbers and the commands to re-run them
yourself are in [docs/benchmarks.md](docs/benchmarks.md):

| Task | Saving vs reading the sources |
|---|---|
| Learn a package's public surface | **79–90%** |
| Learn one type, including all its extensions | **83–94%** |
| Repeat a query on an unchanged tree | up to **68×** faster (content-hash cache) |

The unit is bytes of output, because bytes are exactly reproducible while a token count
depends on the tokenizer. The comparison holds for the task "understand the surface", not
"understand the implementation": `api` returns signatures and doc summaries, not bodies. For
bodies there is `body`.

## Status

Working CLI and MCP server, version 0.10.x. 28 commands:

| Command | What it does | Layer |
|---|---|---|
| `map` | repository map under a token budget; `--semantic` — types by usage; `--pagerank` — files by centrality | syntax / semantics |
| `api` | public surface of a package (attributes, doc summaries) | syntax |
| `search <pattern>` | structural search over the AST (`$X`, variadic `$$$`, statement patterns); Swift through its own parser, Objective-C/C/C++ through clang | syntax |
| `lint` | structural hygiene rules (`--rules <json>` replaces the built-in set; `{"extends": "builtin"}` adds to it), across the same languages as `search` | syntax |
| `refs` / `defs` / `callers` | usages / definition / call sites (callers account for protocol dispatch; a property's callers are the calls of its getter and setter, said as such) | semantics |
| `callees` | what a symbol calls (best effort: calls within the project) | semantics |
| `impls` / `supertypes` | implementations and subtypes, bases and protocols of a type | semantics |
| `hierarchy <symbol>` | transitive call graph (`--callees` / `--callers`, `--depth N`) | semantics |
| `context <symbol>` | one-shot summary: definition, usages, callers, callees, hierarchy | semantics |
| `blast <symbol>` | impact analysis: what a change to this symbol touches | semantics |
| `body <symbol>` | full text of a declaration (signature and body) | semantics + syntax |
| `construct <type>` | construction and injection sites, each at `file:line:column` (heuristic: `Type(`, or `[Type alloc]` in Objective-C, judged at the reference's column) | heuristic |
| `changed` | symbol-level git diff: what was added, removed, or changed signature; what it could not compare is named | syntax |
| `golden` / `bench` | semantic regressions against a spec / latency and output volume | measurability |
| `adoption` | how much code navigation went through sextant rather than grep, and what went past it | measurability |
| `hook` | records one tool-use event for a client hook (`--install` explains it) | measurability |
| `mcp` | MCP server (stdio) for Claude Code — the semantic layer as tools | integration |
| `init` | set up a project: `.sextant.json`, registration in `.mcp.json`, and a check | integration |
| `serve` | daemon with a warm index: cold CLI start 2.6s → 0.27s (measured on sextant itself) | integration |
| `version` / `completion <shell>` | the version / a shell completion script (zsh or bash) | integration |
| `store` | index stores in reach, and the policy that decides between them (`store use <policy>`) | diagnostics |
| `doctor` | self-check of the setup (sources, libIndexStore, index store, freshness) | diagnostics |
| `index` | build an index store and capture the C-family compile flags: SPM (`swift build`, in a build tree of its own, `.build/sextant-index`) or an app target (`--app`, xcodebuild) | build |

Shared flags, each on the commands it makes sense for: `--project <path>` (every command),
`--json` (structured output, on every command that answers a query), `--reindex` (rebuild the
index before the query), `--scope <subdirectory>` and `--max-files <N>` (`map`, `api`, `search`,
`lint`). Run `sextant <command> --help` for the exact set. Defaults come from `.sextant.json`.

A position is `file:line:column`, both 1-based, in every answer — text, `--json` and MCP alike.
The column counts UTF-16 code units, the unit an LSP client uses by default: an emoji counts 2, a
Cyrillic letter 1, a tab 1, so a column can be handed to an editor as it is. A position whose
recorded line can no longer be read (a deleted file, say) states no column rather than a guess.

Exit codes: `0` success; `1` a failure that is not a usage error (a build, a write, git, a check
that found problems); `2` a usage error — a flag, a value or an argument the command does not
understand.

### Big projects: a bounded answer, never a refusal

The four file-walking commands are minutes of work on a large project — measured on one with
12 351 files: `search` 335s, `api` 139s and 3.75 MB of output, `lint` over six minutes. So the walk
is bounded by `--max-files` (default 4000, from `.sextant.json` if set), and what it did not read
is named:

```
⚠ covered 4000 of 12351 file(s): the walk stops at --max-files 4000.
  The rest were not looked at — narrow with --scope <subdirectory>, or raise --max-files.
```

The bound is a prefix of the file list in a fixed order, so two runs cover the same files. It counts
every file the command reads — Swift and Objective-C, C and C++ together, in one list — so clang's
work is bounded too, and the "covered N of M" line counts the same files. A package manifest takes
no slot: no area command reads it as a source. `changed` is not bounded
by it: it reads only the files the diff names. It used
to be a refusal instead, which answered a question about the first four thousand files with
nothing at all.

`api` is separate: a public surface is a contract, so it is **not** cut by default however large it
is. `--budget <tokens>` bounds the text output in whole files and the header names the number
left out. The JSON output is bounded by `--max-files`. Over MCP the text budget has a default
because an agent reads the answer into a context window.

For changes to a Swift conditional-compilation expression, use `git diff` alongside `changed`.
The Swift declaration diff can miss changes to an outer `#if` guarding a nested branch or `#else`.

### Pattern syntax (`search`, `lint`)

A pattern is one expression, statement or declaration, written as code with holes in it.
`$Name` is a hole for one subtree; the same name used twice must bind the same text, whatever
kind of position each occurrence is in. `$$$` (or `$$$Name`) absorbs any number of elements of a
list — arguments, statements, parameters — and `{ $$$ }` as a type's body absorbs any members; one
per list. In Swift a hole may stand:

| Position | Example |
|---|---|
| expression | `try? $X.save()`, `$X == $X`, `"\($X)"` (an interpolation is an expression) |
| type | `$X as! $T`, `$X as? $T`, `$X is $T`, `let $N: $T = $V`, `Array<$T>`, `func $F(a: $T) -> $R { $$$ }` — a generic specialization such as `Array<$T>` matches both the type (`let xs: Array<Int>`, `-> Array<String>`) and the expression (`Array<Int>()`); other patterns are read in one category only |
| binding name | `let $X = $Y`, `var $X = $Y`, `if let $X = $Y { $$$ }`, `guard let $X = $Y else { $$$ }`, `for $X in $Y { $$$ }`, `{ $X in $$$ }`, `{ ($X: $T) in $$$ }` — a binding hole takes any pattern there, a tuple included |
| catch clause | `catch let $E`, `catch $P { $$$ }` — a pattern may start with `catch`; without a body it accepts any body |
| declaration name | `func $F() { $$$ }`, `class $C { $$$ }`, `struct $S: $P { $$$ }`, `enum $E { $$$ }`, `var $N: $T` |
| parameter | `func $F($P) { $$$ }` is exactly one parameter, `func $F($$$) { $$$ }` any number; a `func` or `init` pattern without a body matches any body or none (`func $F($P)`), while its return type, if any, is compared as written |

Operator expressions are matched with the compiler's grouping: SwiftParser leaves
`y = a as! T` flat, so the pattern and every file are folded first by the standard precedences
and those declared in the searched files — `$X * $Y` finds `b * c` in `a + b * c`, `$X as! $T`
finds the cast inside an assignment. An expression with an operator of unknown precedence is
compared as written, never folded on a guess, and its file is named; a pattern with one is
refused.

A declaration pattern constrains only what it states. Modifiers, attributes, a generic clause, an
inheritance clause and a `where` clause it leaves out may be on the declaration or not:
`struct $S { $$$ }` finds `public struct`, `@frozen struct`, `struct G<T>: P` alike, and
`func $F($$$) -> $R { $$$ }` finds `public`, `static`, generic and attributed functions. Those it
writes must be there: `public struct $S { $$$ }` finds only public structs, `final class $C { $$$ }`
only final classes — each stated modifier or attribute among any others, in any order. This holds for
`struct`, `class`, `enum`, `actor`, `protocol`, `extension`, `func`, `init`, `var`/`let`,
`typealias` and `subscript` patterns, in `search` and in `lint` rules alike.

The match is structural: `func $F() {}` matches only an empty body, `class $C {}` only an empty
class — write `{ $$$ }` for any. Refused with a usage error (exit `2`, an error result over MCP)
instead of answering "No matches.":

- a metavariable inside a string literal (`"$X"`, `"$$$"`) — there it is text;
- a pattern that is several statements (`foo(); bar()`) — the matcher compares one node with one;
- a metavariable the matcher never reaches as a hole — in a comment, a second `$$$` in one list, or
  any other position — detected by walking the pattern the way matching does, so a position
  nobody anticipated fails loudly.

For Objective-C, C and C++ a hole binds only where an expression stands (`[$X reloadData]`,
`$X * 2`); a pattern clang compiles with a metavariable elsewhere — `@selector($M)`, a type, a
declared name — or that is several statements is refused for each file, with the reason, as is a
pattern that does not compile there.

What a structural answer does not cover is listed after it, never folded into "No matches.": a
file that could not be read or is not UTF-8, a directory the walk skips although it holds sources
(`vendor/`, `build/`, `Pods/`, a checked-out submodule — narrow `--scope` to it to search it), a
header (only a translation unit's own code is matched), and — under `⚠ read with
reservations` — a file the parser or clang read through errors, or one with a Swift operator
whose precedence is not known, whose matches may be incomplete. `--json` carries the first ones
in `notScanned` (a skipped directory ends in `/`) and the last in `readWithReservations`.

### Which index store answers

A project routinely has more than one index store: `sextant index` writes one in a build tree of
its own (`.build/sextant-index`), `swift build --enable-index-store` writes another in `.build`, an
editor's own indexer a third, a second checkout brings its own. They answer the same question
differently — measured on this repository, `refs SwiftSources` gives **83** usages in 22 files
from the store built last and **34** in 12 files from a store seven days older, while merging
both gives **91** — and nothing in the answer shows which was read.

One rule decides without being asked: **a store `sextant index` built answers ahead of the stores
an ordinary build left in `.build`.** Nothing else writes `.build/sextant-index`, so that is the
store whose contents are known — and the one whose freshness can be judged by content (below). The
rule is printed by `sextant store` and named in the provenance line whenever it made the choice;
an explicit policy overrides it.

Beyond that the tool does not choose. While one store is usable there is nothing to decide and
nothing is asked. As soon as a second one is usable and none of them is the store `sextant index`
built, semantic commands refuse until a policy is set:

```
sextant store                 # what is in reach, what each policy gives, what it costs
sextant store use recency     # one store — the one built last
sextant store use union       # all of them, merged; freshness taken from the oldest
sextant store use coverage    # the one built from most of this project's files
```

Every answer carries what the opened store covers, next to its freshness — the two are different
questions and a fresh store can still hold half the project:

```
[index: derivedData · 1 store(s) · fresh (compared by build time) · covers 10337/12351 files (84%)]
```

Measured on this repository, the same query against two stores of one project: `covers 92%` →
74 usages in 23 files, `covers 55%` (a release build, which compiles no test target) → 46 in 17.
The smaller number used to arrive with nothing to explain it.

`coverage` measures rather than guesses: it reads the units of each store and counts how many of
the files on disk it was actually built from. On this repository that is 132 of 143 files for the
store `swift build` wrote and 69 of 143 for the editor's own — which has *more* units. It costs a
full read of the units the first time (4.8s on a 22 725-unit store, ~0.5s cached against the
store's timestamp) and is measured only when there is more than one usable store.

The choice is written to `.sextant.json` (`storePolicy`). Override it for one command with
`--store-policy`, for one machine with `SEXTANT_STORE_POLICY`, or bypass it entirely with
`--index-store <path>`. Whenever there was a choice, every answer carries the line that says how
many candidates there were, which are being read, and why the others were not. See
[ADR-0006](docs/adr/0006-store-policy-is-a-persons-decision.md).

### How fresh the index is

Every answer says whether the index is fresh, and on what basis:

- **Against the snapshot `sextant index` took.** When it builds a store, `sextant index` records
  what it built from — in git, the `HEAD` commit and the content of every source that differed from
  it; outside git, every source — along with the store's unit files, the toolchain, the hashes of
  `Package.swift` and `Package.resolved`, and the build's outcome. A query compares content: a file
  touched without a change, or a branch left and returned to, is still fresh; an edit, a new
  source or a deleted one is not, and the label names the files:

  ```
  [index: spm · 1 store(s) · ⚠ STALE — 2 file(s) changed since the index was built: Sources/A.swift, Sources/B.swift: run `sextant index` (compared against the snapshot taken by `sextant index`)]
  ```

  A changed manifest or toolchain is named as its own reason, and an index from a build that
  failed, or that left tests out (`--no-tests`), says so. The snapshot lives in
  `~/Library/Caches/sextant/index-snapshot/`, never in the project.
- **By build time,** for every other store — Xcode's, an ordinary build's, one named with
  `--index-store`, or one rewritten since its snapshot: a source modified after the store's units
  were last written makes it stale. `doctor` and `sextant store` say why a snapshot was not used.

The content comparison costs two `git` processes per query (about 16 ms on this repository, against
about 8.4 ms for the build-time check).

On the snapshot basis a stale index still answers as correctly as it can, and says where it cannot.
Every symbol answer — `refs`, `defs`, `callers`, `callees`, `impls`, `supertypes`, `hierarchy`,
`context`, `blast`, `construct`, `body`, and their MCP tools — maps each position in a changed file
onto the current text by a line diff against the text the store was built from: a position on a
line the edit left intact is given at its current line; one on a modified or deleted line, or in a
deleted file, stays at the line as indexed and is marked `[unconfirmed]` — never dropped, never
moved to a guess. Where the name is now written in a changed file and no index occurrence accounts
for it, the place is listed apart as a candidate the index does not confirm, and never counted:

```
── work()  [instanceMethod]
   def: Sources/snap/Kept.swift:3:17  public func work() {}
   usages: 2
     • Sources/snap/Use.swift:5:10  kept.work()
     • Sources/snap/Use.swift:7:12  [unconfirmed: line changed since indexing, line number as indexed]

── ⚠ stale index: 2 file(s) changed since it was built; positions are stated against the current text — run `sextant index` to refresh
   symbol relationships and counts come from the previous build. Matching a line locates it in the current text without verifying which symbol it resolves to
   1 position(s) moved to their current lines (the lines themselves are unchanged since indexing)
   1 position(s) unconfirmed, marked [unconfirmed]: their line changed or their file is gone since indexing — not verifiable against the current text
   not in the index — 'work' written in changed files (text match only: same name, possibly another symbol; not counted above): 3
     ? Sources/snap/New.swift:1:23  func fresh() { Kept().work() }
     ? Sources/snap/Use.swift:9:12  Kept().work(); Kept().work()
     ? Sources/snap/Use.swift:9:27  Kept().work(); Kept().work()
   declarations changed since indexing in Sources/snap/New.swift — uses elsewhere may now resolve to a different symbol (overloads, shadowing), which the index cannot show
```

Candidates are identifier tokens in Swift (a comment or a string literal does not match) and a
lexical identifier match outside comments and literals in Objective-C, C and C++. The note about
changed declarations appears when a changed Swift file gained, lost or re-signed a declaration, or a
C-family header changed; an edit inside bodies does not raise it. `--json` gains `indexedLine` and
`unconfirmed` on a position and a `staleness` object on each hit (on `context` and `blast` too);
`staleness.symbolResolutionVerified` is `false` because the relationships and counts come from
the indexed build. A matched line locates the occurrence in the current text. Rebuild the index
to verify what it resolves to now.
The text a file was indexed from comes from git's objects for a file that was clean when indexed;
for one that was dirty (and for every source outside git) `sextant index` keeps a copy in
`~/Library/Caches/sextant/index-snapshot-text/`. Stores judged by build time keep the plain label:
without a snapshot there is no indexed text to map against.

Measured on this repository (release build, median of 7): a fresh index costs what it did; with 1
changed file a query costs up to ~90 ms more, with 10 changed files ~100 ms more — one `git
cat-file --batch` for the indexed texts, and a parse of the changed files that mention the name.

`.gitignore` is respected in full — under git directly, and outside it by handing the directory
to git as a work tree whose git dir lives in the cache, so nothing is written into the project. To leave
out files that *are* tracked on purpose — generated code, vendored sources, snapshot fixtures —
list globs under `exclude` in `.sextant.json`, or pass `--exclude` (repeatable, and it replaces
the config list rather than adding to it):

```json
{ "exclude": ["Generated/**", "Sources/*/Legacy", "*.pb.swift"] }
```

A pattern with a `/` is anchored at the project root (`Sources/*/Legacy` takes that folder and
everything in it). A bare name, as in gitignore, matches at any depth — a file's name or a
directory's, which takes everything under it: `*.pb.swift`, `Generated`, `vendor`. A trailing `/`
(`Generated/`) keeps it to directories. `*` stays inside one path component, `**` crosses them.

## Installation

Three routes; only the third needs a Swift toolchain.

**1. Homebrew (tap)** — recommended:

```bash
brew tap RSafargalin/tap
brew trust RSafargalin/tap
brew install sextant
sextant --version
```

Homebrew refuses to load formulae from an untrusted third-party tap, so `brew trust` is
required — it is a one-time acknowledgement that you are installing from someone's personal
tap rather than homebrew-core.

**2. Prebuilt binary from a release** — macOS universal (arm64 + x86_64), no Homebrew:

```bash
V=0.10.0
curl -fsSL -O "https://github.com/RSafargalin/sextant/releases/download/v$V/sextant-$V-macos-universal.tar.gz"
shasum -a 256 "sextant-$V-macos-universal.tar.gz"   # compare with the sha256 in the release notes
tar -xzf "sextant-$V-macos-universal.tar.gz"
xattr -d com.apple.quarantine sextant || true       # clear quarantine (absent attribute is not an error)
mkdir -p ~/.local/bin && install -m 0755 sextant ~/.local/bin/sextant
```

The binary is **neither signed nor notarised** (there is no developer certificate). Downloaded
through a browser, Gatekeeper attaches a quarantine attribute and blocks the first run; clear
it with `xattr -d com.apple.quarantine sextant`. Downloads via `curl` and Homebrew are not
quarantined, but the command is harmless either way.

**3. From source** — needs Swift 6.2+. Note that `make install` puts the binary in
`~/.local/bin`, which usually comes before Homebrew's directory in `PATH`: from then on that
copy is what runs, and `brew upgrade` cannot replace it. `sextant doctor` says so when it finds
more than one.


```bash
swift build && swift test
make ci                       # build + test + self-lint
make install                  # release binary into ~/.local/bin (add it to PATH)
swift run sextant help
swift run sextant map --project <path>
```

### What the semantic layer needs

The syntactic commands (`map`, `api`, `search`, `lint`, `changed`) run on a bare system. The
semantic ones (`refs`, `defs`, `callers`, `callees`, `impls`, `supertypes`, `hierarchy`,
`context`, `blast`, `body`) need an **Xcode toolchain**: `libIndexStore.dylib` is located
through `xcrun --find swiftc`, and the index store is produced by `swift build` or
`xcodebuild`. To check a setup, run `sextant doctor --project <path>` — a checklist with
actionable hints about whatever is missing.

### Several packages in one repository

`sextant index` looks for packages in two places: a `Package.swift` at the project root, and one
in each direct subdirectory of `Packages/` (`Packages/Core/Package.swift`, `Packages/App/…`).
Nothing deeper is looked at. One package is built on its own; two or more are built in one pass
through an umbrella package in the cache that depends on each package's **library products**:

- a package that declares no `platforms:` takes part with SwiftPM's default macOS minimum;
- the umbrella can depend only on products, so a target that no library product reaches —
  directly or through a target it depends on — is not built. `index` names such targets; give
  them a library product, or index that package on its own with `--project Packages/<name>`;
- two packages with the same directory name are refused (SwiftPM identifies a package by it);
- a manifest that cannot be read is named and left out.

## Daemon (faster CLI)

Every CLI invocation pays to open the index store — on a grown store that is around 2.6s, and
**every** sub-agent pays it. The daemon keeps the index open:

```bash
sextant serve --project /path/to/project &   # in the background, one per project
```

Clients use it automatically; with no daemon running they fall back to the normal path, which
is not an error. `SEXTANT_NO_DAEMON=1` disables the daemon entirely. The daemon answers
read-only queries about the code and nothing else: builds and setup (`index`, `init`, `doctor`)
run foreign code and write into the project, and commands such as `store`, `hook` and
`completion` run where they were invoked. A command answers the same with a daemon as without
one — relative paths, `SEXTANT_STORE_POLICY`, `SEXTANT_DERIVED_DATA` and whether the output is a
terminal are the caller's.

Measured on sextant itself (53 MB store, identical state): `refs` **2.6s → 0.27s**, roughly
10×. On a small freshly built store the difference is smaller, because reusing the database
between runs already gets you to ~0.3s.

Task-shaped examples — the question, the command, and its real output — are in
[docs/recipes.md](docs/recipes.md).

`sextant init --client <name>` registers the server for another client — `claude-code` (the
default, a file in the project) or `claude-desktop` (one list per machine). Only clients verified
against the running application are offered: a config written from documentation and never
launched fails silently, and the user blames the tool.

## Shell completion

```bash
sextant completion zsh > "${fpath[1]}/_sextant"     # then restart the shell
sextant completion bash > /usr/local/etc/bash_completion.d/sextant
```

The script is generated from the command catalog, so it always offers the commands and flags the
installed binary actually has — regenerate it after an upgrade.

## MCP — connecting to Claude Code

`sextant mcp` is a stdio MCP server (JSON-RPC 2.0). The index is opened once at start-up and
reused, so a warm request costs ~0.2s against a cold shell-out. Freshness is handled by
`listenToUnitEvents` plus a poll before each request: an index built during the session is
picked up without restarting the server. 13 tools:

`context`, `blast_radius`, `body`, `who_defines`, `find_references`, `find_callers`,
`list_implementations`, `call_hierarchy`, `repo_map`, `structural_search`, `lint`,
`api` (the public surface of a package or type — an order of magnitude cheaper than reading
files) and `changed` (symbol-level git diff).

Tools honour `.sextant.json` (budget, scope, rules) exactly as the CLI does. The tool list in
`initialize` is generated from the contract, so it cannot drift from the actual set.

### As a Claude Code plugin

Two commands inside Claude Code, and the wiring is done for every project you open:

```
/plugin marketplace add RSafargalin/sextant
/plugin install sextant@sextant
```

The plugin registers the MCP server, a skill that says when to ask the index instead of grepping,
and `/sextant:setup` — a command that runs `doctor` and offers to build an index if there is none.

It does **not** install the binary: that is Homebrew's job, above. Installed without it, the
server exits with a message naming the missing binary rather than failing silently. The server is
started for every project, Swift or not; in a repository with no sources the tools say so.

It registers **no hooks**. The adoption hook — the live half of the metric — runs before every
tool call and starts writing the moment it is registered, so installing it stays a decision you
make rather than one an install makes for you: `sextant hook --install` prints the snippet and
says what it writes.

Both manifests live in this repository —
[.claude-plugin/marketplace.json](.claude-plugin/marketplace.json) and
[plugins/sextant](plugins/sextant) — so `/plugin marketplace update` picks up changes.

### By hand

Without the plugin, or for another client, one command at the project root does the same wiring
and a little more: it creates `.sextant.json`, registers the server in `.mcp.json` (any servers
already there are preserved) and tells you what to do next:

```bash
sextant init
```

Manually, through the client (after `make install` the binary is at `~/.local/bin/sextant`):

```bash
claude mcp add sextant -- ~/.local/bin/sextant mcp --project /path/to/project
```

Or with a `.mcp.json` at the project root:

```json
{
  "mcpServers": {
    "sextant": {
      "command": "/absolute/path/to/sextant",
      "args": ["mcp", "--project", "/path/to/project"]
    }
  }
}
```

The semantic tools need an index store, so build one first (`sextant index`, or
`index --app`). Without an index the server still starts, `repo_map` works, and the semantic
tools return a hint rather than a wrong answer.

Before registering, check the setup with `sextant doctor --project <path>` — a checklist
(sources, libIndexStore, index store and its freshness) with hints about what to build.

### What `index` runs, and what holds it back

Every other command reads. `index` is the one that runs the project's own code: `Package.swift`,
build plugins and macros are code, and with `--app` a `Run Script` phase is a shell script. Run it
on code you would build by hand. If you have already built the project, `sextant index --no-build`
finds the existing store and runs nothing.

The two paths are protected differently, measured on macOS 26.5.2 / Swift 6.2.3 with a hostile
manifest and a hostile build plugin:

| | `index` (SwiftPM) | `index --app` (xcodebuild) |
|---|---|---|
| Writing into your home directory | denied by SwiftPM | **allowed** |
| Network from the manifest or plugin | denied by SwiftPM | **allowed** |
| Reading your home directory | **allowed** | **allowed** |

SwiftPM sandboxes the manifest and the plugins, so foreign code can read your home directory but
cannot write to it or send what it read anywhere — a leak needs a second stage. Compilation itself,
macros included, runs under `swiftc` rather than SwiftPM and is outside that measurement. The
`--app` path has no sandbox at all: a `Run Script` phase runs with your full access.

Wrapping the build in `sandbox-exec` is not possible: SwiftPM applies its own sandbox, and a nested
one is denied by the kernel — even a fully permissive outer profile breaks the build.


## Architecture

| Layer | Purpose | Technology | Status |
|---|---|---|---|
| L1 repo map | symbol map under a token budget | SwiftSyntax | ✅ |
| L2 structural | structural search and rules, a grep replacement | own engine (SwiftSyntax) | ✅ |
| L3 semantic | defs / refs / callers / public API | IndexStoreDB | ✅ |
| L3+ semantic | callees / type hierarchy / transitive call hierarchy / PageRank map | IndexStoreDB relations | ✅ |
| L4 MCP | commands as tools for an agent (stdio JSON-RPC, warm index) | MCP (stdio) | ✅ |
| L5 | other languages in the structural layer, dead code, real time | — | ⬜ non-goal for v1 |

**Non-goals for v1:** real-time file watching, vector search, a non-Swift structural layer. These are
deliberate cuts rather than oversights; several are scheduled for later iterations in
[docs/roadmap.md](docs/roadmap.md). The architecture decision records under `docs/adr/` are in
Russian — they are a historical record of how the tool got here.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and expectations, and [AGENTS.md](AGENTS.md)
for the invariants that are not visible from the source.

## Licence

Apache License 2.0 — see [LICENSE](LICENSE). The same licence as Swift and swift-syntax, which
this tool is built on.
