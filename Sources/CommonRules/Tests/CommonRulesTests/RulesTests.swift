// The tags in a YAML head, the list of tags, and a failed write's words.
import CommonRules
import Foundation
import Testing

@Suite struct TagHeadTests {
    static let note = "---\ntitle: Trips\ntags: [reading, method/survey]\n---\n# Trips\n\nText.\n"

    @Test func readsEachForm() {
        #expect(TagHead.tags(Self.note) == ["reading", "method/survey"])
        #expect(TagHead.tags("---\ntags: a, #b / c\n---\n") == ["a", "b/c"])
        #expect(TagHead.tags("---\ntags:\n  - a\n  - \"b, c\"\n---\n") == ["a", "b, c"])
        #expect(TagHead.tags("tags: [a]\n") == [])
    }

    @Test func addsRenamesAndRemoves() {
        let added = TagHead.adding("draft", to: Self.note)
        #expect(TagHead.tags(added) == ["reading", "method/survey", "draft"])
        #expect(added.hasSuffix("# Trips\n\nText.\n"))
        #expect(TagHead.tags(TagHead.renaming("method", to: "methods", in: Self.note)) == ["reading", "methods/survey"])
        #expect(TagHead.tags(TagHead.removing("method", from: Self.note)) == ["reading"])
    }

    @Test func aHeadLeftEmptyGoesAndOneIsMadeWhenNone() {
        let none = TagHead.removing("a", from: "---\ntags: [a]\n---\nText.\n")
        #expect(none == "Text.\n")
        #expect(TagHead.adding("a", to: "Text.\n") == "---\ntags: [a]\n---\nText.\n")
    }
}

@Suite struct TagListTests {
    @Test func joinedWithParentsAndOnlyWhenNew() {
        #expect(TagList.joined(["a"], carried: ["b/c"]) == ["a", "b", "b/c"])
        #expect(TagList.joined(["a", "b"], carried: ["a"]) == nil)
    }

    @Test func renamedAndRemovedWithWhatIsInside() {
        #expect(TagList.renaming("b", to: "d", in: ["a", "b", "b/c"]) == ["a", "d", "d/c"])
        #expect(TagList.removing("b", from: ["a", "b", "b/c", "bc"]) == ["a", "bc"])
        #expect(TagName.color(of: "b/c") { $0 == "b" ? "pink" : nil } == "pink")
    }
}

@Suite struct WriteFailureTests {
    @Test func namesTheFileAndTheCause() {
        let url = URL(fileURLWithPath: "/tmp/Trips.md")
        let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        #expect(writeFailure(denied, url) == "no permission to write “Trips.md”")
        #expect(writeFailure(denied, nil) == "no permission")
        #expect(writeFailure(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError), url) == "the disk is full")
    }
}
