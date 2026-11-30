import Foundation
import Testing
@testable import SextantCore

@Suite("Public API")
struct PublicAPITests {
    @Test("Shows only public, hides internal and private")
    func showsOnlyPublic() {
        let summaries = [
            FileSummary(relativePath: "A.swift", package: "Pkg", declarations: [
                Declaration(kind: .structKind, header: "struct PublicType", access: .public, members: [
                    Declaration(kind: .function, header: "func open()", access: .public),
                    Declaration(kind: .function, header: "func hidden()", access: .private)
                ]),
                Declaration(kind: .structKind, header: "struct InternalType", access: .internal)
            ])
        ]
        let output = PublicAPI.render(summaries)
        #expect(output.contains("PublicType"))
        #expect(output.contains("func open()"))
        #expect(!output.contains("InternalType"))
        #expect(!output.contains("hidden"))
    }

    @Test("A type filter matching nothing names the type instead of printing an empty surface")
    func missingTypeIsNamed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sextant-api-type-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources/Geo"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "// swift-tools-version: 5.9\n".write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try "public final class Square {}\nstruct Hidden {}\n"
            .write(to: root.appendingPathComponent("Sources/Geo/S.swift"), atomically: true, encoding: .utf8)
        #expect(PublicAPI.generate(projectRoot: root.path, package: nil, type: "Square").contains("final class Square"))
        for missing in ["Nope", "Hidden"] {
            let answer = PublicAPI.generate(projectRoot: root.path, package: nil, type: missing)
            #expect(answer == PublicAPI.missingType(missing))
            #expect(!answer.contains("declarations: 0"))
        }
        #expect(PublicAPI.unknownPackage("Nope", root: root.path)?.hasPrefix("no package named 'Nope'. Known:") == true)
    }

    @Test("A type filter finds a type at any depth, by simple or qualified name, and names a member as one")
    func typeFilterReachesNestedTypes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sextant-api-nested-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources/Geo"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "// swift-tools-version: 5.9\n".write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try """
        public enum Outer { public struct Mid { public struct Deep { public init() {} } } }
        public enum Other { public struct Mid<T> { public typealias Alias = Int } }
        extension Outer.Mid { public func extra() {} }
        public struct Counter { public var count = 0, step = 1; public init() {} }
        public struct Hidden { struct Secret {} }
        public class `Box` { public class Inner {} }
        """.write(to: root.appendingPathComponent("Sources/Geo/S.swift"), atomically: true, encoding: .utf8)
        func answer(_ type: String) -> String { PublicAPI.generate(projectRoot: root.path, package: nil, type: type) }
        func headers(_ type: String) -> [String] {
            PublicAPI.summaries(projectRoot: root.path, package: nil, type: type).flatMap { $0.declarations.map(\.header) }
        }

        // Each same-named type under its own qualified name, with the extension of the nested one.
        #expect(headers("Mid") == ["struct Outer.Mid", "struct Other.Mid<T>", "extension Outer.Mid"])
        #expect(headers("Outer.Mid") == ["struct Outer.Mid", "extension Outer.Mid"])
        #expect(headers("Other.Mid") == ["struct Other.Mid<T>"])
        for deep in ["Deep", "Mid.Deep", "Outer.Mid.Deep"] { #expect(headers(deep) == ["struct Outer.Mid.Deep"]) }
        #expect(answer("Deep").contains("struct Outer.Mid.Deep\n    init()"))
        #expect(headers("Alias") == ["typealias Other.Mid.Alias = Int"])
        #expect(headers("Box") == ["class `Box`"])
        #expect(headers("`Box`") == ["class `Box`"])
        #expect(headers("Box.Inner") == ["class Box.Inner"])
        // A top-level type stays exactly as it was.
        #expect(headers("Counter") == ["struct Counter"])

        // A member is named as one, never as missing — each binding of a multi-binding property too.
        for (member, owners) in [("count", ["Counter"]), ("step", ["Counter"]), ("Counter.count", ["Counter"]),
                                 ("extra", ["Outer.Mid"]), ("init", ["Outer.Mid.Deep", "Counter"]), ("Deep.init", ["Outer.Mid.Deep"])] {
            #expect(answer(member) == PublicAPI.memberNotType(member, owners: owners), "\(member)")
        }
        // Not found only when nothing of that name is on the surface: an internal nested type is not.
        for missing in ["Nope", "Secret", "Hidden.Secret", "Outer.Deep"] {
            #expect(answer(missing) == PublicAPI.missingType(missing), "\(missing)")
        }
    }

    @Test("Filtering a nested type preserves surrounding conditions and generic constraints")
    func nestedTypeKeepsAvailability() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sources = root.appendingPathComponent("Sources/Geo")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "// swift-tools-version: 5.9\n".write(to: root.appendingPathComponent("Package.swift"),
                                                  atomically: true, encoding: .utf8)
        try """
        public struct Outer<T> {}
        #if FEATURE
        public extension Outer where T: Equatable {
            #if EXTRA
            struct Inner<U> where U: Hashable {}
            #endif
        }
        #endif
        struct Hidden {}
        extension Hidden { public struct Leaked {} }
        """.write(to: sources.appendingPathComponent("Types.swift"), atomically: true, encoding: .utf8)

        let summaries = PublicAPI.summaries(projectRoot: root.path, package: nil, type: "Outer.Inner")
        let inner = try #require(summaries.first?.declarations.first)
        #expect(inner.header == "struct Outer.Inner<U> where U: Hashable, T: Equatable")
        #expect(inner.condition == "#if FEATURE / #if EXTRA")
        #expect(PublicAPI.summaries(projectRoot: root.path, package: nil, type: "Hidden.Leaked").isEmpty)
    }

    @Test("Shows a type with public members inside an internal extension")
    func showsPublicMembersInExtension() {
        let summaries = [
            FileSummary(relativePath: "B.swift", package: "Pkg", declarations: [
                Declaration(kind: .extensionKind, header: "extension Foo", access: .internal, members: [
                    Declaration(kind: .function, header: "func exposed()", access: .public)
                ])
            ])
        ]
        let output = PublicAPI.render(summaries)
        #expect(output.contains("extension Foo"))
        #expect(output.contains("exposed"))
    }

    @Test("An oversized first file is counted and omitted from a bounded API response")
    func budgetBoundsFirstFile() {
        let functions = (1...400).map {
            Declaration(kind: .function, header: "func publishedFunction\($0)()", access: .public)
        }
        let small = Declaration(kind: .structKind, header: "struct Small", access: .public)
        let summaries = [
            FileSummary(relativePath: "A.swift", package: "Pkg", declarations: functions),
            FileSummary(relativePath: "B.swift", package: "Pkg", declarations: [small]),
        ]
        let output = PublicAPI.render(summaries, budget: 200)
        #expect(output.contains("declarations: 1"))
        #expect(output.contains("1 file(s) with 400 declaration(s) left out"))
        #expect(output.contains("struct Small"))
        #expect(!output.contains("publishedFunction"))
    }

    @Test("Prints members of a public extension and requirements of a public protocol")
    func rendersPublicExtensionAndProtocolMembers() {
        let source = """
        public extension Foo {
            func bar() {}
        }

        public protocol P {
            func fetch()
        }
        """
        let declarations = SwiftDeclarationExtractor.declarations(source: source)
        let summaries = [FileSummary(relativePath: "C.swift", package: "Pkg", declarations: declarations)]
        let output = PublicAPI.render(summaries)
        #expect(output.contains("extension Foo"))
        #expect(output.contains("bar"))
        #expect(output.contains("protocol P"))
        #expect(output.contains("fetch"))
    }
}
