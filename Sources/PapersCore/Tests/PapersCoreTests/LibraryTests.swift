// BibTeX read and written, two records of one paper merged, and search over a library's papers.
import Foundation
import PapersCore
import Testing

@Suite struct BibTeXTests {
    static let bib = """
    @string{icml = "International Conference on Machine Learning"}
    @inproceedings{doe2024trips,
      author = {Doe, Jane and M{\\"u}ller, Max},
      title = {{Trips} Through a Paper},
      booktitle = icml # " 2024",
      year = 2024,
      pages = "1--10"
    }
    """

    @Test func readsEachFormOfValue() throws {
        let e = try #require(BibTeX.parse(Self.bib).first)
        #expect(e.type == "inproceedings" && e.key == "doe2024trips")
        #expect(e["title"] == "{Trips} Through a Paper")
        #expect(e["booktitle"].map(BibTeX.plain) == "International Conference on Machine Learning 2024")
        #expect(e["year"] == "2024" && e["pages"] == "1--10")
        #expect(e.names.map(BibTeX.lastName) == ["Doe", "Müller"])
    }

    @Test func writtenAndReadBackTheSame() throws {
        let e = try #require(BibTeX.parse(Self.bib).first)
        let again = try #require(BibTeX.parse(e.text).first)
        #expect(again == e)
        #expect(BibTeX.parse(again.text).first == e)
    }
}

@Suite struct MergingTests {
    static func entry(_ type: String, _ key: String, _ fields: [(String, String)]) -> BibEntry {
        BibEntry(type: type, key: key, fields: fields.map { BibField(name: $0.0, value: $0.1) })
    }

    @Test func aPreprintTakesItsPublishedRecordAndKeepsItsOwn() {
        let preprint = Self.entry("misc", "doe2024trips", [("title", "Trips Through a Paper"), ("author", "Doe, Jane"),
            ("eprint", "2401.01234"), ("archiveprefix", "arXiv"), ("added", "2024-01-05"), ("abstract", "We count trips.")])
        let published = Self.entry("inproceedings", "Doe2024", [("title", "Trips Through a Paper"), ("author", "Doe, Jane"),
            ("booktitle", "ICML"), ("year", "2024"), ("doi", "10.1000/trips")])
        let merged = Record.merge(preprint, with: published)
        #expect(merged.type == "inproceedings" && merged.key == "doe2024trips")
        #expect(merged["booktitle"] == "ICML" && merged["doi"] == "10.1000/trips")
        #expect(merged["eprint"] == "2401.01234" && merged["abstract"] == "We count trips.")
        #expect(merged["added"] == "2024-01-05")
    }

    @Test func twoPublishedRecordsFillEachOthersGaps() {
        let a = Self.entry("article", "a", [("title", "T"), ("journal", "J"), ("tags", "mine")])
        let b = Self.entry("article", "b", [("title", "T2"), ("volume", "3"), ("tags", "theirs")])
        let merged = Record.merge(a, with: b)
        #expect(merged.key == "a" && merged["title"] == "T" && merged["volume"] == "3" && merged["tags"] == "mine")
    }
}

@Suite struct SearchTests {
    static let papers = [
        Paper(entry: BibTeX.parse("@article{erdos1959, author = {Erd{\\H{o}}s, Paul}, title = {On Random Graphs}, journal = {Publ. Math.}, year = {1959}, tags = {graphs/random}}").first!, files: []),
        Paper(entry: BibTeX.parse("@misc{doe2024, author = {Doe, Jane}, title = {Trips Through a Paper}, year = {2024}, abstract = {Readers move between figures.}}").first!, files: []),
    ]
    static func found(_ query: String) -> [String] { papers.filter { Search.matches($0, query) }.map(\.key) }

    @Test func everyWordInTheRecordAnyOrderNoAccents() {
        #expect(Self.found("random erdos") == ["erdos1959"])
        #expect(Self.found("Erdős") == ["erdos1959"])
        #expect(Self.found("figures readers") == ["doe2024"])
        #expect(Self.found("graphs") == ["erdos1959"])
        #expect(Self.found("random trips").isEmpty)
        #expect(Self.found("").count == 2)
    }

    @Test func aWordStartsAWordAndQuotesKeepAPhrase() {
        #expect(Self.found("andom").isEmpty)
        #expect(Search.words("\"random graphs\" erdos") == ["random graphs", "erdos"])
        #expect(Self.found("\"graphs on\"").isEmpty)
    }
}
