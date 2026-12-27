import Foundation

/// A whole XML file in memory, names without their prefix.
enum XMLTree {
    final class Node {
        let name: String
        var text = "", attributes: [String: String] = [:], children: [Node] = []
        init(_ name: String) { self.name = name }
        /// The first node at a path like "BookgDt/Dt".
        func at(_ path: String) -> Node? {
            path.split(separator: "/").reduce(self as Node?) { node, part in node?.children.first { $0.name == part } }
        }
        func value(_ path: String) -> String { at(path)?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        func all(_ name: String) -> [Node] { children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) } }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let root = Node("")
        lazy var stack = [root]
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let node = Node(name.split(separator: ":").last.map(String.init) ?? name)
            node.attributes = attributes
            stack.last?.children.append(node)
            stack.append(node)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { if stack.count > 1 { stack.removeLast() } }
        func parser(_ parser: XMLParser, foundCharacters text: String) { stack.last?.text += text }
    }

    static func read(_ data: Data) -> Node? {
        let parser = XMLParser(data: data), reader = Reader()
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        return parser.parse() ? reader.root : nil
    }
}
