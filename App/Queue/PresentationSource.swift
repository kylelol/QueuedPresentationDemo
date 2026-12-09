import Foundation

struct PresentationSource: Equatable, Sendable {
	let fileID: String
	let line: UInt

	init(fileID: String = #fileID, line: UInt = #line) {
		self.fileID = fileID
		self.line = line
	}

	var description: String {
		let filename = fileID.split(separator: "/").last.map(String.init) ?? fileID
		return "\(filename):\(line)"
	}
}
