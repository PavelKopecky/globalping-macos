import Foundation

/// How the results table sizes HTTP responses, ported from the globalping.io website's `http-size.js`.
///
/// One mode covers every target, like the CLI: `Content-Length` is the encoded size, so it never mixes with decoded
/// body sizes.
public enum HttpSizeMode: Sendable, Hashable {
	/// The `Content-Length` header.
	case contentLength
	/// The UTF-8 size of the body.
	case bytes
	/// No response has a size.
	case none

	/// The mode of a table of results, as the website picks it (`getHttpSizeMode`): content length when any finished
	/// response has a usable `Content-Length` header, otherwise bytes when any has a body. Results still running or
	/// failed count for neither.
	///
	/// Pass the results of every target in the table.
	public init(results: some Sequence<TestResult>) {
		var hasBody = false

		for case .finished(.http(let result)) in results {
			if result.contentLength != nil {
				self = .contentLength
				return
			}

			if !hasBody {
				hasBody = !result.rawOutputBody.isEmpty
			}
		}

		self = hasBody ? .bytes : .none
	}

	/// "Content length" or "Bytes", the website's column title (`getHttpSizeLabel`). The column keeps the content
	/// length title when no response has a size.
	public var title: String {
		self == .bytes ? "Bytes" : "Content length"
	}
}

/// The size of an HTTP response in the results table.
public struct HttpSize: Sendable, Hashable {
	public let bytes: Int
	/// Whether the probe cut the body off, so the response is larger than `bytes`.
	public let isTruncated: Bool

	/// "1234 B" or "10000+ B", as the website writes it.
	public var text: String {
		"\(bytes)\(isTruncated ? "+" : "") B"
	}
}

extension HttpResult {
	/// The probe cuts response bodies to this many UTF-16 code units.
	static let bodyLengthLimit = 10_000

	/// The response's size in the table's mode, as the website's `getHttpSize` gives it; `nil` when the mode gives it
	/// none.
	///
	/// Content length reads the `Content-Length` header, whose name matches in any case; a repeated header counts only
	/// when all its values are equal. Bytes counts the body's UTF-8 bytes, taking the body from `rawOutput` after the
	/// first blank line rather than from `rawBody`; a body the probe cut off (`truncated`, at least 10,000 UTF-16 code
	/// units long) is marked as truncated.
	public func size(in mode: HttpSizeMode) -> HttpSize? {
		switch mode {
			case .contentLength:
				return contentLength.map { HttpSize(bytes: $0, isTruncated: false) }
			case .bytes:
				let body = rawOutputBody

				guard !body.isEmpty else {
					return nil
				}

				return HttpSize(bytes: body.utf8.count, isTruncated: truncated && body.utf16.count >= Self.bodyLengthLimit)
			case .none:
				return nil
		}
	}

	/// The `Content-Length` header as a whole number; a repeated header must repeat the same number.
	var contentLength: Int? {
		guard let value = headers.first(where: { $0.key.lowercased() == "content-length" })?.value else {
			return nil
		}

		let lengths = value.values.map(Self.parseContentLength)

		guard let first = lengths.first ?? nil, lengths.allSatisfy({ $0 == first }) else {
			return nil
		}

		return first
	}

	/// The body as the website reads it: the part of `rawOutput` after the first blank line.
	var rawOutputBody: String {
		HttpRawOutput(rawOutput).body
	}

	private static func parseContentLength(_ value: String) -> Int? {
		let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)

		guard !trimmed.isEmpty, trimmed.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else {
			return nil
		}

		return Int(trimmed)
	}
}

/// HTTP `rawOutput` split at the first blank line, ported from the website's `extractHttpRawOutput`.
struct HttpRawOutput: Sendable, Hashable {
	let headers: String
	let body: String

	init(_ rawOutput: String) {
		let scalars = Array(rawOutput.unicodeScalars)

		// The first match of /(?:\r?\n){2}/.
		func lineBreak(at index: Int) -> Int? {
			if index < scalars.count, scalars[index] == "\n" {
				return index + 1
			}

			if index + 1 < scalars.count, scalars[index] == "\r", scalars[index + 1] == "\n" {
				return index + 2
			}

			return nil
		}

		for start in scalars.indices {
			if let end = lineBreak(at: start).flatMap(lineBreak(at:)) {
				headers = String(String.UnicodeScalarView(scalars[..<start]))
				body = String(String.UnicodeScalarView(scalars[end...]))

				return
			}
		}

		headers = rawOutput
		body = ""
	}
}
