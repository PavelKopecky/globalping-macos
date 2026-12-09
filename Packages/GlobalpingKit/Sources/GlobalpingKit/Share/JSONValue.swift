import Foundation

/// A JSON value that keeps the order of object keys, which `JSONDecoder` and `JSONSerialization` do not. The share
/// port reads measurements through it because the website's output follows the API's key order, for example the
/// order of the CLI flags and of the parts of a location. Models decode with `JSONDecoder.globalping()` as usual.
public enum JSONValue: Sendable, Hashable {
	case null
	case bool(Bool)
	case number(Double)
	case string(String)
	case array([JSONValue])
	/// Members in document order.
	case object([Member])

	public struct Member: Sendable, Hashable {
		public let key: String
		public let value: JSONValue
	}

	public struct ParseError: Error, Sendable, Hashable {
		/// The byte offset where parsing failed.
		public let offset: Int
	}

	public init(parsing data: Data) throws(ParseError) {
		var parser = Parser(bytes: Array(data))
		self = try parser.parseDocument()
	}

	/// The bytes of each element of a JSON array, exactly as written: a way to keep several response bodies in one
	/// blob and get each one back unchanged.
	public static func elements(ofArray data: Data) throws(ParseError) -> [Data] {
		var parser = Parser(bytes: Array(data))

		return try parser.parseArrayElementRanges().map { data.subdata(in: data.startIndex + $0.lowerBound ..< data.startIndex + $0.upperBound) }
	}

	/// A JSON array of the given values, each kept byte for byte; `elements(ofArray:)` splits it again.
	public static func array(joining elements: [Data]) -> Data {
		var data = Data("[".utf8)

		for (index, element) in elements.enumerated() {
			if index > 0 {
				data.append(contentsOf: ",".utf8)
			}

			data.append(element)
		}

		data.append(contentsOf: "]".utf8)

		return data
	}

	// MARK: - Access

	public subscript(key: String) -> JSONValue? {
		guard case .object(let members) = self else {
			return nil
		}

		return members.first { $0.key == key }?.value
	}

	public var members: [Member] {
		if case .object(let members) = self { members } else { [] }
	}

	public var arrayValue: [JSONValue]? {
		if case .array(let values) = self { values } else { nil }
	}

	public var stringValue: String? {
		if case .string(let value) = self { value } else { nil }
	}

	/// A finite number, like JavaScript's `typeof value === 'number' && Number.isFinite(value)`.
	public var numberValue: Double? {
		if case .number(let value) = self, value.isFinite { value } else { nil }
	}

	public var boolValue: Bool? {
		if case .bool(let value) = self { value } else { nil }
	}

	/// Whether JavaScript would treat the value as truthy.
	public var isTruthy: Bool {
		switch self {
			case .null: false
			case .bool(let value): value
			case .number(let value): value != 0 && !value.isNaN
			case .string(let value): !value.isEmpty
			case .array, .object: true
		}
	}

	/// The value as JavaScript's `String(value)` writes it: numbers without a trailing `.0`, arrays joined by
	/// commas, `null` empty inside arrays.
	public var javaScriptString: String {
		switch self {
			case .null: "null"
			case .bool(let value): value ? "true" : "false"
			case .number(let value): Self.javaScriptString(value)
			case .string(let value): value
			case .array(let values): values.map { $0 == .null ? "" : $0.javaScriptString }.joined(separator: ",")
			case .object: "[object Object]"
		}
	}

	/// A number as JavaScript writes it, for the integers and short decimals of measurement results.
	static func javaScriptString(_ value: Double) -> String {
		if value.rounded() == value, abs(value) < 1e21 {
			return String(Int64(value))
		}

		return "\(value)"
	}
}

// MARK: - Parser

private struct Parser {
	let bytes: [UInt8]
	var index = 0

	init(bytes: [UInt8]) {
		self.bytes = bytes
	}

	mutating func parseDocument() throws(JSONValue.ParseError) -> JSONValue {
		let value = try parseValue()
		skipWhitespace()

		guard index == bytes.count else {
			throw error()
		}

		return value
	}

	/// The byte ranges of the top-level array's elements.
	mutating func parseArrayElementRanges() throws(JSONValue.ParseError) -> [Range<Int>] {
		skipWhitespace()
		try expect(UInt8(ascii: "["))
		skipWhitespace()

		var ranges: [Range<Int>] = []

		if peek() == UInt8(ascii: "]") {
			index += 1
		} else {
			while true {
				skipWhitespace()
				let start = index
				_ = try parseValue()
				ranges.append(start ..< index)
				skipWhitespace()

				if peek() == UInt8(ascii: ",") {
					index += 1
				} else {
					try expect(UInt8(ascii: "]"))
					break
				}
			}
		}

		skipWhitespace()

		guard index == bytes.count else {
			throw error()
		}

		return ranges
	}

	private func error() -> JSONValue.ParseError {
		JSONValue.ParseError(offset: index)
	}

	private func peek() -> UInt8? {
		index < bytes.count ? bytes[index] : nil
	}

	private mutating func expect(_ byte: UInt8) throws(JSONValue.ParseError) {
		guard peek() == byte else {
			throw error()
		}

		index += 1
	}

	private mutating func skipWhitespace() {
		while let byte = peek(), byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 {
			index += 1
		}
	}

	private mutating func parseValue() throws(JSONValue.ParseError) -> JSONValue {
		skipWhitespace()

		switch peek() {
			case UInt8(ascii: "{"): return try parseObject()
			case UInt8(ascii: "["): return try parseArray()
			case UInt8(ascii: "\""): return .string(try parseString())
			case UInt8(ascii: "t"): try parseLiteral("true"); return .bool(true)
			case UInt8(ascii: "f"): try parseLiteral("false"); return .bool(false)
			case UInt8(ascii: "n"): try parseLiteral("null"); return .null
			case .some(let byte) where byte == UInt8(ascii: "-") || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte):
				return .number(try parseNumber())
			default: throw error()
		}
	}

	private mutating func parseLiteral(_ literal: String) throws(JSONValue.ParseError) {
		for byte in literal.utf8 {
			try expect(byte)
		}
	}

	private mutating func parseObject() throws(JSONValue.ParseError) -> JSONValue {
		try expect(UInt8(ascii: "{"))
		skipWhitespace()

		var members: [JSONValue.Member] = []

		if peek() == UInt8(ascii: "}") {
			index += 1
			return .object(members)
		}

		while true {
			skipWhitespace()
			let key = try parseString()
			skipWhitespace()
			try expect(UInt8(ascii: ":"))
			let value = try parseValue()

			// A repeated key replaces the value in place, as in JavaScript.
			if let existing = members.firstIndex(where: { $0.key == key }) {
				members[existing] = JSONValue.Member(key: key, value: value)
			} else {
				members.append(JSONValue.Member(key: key, value: value))
			}

			skipWhitespace()

			if peek() == UInt8(ascii: ",") {
				index += 1
			} else {
				try expect(UInt8(ascii: "}"))
				return .object(members)
			}
		}
	}

	private mutating func parseArray() throws(JSONValue.ParseError) -> JSONValue {
		try expect(UInt8(ascii: "["))
		skipWhitespace()

		var values: [JSONValue] = []

		if peek() == UInt8(ascii: "]") {
			index += 1
			return .array(values)
		}

		while true {
			values.append(try parseValue())
			skipWhitespace()

			if peek() == UInt8(ascii: ",") {
				index += 1
			} else {
				try expect(UInt8(ascii: "]"))
				return .array(values)
			}
		}
	}

	private mutating func parseNumber() throws(JSONValue.ParseError) -> Double {
		let start = index

		while let byte = peek(), byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+") || byte == UInt8(ascii: ".")
			|| byte == UInt8(ascii: "e") || byte == UInt8(ascii: "E") || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte)
		{
			index += 1
		}

		guard let text = String(bytes: bytes[start ..< index], encoding: .ascii), let value = Double(text) else {
			throw JSONValue.ParseError(offset: start)
		}

		return value
	}

	private mutating func parseString() throws(JSONValue.ParseError) -> String {
		try expect(UInt8(ascii: "\""))

		var scalars = String.UnicodeScalarView()
		var run = index

		func flush(upTo end: Int) throws(JSONValue.ParseError) {
			guard run < end else {
				return
			}

			guard let text = String(bytes: bytes[run ..< end], encoding: .utf8) else {
				throw JSONValue.ParseError(offset: run)
			}

			scalars.append(contentsOf: text.unicodeScalars)
		}

		while let byte = peek() {
			switch byte {
				case UInt8(ascii: "\""):
					try flush(upTo: index)
					index += 1

					return String(scalars)
				case UInt8(ascii: "\\"):
					try flush(upTo: index)
					index += 1
					scalars.append(try parseEscape())
					run = index
				case 0x00 ..< 0x20:
					throw error()
				default:
					index += 1
			}
		}

		throw error()
	}

	private mutating func parseEscape() throws(JSONValue.ParseError) -> Unicode.Scalar {
		guard let byte = peek() else {
			throw error()
		}

		index += 1

		switch byte {
			case UInt8(ascii: "\""): return "\""
			case UInt8(ascii: "\\"): return "\\"
			case UInt8(ascii: "/"): return "/"
			case UInt8(ascii: "b"): return "\u{08}"
			case UInt8(ascii: "f"): return "\u{0C}"
			case UInt8(ascii: "n"): return "\n"
			case UInt8(ascii: "r"): return "\r"
			case UInt8(ascii: "t"): return "\t"
			case UInt8(ascii: "u"):
				let high = try parseHexQuad()

				// A surrogate pair is two escapes.
				if (0xD800 ..< 0xDC00).contains(high), peek() == UInt8(ascii: "\\"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "u") {
					index += 2
					let low = try parseHexQuad()

					if (0xDC00 ..< 0xE000).contains(low), let scalar = Unicode.Scalar(0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)) {
						return scalar
					}
				}

				return Unicode.Scalar(high) ?? "\u{FFFD}"
			default:
				throw error()
		}
	}

	private mutating func parseHexQuad() throws(JSONValue.ParseError) -> UInt32 {
		guard index + 4 <= bytes.count, let text = String(bytes: bytes[index ..< index + 4], encoding: .ascii), let value = UInt32(text, radix: 16) else {
			throw error()
		}

		index += 4

		return value
	}
}
