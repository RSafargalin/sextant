import Foundation

/// The `api --type` filter over a public surface: which declarations a type name names, and, when
/// it names no type, whose member it is.
enum TypeFilter {
    /// The surface narrowed to what `query` names, file by file in source order:
    /// - a top-level declaration of any kind with that name;
    /// - a type or typealias at any depth whose qualified name (`Outer.Mid.Deep`) ends with the
    ///   query's components — `Deep`, `Mid.Deep` and `Outer.Mid.Deep` all name it;
    /// - an extension whose extended type ends with them (`extension Outer.Mid` is part of `Mid`).
    ///
    /// Every match is kept, so two types sharing a simple name are both listed. A nested match is
    /// listed on its own, with its members, and its header names it by its qualified name.
    static func matches(of query: String, in files: [FileSummary]) -> [FileSummary] {
        let wanted = components(query)
        guard !wanted.isEmpty else { return [] }
        return files.compactMap { file in
            var kept: [Declaration] = []
            for declaration in file.declarations {
                let path: [String]
                if declaration.kind == .extensionKind {
                    path = components(declaration.extensionParts.extendedType)
                    if path.isEmpty ? wanted == plain(declaration.name) : ends(path, with: wanted) {
                        kept.append(declaration)
                    }
                } else {
                    path = plain(declaration.name)
                    if wanted == path { kept.append(declaration) }
                }
                if declaration.kind.isType {
                    collectNested(in: declaration, under: path, wanted: wanted, into: &kept)
                }
            }
            return kept.isEmpty ? nil : FileSummary(relativePath: file.relativePath, package: file.package, declarations: kept)
        }
    }

    /// Qualified names of the types and extensions in the surface that have a member called
    /// `query`'s last component (inside a type whose qualified name ends with the rest of it, when
    /// the query is qualified), in the order they appear. Empty when no member has that name.
    static func owners(ofMember query: String, in files: [FileSummary]) -> [String] {
        let wanted = components(query)
        guard let member = wanted.last else { return [] }
        let ownerSuffix = Array(wanted.dropLast())
        var owners: [String] = []
        func visit(_ declarations: [Declaration], under path: [String]) {
            for declaration in declarations {
                if !path.isEmpty, memberNames(of: declaration).contains(member), ends(path, with: ownerSuffix) {
                    let owner = path.joined(separator: ".")
                    if !owners.contains(owner) { owners.append(owner) }
                }
                guard declaration.kind.isType else { continue }
                let inner = declaration.kind == .extensionKind
                    ? components(declaration.extensionParts.extendedType) : path + plain(declaration.name)
                visit(declaration.members, under: inner)
            }
        }
        for file in files { visit(file.declarations, under: []) }
        return owners
    }

    private static func collectNested(in parent: Declaration, under path: [String], wanted: [String],
                                      conditions: [String] = [], requirements: [String] = [],
                                      into kept: inout [Declaration]) {
        let conditions = conditions + [parent.condition].compactMap { $0 }
        let requirements = requirements + [whereRequirements(in: parent.header)].compactMap { $0 }
        for member in parent.members where isNamedType(member) {
            let qualified = path + plain(member.name)
            if ends(qualified, with: wanted) {
                let guards = conditions + [member.condition].compactMap { $0 }
                let qualifiedHeader = header(of: member, qualifiedAs: qualified.joined(separator: "."))
                let suffix = requirements.isEmpty ? "" :
                    (whereRequirements(in: qualifiedHeader) == nil ? " where " : ", ")
                    + requirements.joined(separator: ", ")
                kept.append(member.with(header: qualifiedHeader + suffix,
                                        condition: guards.isEmpty ? nil : guards.joined(separator: " / ")))
            }
            if member.kind.isType {
                collectNested(in: member, under: qualified, wanted: wanted,
                              conditions: conditions, requirements: requirements, into: &kept)
            }
        }
    }

    private static func whereRequirements(in header: String) -> String? {
        let prefix = Declaration.topLevelPrefix(of: header, endingAt: " where ")
        guard prefix.count < header.count else { return nil }
        return String(header.dropFirst(prefix.count + " where ".count))
    }

    /// A type a name can denote: a nominal type or a typealias. An extension is not one.
    private static func isNamedType(_ declaration: Declaration) -> Bool {
        (declaration.kind.isType && declaration.kind != .extensionKind) || declaration.kind == .typealiasKind
    }

    /// `path` ends with `suffix`, component by component; an empty suffix ends every path.
    private static func ends(_ path: [String], with suffix: [String]) -> Bool {
        suffix.count <= path.count && Array(path.suffix(suffix.count)) == suffix
    }

    /// A written type (`Outer<T>.Mid`, `` `Box` ``) as the components of its qualified name, with
    /// generic arguments and backticks left out.
    static func components(_ written: String) -> [String] {
        var outside = "", depth = 0
        for character in written {
            switch character {
            case "<": depth += 1
            case ">": depth = max(0, depth - 1)
            default: if depth == 0 { outside.append(character) }
            }
        }
        return outside.split(separator: ".")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "` ")) }
            .filter { !$0.isEmpty }
    }

    /// A declared name as one path component, without backticks: `` `Box` `` names `Box`.
    private static func plain(_ name: String) -> [String] {
        [name.trimmingCharacters(in: CharacterSet(charactersIn: "` "))]
    }

    /// Every name a declaration introduces: each case of a case list, each binding of a
    /// multi-binding property (`var x = …, y = …`), otherwise its name.
    private static func memberNames(of declaration: Declaration) -> [String] {
        switch declaration.kind {
        case .caseKind:
            return declaration.name.components(separatedBy: ", ").flatMap(plain)
        case .property:
            let tokens = declaration.header.components(separatedBy: " ")
            guard let keyword = tokens.firstIndex(where: { $0 == "var" || $0 == "let" }) else { return plain(declaration.name) }
            let bindings = tokens[(keyword + 1)...].joined(separator: " ")
            let names = Declaration.splitTopLevel(bindings, separator: ",").map { binding in
                binding.trimmingCharacters(in: .whitespaces)
                    .prefix { $0 != ":" && $0 != " " && $0 != "=" }
                    .trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            }.filter { !$0.isEmpty }
            return names.isEmpty ? plain(declaration.name) : names
        default:
            return plain(declaration.name)
        }
    }

    /// The header with the declared name replaced by its qualified name: `struct Mid<T>: P` →
    /// `struct Outer.Mid<T>: P`.
    private static func header(of declaration: Declaration, qualifiedAs qualified: String) -> String {
        var tokens = declaration.header.components(separatedBy: " ")
        let keyword = declaration.kind.rawValue
        guard let index = tokens.firstIndex(of: keyword), index + 1 < tokens.count else { return declaration.header }
        let token = tokens[index + 1]
        let nameEnd = token.firstIndex { $0 == "<" || $0 == ":" || $0 == "(" } ?? token.endIndex
        tokens[index + 1] = qualified + token[nameEnd...]
        return tokens.joined(separator: " ")
    }
}
