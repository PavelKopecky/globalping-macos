import Foundation

/// Number formatting as the website's JavaScript produces it.
enum BreakdownFormat {
	/// `formatTimingValue` in `_.js`: two decimals below 10, one below 100, whole numbers above.
	static func timing(_ value: Double) -> String {
		let hundredths = fixed(value, digits: 2)

		if Double(hundredths)! < 10 {
			return hundredths
		}

		let tenths = fixed(value, digits: 1)

		if Double(tenths)! < 100 {
			return tenths
		}

		return String(ResultSummary.roundHalfUp(value))
	}

	/// `Math.round`, as the results table shows whole milliseconds.
	static func wholeNumber(_ value: Double) -> String {
		String(ResultSummary.roundHalfUp(value))
	}

	/// `Math.round(value * 10) / 10`, shown as JavaScript prints numbers.
	static func tenths(_ value: Double) -> String {
		ResultSorting.javaScriptString(Double(ResultSummary.roundHalfUp(value * 10)) / 10)
	}

	/// JavaScript's `Number.prototype.toFixed` for non-negative values and at least one digit: it rounds the exact
	/// binary value and takes the larger candidate on a tie, unlike `%.*f`, which rounds ties to even.
	static func fixed(_ value: Double, digits: Int) -> String {
		// 60 decimals print the exact binary value of any double from 2⁻⁸ upwards, and enough of a smaller one
		// to tell which way it rounds.
		let exact = Array(String(format: "%.60f", value).utf8)
		let point = exact.firstIndex(of: UInt8(ascii: "."))!
		var kept = Array(exact[..<point] + exact[(point + 1)...].prefix(digits))

		if exact[point + 1 + digits] >= UInt8(ascii: "5") {
			var index = kept.count - 1

			while index >= 0, kept[index] == UInt8(ascii: "9") {
				kept[index] = UInt8(ascii: "0")
				index -= 1
			}

			if index >= 0 {
				kept[index] += 1
			} else {
				kept.insert(UInt8(ascii: "1"), at: 0)
			}
		}

		kept.insert(UInt8(ascii: "."), at: kept.count - digits)

		return String(decoding: kept, as: UTF8.self)
	}
}
