# Recipes — the questions, and the commands that answer them

**English** | [Русский](recipes.ru.md)

The README lists commands. This page lists **questions**, because that is what you actually have
when you sit down: not "which flag does `blast` take" but "is this type safe to delete".

Every block below was run, not written. To reproduce any of it:

```bash
git clone https://github.com/Alamofire/Alamofire.git && cd Alamofire
git checkout 0455bfb
sextant index          # a build, ~1 minute; the semantic answers need it
```

Output is trimmed where marked `…`; everything else is verbatim.

---

## Is this type safe to delete?

```console
$ sextant blast Session
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
── blast radius: Session [class]
   a change would touch: 33 files · 504 usages · 0 calls
     Source/Alamofire.swift
     Source/Core/Session.swift
     Source/Features/AuthenticationInterceptor.swift
     …
```

One command instead of grepping a name and opening what it hits. `blast` counts usages, call
sites and implementations, so "0 calls" for a class is the answer, not a gap — a type has no call
sites. If the number is small, read the files; if it is 504 across 33, that is your review — and
since the index holds the test targets too, a test that would stop compiling is in that count.

## What does this type expose?

```console
$ sextant api --type Session
# Public API  •  declarations: 53
## Alamofire
Source/Core/Session.swift
  open class Session: @unchecked Sendable  — `Session` creates and manages Alamofire's `Request` types during their l
    static let `default` = …  — Shared singleton instance used by all `AF.request` APIs. Cannot be modif
    enum RequestSetup  — Type describing the timing of `Request` setup after creation.
      case lazy  — Calls the needed lifetime methods on created `Request`s only after they
      case eager  — Calls the needed lifetime methods on created `Request`s immediately upon
    …
```

Signatures and doc summaries, no bodies — on the benchmark set that is 76–89% fewer bytes than
reading the sources. `--package` for a whole target, `--scope` for a subdirectory.

## Who actually calls this, through the protocol?

```console
$ sextant callers validate
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
── validate()  [instanceMethod]
   def: Source/Features/Validation.swift:188:17  public func validate() -> Self {
   calls: 77 in 5 file(s)
     Tests/AuthenticationInterceptorTests.swift: 159, 197, 237, 242, 282, 316, 351, 396, 431, …
     …
── validate(policy:errorProducer:)  [instanceMethod]
   def: Source/Features/ServerTrustEvaluation.swift:521:17  public func validate(policy: SecPolicy, errorProducer: (_ status: OSStatus, _ result: SecTrustResultType) -> any Error) throws {
   calls: 3 in 1 file(s)
     Source/Features/ServerTrustEvaluation.swift: 190, 624, 639
…
```

A call through a protocol lands on the requirement, and `callers` follows that: it accounts for
the `overrideOf` relation, which a text search cannot. Add `--full` for the lines themselves.

## Everything about one symbol, in a single call

```console
$ sextant context RetryResult
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
── RetryResult  [enum]
   def: Source/Features/RequestInterceptor.swift:67  public enum RetryResult: Sendable {
   usages: 57
     • Source/Core/Request.swift:1271  func retryResult(for request: Request, dueTo error: AFError, completion: @escaping @Sendable (RetryResult) -> Void)
     • Source/Core/Session.swift:1349  public func retryResult(for request: Request, dueTo error: AFError, completion: @escaping @Sendable (RetryResult) -> Void) {
     …
```

Definition, usages, callers, callees and hierarchy in one answer. This is the command to reach
for first — the rest are for when you already know which half you need.

## Who implements this protocol?

```console
$ sextant impls RequestInterceptor
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
── RequestInterceptor: 13
   • AuthenticationInterceptor [class]  Source/Features/AuthenticationInterceptor.swift:160  public final class AuthenticationInterceptor<AuthenticatorType>: RequestInterceptor, Sendable where AuthenticatorType: Authenticator {
   • OfflineRetrier [class]  Source/Features/OfflineRetrier.swift:31  public final class OfflineRetrier: RequestAdapter, RequestRetrier, RequestInterceptor, Sendable {
   • DeflateRequestCompressor [struct]  Source/Features/RequestCompression.swift:39  public struct DeflateRequestCompressor: Sendable, RequestInterceptor {
   …
```

From the compiler's index, so a conformance declared in an extension counts too — and one spelled
in a `where` clause is not missed the way a grep for `: RequestInterceptor` would miss it.

## What is this type built on?

```console
$ sextant supertypes DataRequest
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
── DataRequest: 2
   • Request [class]  Source/Core/DataRequest.swift:28  public class DataRequest: Request, @unchecked Sendable {
   • Sendable [protocol]  Source/Core/DataRequest.swift:28  public class DataRequest: Request, @unchecked Sendable {
```

The other direction from `impls`: bases and protocols rather than conformers.

## How does a call reach this function?

```console
$ sextant hierarchy validate --callers --depth 2
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
# call hierarchy (← callers, depth 2)
…
validate(policy:errorProducer:) [instanceMethod]  Source/Features/ServerTrustEvaluation.swift:521
  evaluate(_:forHost:) [instanceMethod]  Source/Features/ServerTrustEvaluation.swift:178  · called at Source/Features/ServerTrustEvaluation.swift:190
    …
  performDefaultValidation(forHost:) [instanceMethod]  Source/Features/ServerTrustEvaluation.swift:620  · called at Source/Features/ServerTrustEvaluation.swift:624
    evaluate(_:forHost:) [instanceMethod]  Source/Features/ServerTrustEvaluation.swift:111  · called at Source/Features/ServerTrustEvaluation.swift:116
    …
```

Transitive, with cycle detection. `--callees` walks the other way: what this function ends up
calling.

## What does this function actually do?

```console
$ sextant body cURLDescription
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
…
── Source/Core/Request.swift:1179
public func cURLDescription() -> String {
        guard
            let request = lastRequest,
            let url = request.url,
            …
```

`defs` and `context` give the signature; `body` gives the whole declaration. Use it instead of
opening the file and scrolling to a line number.

## What changed on this branch, symbol by symbol?

```console
$ sextant changed --from HEAD~5 --to HEAD
Source/Core/Request.swift
  − internal Request.func withState(perform: (State) -> Void)

Source/Core/Session.swift
  + internal Session.struct MutableState
  + internal Session.let mutableState = …
  − internal Session.var activeRequests: Set<Request>
  − internal Session.func finishRequestsForDeinit()
…
```

Not a line diff: declarations added, removed, or changed signature, qualified by their type. A
reformatting commit produces nothing here, which is the point. What it could not compare — a file
with no compile flags, a revision that does not parse — is named rather than counted as unchanged.

## Where do I start reading this repository?

```console
$ sextant map --pagerank
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
# PageRank map (files by centrality)

Source/Core/AFError.swift
  enum AFError: Error, Sendable
  extension Error
  …
```

Files ranked by how much the rest of the code depends on them, from the reference graph in the
index. Plain `map` gives the same map in file order under a token budget.

## Find a shape, not a string

```console
$ sextant search 'try! $X'
Tests/TestHelpers.swift:302:34: try! asURLRequest()
Tests/TestHelpers.swift:316:20: try! asURL()

total: 2
```

`$X` is a hole, `$$$` absorbs any number of arguments. The match is structural, so a `try!` inside
a comment or a string is not one. Objective-C, C and C++ go through clang and need the flags from
`sextant index`; whatever cannot be read is named, never counted as "no matches".

## Is my setup actually working?

```console
$ sextant doctor
[index: spm · 1 store(s) · fresh (compared against the snapshot taken by `sextant index`) · covers 87/94 files (93%)]
# sextant doctor — …/Alamofire
✅ Swift sources: 55 files
✅ libIndexStore: …/usr/lib/libIndexStore.dylib
✅ index store: .build/sextant-index/out/Products/Debug/index/store  (fresh — compared against the snapshot taken by `sextant index`)
✅ index opened: 1 store(s)
· MCP not registered for this project — `sextant init` adds it to .mcp.json
· adoption hook not installed (optional) — `sextant hook --install` prints the snippet

✅ ready — `sextant mcp` will work (semantics and structure)
```

Run this first when an answer looks wrong. It says which index it found, whether it is fresh, and
what is missing — including whether another `sextant` on your `PATH` is the one really running.

---

## Keeping this page honest

These examples were run with Sextant 0.10.0 against Alamofire at `0455bfb`. Output drifts
as the tool changes, and documentation that drifts silently is worse than none — so re-running
these before a release is part of the checklist in
[RELEASING.md](../RELEASING.md#1-prepare-the-version). When the output moves, update the blocks
and, if the package moved, the commit.
