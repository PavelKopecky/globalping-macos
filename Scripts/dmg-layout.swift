// The look of the release disk image's window: its background picture and the Finder layout (`.DS_Store`) that shows
// it, with the app on the left and an Applications link on the right. Both share the layout below, so the picture's
// arrow and label plates line up with the icons Finder places. No Finder scripting: the `.DS_Store` is written
// directly, so it works without Automation permission, on CI and over SSH.
//
// Usage:
//   xcrun swift Scripts/dmg-layout.swift background [output folder]
//     Renders background.png (640 × 400) and background@2x.png into the folder, Scripts/dmg by default. The PNGs are
//     committed; rerun after changing the layout or the colours. Needs the Lexend fonts in App/Resources/Fonts.
//   xcrun swift Scripts/dmg-layout.swift ds-store <mounted volume> <app name> <background path in the volume>
//     Writes the volume's .DS_Store for a writable image mounted at <mounted volume>, where the app, the Applications
//     link and the background (such as .background/background.tiff) already are. Mount it at /Volumes/<volume name>,
//     where people will see it: the background's alias records that path. Scripts/release.sh runs this.
//
// The .DS_Store is a "buddy allocator" file holding one B-tree leaf of records (format described by Wim Lewis and
// Mark Mentovai, as implemented by dmgbuild's ds_store and mac_alias). Finder reads the window's bounds from `bwsp`,
// the icon view options with the background from `icvp` (an alias record to it) and each item's position from `Iloc`.
// The background is not also recorded as a bookmark (`pBBk`): bookmarks to a file on a disk image keep the image's
// path on the building Mac.

import AppKit
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Layout

enum Layout {
	/// The window's content, in points; the picture has the same size. Finder may count the title bar in the window's
	/// height, so the bottom 40 points of the picture are plain.
	static let window = CGSize(width: 640, height: 400)
	/// Where the window opens on screen, from the top left.
	static let windowOrigin = CGPoint(x: 200, y: 120)
	static let iconSize: CGFloat = 128
	static let textSize: CGFloat = 13
	/// The centres of the two icons, from the window's top left.
	static let app = CGPoint(x: 170, y: 196)
	static let applications = CGPoint(x: 470, y: 196)
	/// The plate behind an icon's name: centred this far below the icon's centre.
	static let labelOffset: CGFloat = 80
	static let labelPlate = CGSize(width: 124, height: 22)
}

/// The app's dark palette (App/Resources/Assets.xcassets), plus the label plate.
enum Colors {
	/// `Page`, dark.
	static let page = rgb(0x13, 0x17, 0x28)
	/// `Brand`.
	static let brand = rgb(0x17, 0xD4, 0xA7)
	/// `TextPrimary`, dark.
	static let textPrimary = rgb(0xEE, 0xF3, 0xFB)
	/// `TextSecondary`, dark.
	static let textSecondary = rgb(0xA9, 0xB6, 0xCD)
	/// Finder draws icon names in black in light mode and in white in dark mode. This slate has a contrast of at least
	/// 4.3:1 with both, so the names read on the navy page in either mode.
	static let labelPlate = rgb(0x6B, 0x7A, 0x93)

	private static func rgb(_ red: Int, _ green: Int, _ blue: Int) -> CGColor {
		CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
	}
}

// MARK: - Background

func renderBackground(into folder: URL) throws {
	let fonts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../App/Resources/Fonts").standardizedFileURL

	for name in ["Lexend-Regular", "Lexend-SemiBold"] {
		let url = fonts.appendingPathComponent("\(name).ttf")
		var error: Unmanaged<CFError>?

		guard CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) else {
			throw ScriptError("Couldn’t register \(url.path): \(error.map { String(describing: $0.takeRetainedValue()) } ?? "unknown error")")
		}
	}

	try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

	for scale in [1, 2] {
		let name = scale == 1 ? "background.png" : "background@\(scale)x.png"

		try writePNG(drawBackground(scale: CGFloat(scale)), dpi: 72 * scale, to: folder.appendingPathComponent(name))
		print("Wrote \(folder.appendingPathComponent(name).path)")
	}
}

func drawBackground(scale: CGFloat) throws -> CGImage {
	let size = Layout.window
	guard let context = CGContext(
		data: nil,
		width: Int(size.width * scale),
		height: Int(size.height * scale),
		bitsPerComponent: 8,
		bytesPerRow: 0,
		space: CGColorSpace(name: CGColorSpace.sRGB)!,
		bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
	) else {
		throw ScriptError("Couldn’t create a bitmap context")
	}

	// Points from the top left, like Finder's icon positions.
	context.scaleBy(x: scale, y: scale)
	context.translateBy(x: 0, y: size.height)
	context.scaleBy(x: 1, y: -1)

	context.setFillColor(Colors.page)
	context.fill(CGRect(origin: .zero, size: size))

	try drawText("Drag Globalping to Applications to install it", font: "Lexend-Regular", size: 15, color: Colors.textSecondary, centerX: size.width / 2, baselineY: 74, in: context)

	// The arrow from the app to Applications: a line with an open head, in brand teal.
	let arrowY = Layout.app.y
	let start = Layout.app.x + Layout.iconSize / 2 + 28
	let end = Layout.applications.x - Layout.iconSize / 2 - 28
	let head: CGFloat = 9

	context.setStrokeColor(Colors.brand)
	context.setLineWidth(2.5)
	context.setLineCap(.round)
	context.setLineJoin(.round)
	context.move(to: CGPoint(x: start, y: arrowY))
	context.addLine(to: CGPoint(x: end, y: arrowY))
	context.move(to: CGPoint(x: end - head, y: arrowY - head))
	context.addLine(to: CGPoint(x: end, y: arrowY))
	context.addLine(to: CGPoint(x: end - head, y: arrowY + head))
	context.strokePath()

	// Plates behind the icons' names.
	context.setFillColor(Colors.labelPlate)

	for icon in [Layout.app, Layout.applications] {
		let plate = CGRect(
			x: icon.x - Layout.labelPlate.width / 2,
			y: icon.y + Layout.labelOffset - Layout.labelPlate.height / 2,
			width: Layout.labelPlate.width,
			height: Layout.labelPlate.height
		)

		context.addPath(CGPath(roundedRect: plate, cornerWidth: plate.height / 2, cornerHeight: plate.height / 2, transform: nil))
		context.fillPath()
	}

	guard let image = context.makeImage() else {
		throw ScriptError("Couldn’t render the background")
	}

	return image
}

/// Draws one line of text centred on `centerX`, in a context flipped to top-left coordinates.
func drawText(_ text: String, font name: String, size: CGFloat, color: CGColor, centerX: CGFloat, baselineY: CGFloat, in context: CGContext) throws {
	let font = CTFontCreateWithName(name as CFString, size, nil)

	guard CTFontCopyPostScriptName(font) as String == name else {
		throw ScriptError("The font \(name) isn’t available")
	}

	let attributes: [NSAttributedString.Key: Any] = [
		NSAttributedString.Key(kCTFontAttributeName as String): font,
		NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
	]
	let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
	let width = CTLineGetTypographicBounds(line, nil, nil, nil)

	context.saveGState()
	// Text draws upright in the unflipped space.
	context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
	context.textPosition = CGPoint(x: centerX - width / 2, y: baselineY)
	CTLineDraw(line, context)
	context.restoreGState()
}

func writePNG(_ image: CGImage, dpi: Int, to url: URL) throws {
	guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
		throw ScriptError("Couldn’t write \(url.path)")
	}

	let properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary

	CGImageDestinationAddImage(destination, image, properties)

	guard CGImageDestinationFinalize(destination) else {
		throw ScriptError("Couldn’t write \(url.path)")
	}
}

// MARK: - .DS_Store

func writeDSStore(volume: URL, appName: String, backgroundPath: String) throws {
	guard let volumeName = try volume.resourceValues(forKeys: [.volumeNameKey]).volumeName else {
		throw ScriptError("\(volume.path) isn’t a mounted volume")
	}

	let background = volume.appendingPathComponent(backgroundPath)
	let window = CGRect(origin: Layout.windowOrigin, size: Layout.window)

	let windowSettings: [String: Any] = [
		"WindowBounds": "{{\(Int(window.minX)), \(Int(window.minY))}, {\(Int(window.width)), \(Int(window.height))}}",
		"ShowToolbar": false,
		"ShowSidebar": false,
		"ContainerShowSidebar": false,
		"ShowStatusBar": false,
		"ShowPathbar": false,
		"ShowTabView": false,
		"PreviewPaneVisibility": false,
		"SidebarWidth": 180,
	]
	let iconView: [String: Any] = [
		"viewOptionsVersion": 1,
		"backgroundType": 2,
		"backgroundImageAlias": try aliasRecord(for: background, volume: volume, volumeName: volumeName),
		"backgroundColorRed": 1.0,
		"backgroundColorGreen": 1.0,
		"backgroundColorBlue": 1.0,
		"arrangeBy": "none",
		"gridOffsetX": 0.0,
		"gridOffsetY": 0.0,
		"gridSpacing": 100.0,
		"iconSize": Double(Layout.iconSize),
		"textSize": Double(Layout.textSize),
		"labelOnBottom": true,
		"showIconPreview": true,
		"showItemInfo": false,
		"scrollPositionX": 0.0,
		"scrollPositionY": 0.0,
	]

	let records = [
		DSRecord(".", "bwsp", blob: try binaryPlist(windowSettings)),
		DSRecord(".", "icvp", blob: try binaryPlist(iconView)),
		DSRecord(".", "vSrn", long: 1),
		DSRecord(appName, "Iloc", blob: iconLocation(Layout.app)),
		DSRecord("Applications", "Iloc", blob: iconLocation(Layout.applications)),
	]

	try buddyFile(records: records).write(to: volume.appendingPathComponent(".DS_Store"))
	print("Wrote \(volume.appendingPathComponent(".DS_Store").path)")
}

struct DSRecord {
	let name: String
	let code: String
	let payload: Data

	init(_ name: String, _ code: String, blob: Data) {
		self.name = name
		self.code = code
		var payload = Data("blob".utf8)
		payload.append(uint32: UInt32(blob.count))
		payload.append(blob)
		self.payload = payload
	}

	init(_ name: String, _ code: String, long value: UInt32) {
		self.name = name
		self.code = code
		var payload = Data("long".utf8)
		payload.append(uint32: value)
		self.payload = payload
	}

	var encoded: Data {
		var data = Data()
		let utf16 = Array(name.utf16)
		data.append(uint32: UInt32(utf16.count))
		utf16.forEach { data.append(uint16: $0) }
		data.append(Data(code.utf8))
		data.append(payload)
		return data
	}
}

/// An icon's position: its centre, then two fields Finder always writes as these values.
func iconLocation(_ point: CGPoint) -> Data {
	var data = Data()
	data.append(uint32: UInt32(point.x))
	data.append(uint32: UInt32(point.y))
	data.append(uint32: 0xFFFF_FFFF)
	data.append(uint32: 0xFFFF_0000)
	return data
}

func binaryPlist(_ dictionary: [String: Any]) throws -> Data {
	try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
}

/// The buddy allocator file with its blocks at fixed places: the header in the first 32 bytes, the B-tree's
/// superblock (`DSDB`) in the next 32, the allocator's own block at 2048 and the single leaf at 4096. Addresses are
/// counted from byte 4 of the file.
func buddyFile(records: [DSRecord]) throws -> Data {
	let sorted = records.sorted { ($0.name.lowercased(), $0.code) < ($1.name.lowercased(), $1.code) }
	var file = Data(count: 4 + 8192)

	func write(_ data: Data, at address: Int) {
		file.replaceSubrange(4 + address ..< 4 + address + data.count, with: data)
	}

	// Header: the magic, the allocator block's offset and size (twice), then bytes Finder ignores.
	var header = Data()
	header.append(uint32: 1)
	header.append(Data("Bud1".utf8))
	header.append(uint32: 2048)
	header.append(uint32: 2048)
	header.append(uint32: 2048)
	header.append(Data([0x00, 0x00, 0x10, 0x0C, 0x00, 0x00, 0x00, 0x87, 0x00, 0x00, 0x20, 0x0B, 0x00, 0x00, 0x00, 0x00]))
	file.replaceSubrange(0 ..< header.count, with: header)

	// The allocator block: block addresses (offset | log2 size), the table of contents and the free lists.
	let blockAddresses: [UInt32] = [2048 | 11, 32 | 5, 4096 | 12]
	var allocator = Data()
	allocator.append(uint32: UInt32(blockAddresses.count))
	allocator.append(uint32: 0)
	(0 ..< 256).forEach { allocator.append(uint32: $0 < blockAddresses.count ? blockAddresses[$0] : 0) }
	allocator.append(uint32: 1)
	allocator.append(UInt8(4))
	allocator.append(Data("DSDB".utf8))
	allocator.append(uint32: 1)

	// What is left of the 2 GB space once the blocks above are taken: one free block of each other width.
	for width in 0 ..< 32 {
		let free: [UInt32] = (6 ... 10).contains(width) || (13 ... 30).contains(width) ? [1 << UInt32(width)] : []
		allocator.append(uint32: UInt32(free.count))
		free.forEach { allocator.append(uint32: $0) }
	}

	write(allocator, at: 2048)

	// The superblock: root node block, levels below it, records, nodes, page size.
	var superblock = Data()
	[2, 0, UInt32(sorted.count), 1, 4096].forEach { superblock.append(uint32: $0) }
	write(superblock, at: 32)

	// The leaf: no child pointer, the record count, the records in order.
	var leaf = Data()
	leaf.append(uint32: 0)
	leaf.append(uint32: UInt32(sorted.count))
	sorted.forEach { leaf.append($0.encoded) }

	guard leaf.count <= 4096 else {
		throw ScriptError("The records need \(leaf.count) bytes, more than one 4096-byte node")
	}

	write(leaf, at: 4096)

	return file
}

/// A classic Mac OS alias record (version 2) to a file on the volume, as Finder stores the background picture.
func aliasRecord(for file: URL, volume: URL, volumeName: String) throws -> Data {
	let manager = FileManager.default
	let fileAttributes = try manager.attributesOfItem(atPath: file.path)
	let folder = file.deletingLastPathComponent()
	let folderAttributes = try manager.attributesOfItem(atPath: folder.path)
	let volumeAttributes = try manager.attributesOfItem(atPath: volume.path)

	func cnid(_ attributes: [FileAttributeKey: Any]) -> UInt32 {
		UInt32((attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0)
	}

	/// Seconds since 1904, the Mac epoch.
	func macTime(_ attributes: [FileAttributeKey: Any]) -> Double {
		((attributes[.creationDate] as? Date) ?? Date(timeIntervalSince1970: 0)).timeIntervalSince1970 + 2_082_844_800
	}

	let volumeDate = macTime(volumeAttributes)
	let fileDate = macTime(fileAttributes)
	let relativePath = String(file.path.dropFirst(volume.path.count))
	let folderCNIDs: [UInt32] = {
		var cnids: [UInt32] = []
		var current = folder

		while current.path != volume.path, let attributes = try? manager.attributesOfItem(atPath: current.path) {
			cnids.append(cnid(attributes))
			current = current.deletingLastPathComponent()
		}

		return cnids
	}()

	var record = Data()
	record.append(Data(count: 4))
	record.append(uint16: 0)
	record.append(uint16: 2)
	record.append(uint16: 0)
	record.append(pascal: volumeName, size: 28)
	record.append(uint32: UInt32(volumeDate))
	record.append(Data("H+".utf8))
	record.append(uint16: 0)
	record.append(uint32: cnid(folderAttributes))
	record.append(pascal: file.lastPathComponent, size: 64)
	record.append(uint32: cnid(fileAttributes))
	record.append(uint32: UInt32(fileDate))
	record.append(Data(count: 8))
	record.append(uint16: 0xFFFF)
	record.append(uint16: 0xFFFF)
	record.append(uint32: 0)
	record.append(Data(count: 2))
	record.append(Data(count: 10))

	record.appendTag(0, Data(folder.lastPathComponent.utf8))
	record.appendTag(16, Data(uint64: UInt64(volumeDate * 65536)))
	record.appendTag(17, Data(uint64: UInt64(fileDate * 65536)))
	record.appendTag(1, folderCNIDs.reduce(into: Data()) { $0.append(uint32: $1) })
	record.appendTag(2, Data((volumeName + relativePath.replacingOccurrences(of: "/", with: ":")).utf8))
	record.appendTag(14, unicodeName(file.lastPathComponent))
	record.appendTag(15, unicodeName(volumeName))
	record.appendTag(18, Data(relativePath.utf8))
	record.appendTag(19, Data("/Volumes/\(volumeName)".utf8))
	record.append(uint16: 0xFFFF)
	record.append(uint16: 0)

	// The record's length goes after the four-byte creator.
	var length = Data()
	length.append(uint16: UInt16(record.count))
	record.replaceSubrange(4 ..< 6, with: length)

	return record
}

/// A length-prefixed UTF-16 name, as alias records store Unicode names.
func unicodeName(_ name: String) -> Data {
	let utf16 = Array(name.utf16)
	var data = Data()
	data.append(uint16: UInt16(utf16.count))
	utf16.forEach { data.append(uint16: $0) }
	return data
}

extension Data {
	init(uint64 value: UInt64) {
		self.init()
		Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
	}

	mutating func append(uint16 value: UInt16) {
		Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
	}

	mutating func append(uint32 value: UInt32) {
		Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
	}

	/// A Pascal string in a field of `size` bytes: its length, then its bytes, then zeros.
	mutating func append(pascal string: String, size: Int) {
		let bytes = Array(string.utf8.prefix(size - 1))
		append(UInt8(bytes.count))
		append(contentsOf: bytes)
		append(Data(count: size - 1 - bytes.count))
	}

	/// An alias record's tagged field, padded to an even length.
	mutating func appendTag(_ tag: UInt16, _ value: Data) {
		append(uint16: tag)
		append(uint16: UInt16(value.count))
		append(value)

		if value.count % 2 == 1 {
			append(UInt8(0))
		}
	}
}

// MARK: - Main

struct ScriptError: Error, CustomStringConvertible {
	let description: String

	init(_ description: String) {
		self.description = description
	}
}

let arguments = Array(CommandLine.arguments.dropFirst())

do {
	switch arguments.first {
		case "background" where arguments.count <= 2:
			let folder = arguments.count == 2
				? URL(fileURLWithPath: arguments[1])
				: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("dmg")
			try renderBackground(into: folder.standardizedFileURL)
		case "ds-store" where arguments.count == 4:
			try writeDSStore(volume: URL(fileURLWithPath: arguments[1]).standardizedFileURL, appName: arguments[2], backgroundPath: arguments[3])
		default:
			FileHandle.standardError.write(Data("Usage: dmg-layout.swift background [output folder] | ds-store <mounted volume> <app name> <background path>\n".utf8))
			exit(64)
	}
} catch {
	FileHandle.standardError.write(Data("dmg-layout: \(error)\n".utf8))
	exit(1)
}
