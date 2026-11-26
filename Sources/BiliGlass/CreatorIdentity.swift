import CoreFoundation
import Foundation

struct CreatorIdentity: Identifiable, Equatable {
  let id: Int
  let name: String

  /// Bilibili supplies both JSON integers and decimal strings. Never round-trip through Double.
  static func number(_ raw: Any?) -> Int? {
    let digits: String
    switch raw {
    case let string as String:
      digits = string.trimmingCharacters(in: .whitespacesAndNewlines)
    case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
      digits = number.stringValue
    default:
      return nil
    }
    guard digits.utf8.allSatisfy({ (48...57).contains($0) }), let mid = Int(digits), mid > 0 else { return nil }
    return mid
  }

  static func mentions(in message: String, metadata: Any?) -> [Self] {
    guard let names = metadata as? [String: Any], message.utf16.count <= 64000 else { return [] }
    return names.prefix(128).compactMap { name, value -> (String.Index, Self)? in
      guard !name.isEmpty, let id = number(value),
            let range = message.range(of: "@" + name) else { return nil }
      return (range.lowerBound, Self(id: id, name: "@" + name))
    }.sorted { $0.0 < $1.0 }.map(\.1)
  }
}
