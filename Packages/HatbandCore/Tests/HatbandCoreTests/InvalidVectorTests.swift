import Foundation
import Testing
@testable import HatbandCore

/// `spec/vectors/invalid.json`, the shared catalogue of maps every HB1 decoder
/// must refuse.
///
/// The positive vectors were always shared; the negative ones were two
/// hand-written lists, and they had already drifted — fifteen cases here against
/// twenty-four in `site/test/vectors.test.mjs`. Divergence between the two
/// implementations is the one failure mode this project cannot see from inside
/// either of them, and it is not hypothetical: the app and the page disagreed
/// about punycode hosts for two versions while both suites passed.
private let invalidURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("spec/vectors/invalid.json")

private func hexBytes(_ hex: String) -> [UInt8] {
    var out: [UInt8] = []
    var iterator = hex.makeIterator()
    while let high = iterator.next(), let low = iterator.next() {
        out.append(UInt8(String([high, low]), radix: 16)!)
    }
    return out
}

/// The tagged encoding the file documents: one of uint, nint, bytes, text, array.
private func value(_ json: Any) throws -> CBOR {
    let object = try #require(json as? [String: Any], "a value must be a tagged object")
    if let n = object["uint"] as? NSNumber { return .unsigned(n.uint64Value) }
    if let n = object["nint"] as? NSNumber { return .negative(n.uint64Value - 1) }
    if let hex = object["bytes"] as? String { return .bytes(hexBytes(hex)) }
    if let text = object["text"] as? String { return .text(text) }
    if let items = object["array"] as? [Any] { return .array(try items.map(value)) }
    Issue.record("unknown value tag in \(object)")
    throw CardError.notAMap
}

/// Name, key, and the two numbers `wrongLength` carries.
private func shape(_ error: CardError) -> (String, UInt64?, [Int]?, Int?) {
    switch error {
    case .notAMap: ("notAMap", nil, nil, nil)
    case .wrongType(let key): ("wrongType", key.rawValue, nil, nil)
    case .wrongLength(let key, let expected, let actual): ("wrongLength", key.rawValue, expected, actual)
    case .badCustomField: ("badCustomField", nil, nil, nil)
    case .outOfRange(let key): ("outOfRange", key.rawValue, nil, nil)
    case .missing(let key): ("missing", key.rawValue, nil, nil)
    case .notCanonical(let key): ("notCanonical", key.rawValue, nil, nil)
    }
}

@Test func everyInvalidVectorIsRefusedWithTheNamedError() throws {
    let data = try Data(contentsOf: invalidURL)
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(root["format"] as? String == "HB1")
    let cases = try #require(root["cases"] as? [[String: Any]])
    #expect(cases.count >= 29, "the catalogue shrank")

    let baseName = try #require(root["base"] as? String)
    let cardsURL = invalidURL.deletingLastPathComponent().appendingPathComponent("cards.json")
    let cardsRoot = try #require(
        try JSONSerialization.jsonObject(with: try Data(contentsOf: cardsURL)) as? [String: Any])
    let vectors = try #require(cardsRoot["vectors"] as? [[String: Any]])
    let baseVector = try #require(vectors.first { $0["name"] as? String == baseName },
                                  "no vector named \(baseName)")
    // Nested #require does not compile; each one gets its own line.
    let baseHex = try #require(baseVector["cbor"] as? String)
    let baseMap = try #require(CBOR.decode(hexBytes(baseHex)).mapValue)

    var seen = Set<String>()
    for entry in cases {
        let name = try #require(entry["name"] as? String)
        #expect(seen.insert(name).inserted, "two cases named \(name)")
        var map = baseMap
        for (key, raw) in (entry["set"] as? [String: Any]) ?? [:] {
            let number = try #require(UInt64(key))
            map[CBOR.unsigned(number)] = try value(raw)
        }
        for key in (entry["remove"] as? [NSNumber]) ?? [] {
            map[CBOR.unsigned(key.uint64Value)] = nil
        }
        do {
            _ = try Card(cbor: .map(map))
            Issue.record("\(name) was accepted")
        } catch let error as CardError {
            let (got, key, expected, actual) = shape(error)
            #expect(got == entry["error"] as? String, "\(name): \(error)")
            if let wantedKey = entry["key"] as? NSNumber, let key {
                #expect(key == wantedKey.uint64Value, "\(name) named key \(key)")
            }
            if let wanted = entry["expected"] as? [NSNumber] {
                #expect(expected == wanted.map(\.intValue), "\(name) expected lengths")
            }
            if let wanted = entry["actual"] as? NSNumber {
                #expect(actual == wanted.intValue, "\(name) actual length")
            }
        } catch {
            Issue.record("\(name) threw \(error), which is not a CardError")
        }
    }
}
