import Foundation

/// The digits typed into the four PIN boxes. Anything that isn't a digit is ignored, so a
/// pasted "12-34" fills all four boxes.
public struct PinEntry: Equatable {
    public static let length = 4
    public private(set) var digits = ""
    public init() {}
    public var isComplete: Bool { digits.count == Self.length }
    public mutating func type(_ text: String) {
        for character in text where character.isASCII && character.isNumber && !isComplete { digits.append(character) }
    }
    public mutating func backspace() { if !digits.isEmpty { digits.removeLast() } }
    public mutating func clear() { digits = "" }
}
