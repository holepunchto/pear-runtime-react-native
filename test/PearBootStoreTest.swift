import Foundation

private let files = FileManager.default
private let native = "1.0.0"

private func rejects(_ operation: () throws -> Void) {
  do {
    try operation()
    fatalError("Expected confirmation to fail")
  } catch {}
}

@main
struct PearBootStoreTest {
  static func main() throws {
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let incoming = root.appendingPathComponent("ota")
    let slots = root.appendingPathComponent("boot-slots")
    let state = root.appendingPathComponent("boot.json")
    func install(_ version: String) throws {
      try? files.removeItem(at: incoming)
      try files.createDirectory(at: incoming.appendingPathComponent("assets"), withIntermediateDirectories: true)
      try JSONEncoder().encode(["version": version]).write(to: incoming.appendingPathComponent("package.json"))
      try Data(version.utf8).write(to: incoming.appendingPathComponent("app.bundle"))
      try Data(version.utf8).write(to: incoming.appendingPathComponent("assets/photo.jpg"))
    }
    func contents(_ url: URL?) -> String? {
      guard let url else { return nil }
      return try? String(contentsOf: url, encoding: .utf8)
    }
    var store = PearBootStore(root: root)
    func selected(_ allowTrial: Bool = true) -> String? {
      contents(store.bundleURL(nativeVersion: native, allowTrial: allowTrial))
    }
    precondition(selected() == nil)
    try store.confirm(native)
    for invalid in ["", "../escape", "1.02.3", "2.0.0-", "2.0.0+", "2.0.0-01", "1.0.0+new"] {
      try install(invalid)
      precondition(selected() == nil)
    }
    try install("1.1.0")
    precondition(selected(false) == nil)
    precondition(!files.fileExists(atPath: state.path))
    precondition(selected() == "1.1.0")
    precondition(selected() == "1.1.0")
    let background = PearBootStore(root: root)
    precondition(background.bundleURL(nativeVersion: native, allowTrial: false) == nil)
    precondition(contents(slots.appendingPathComponent("1.1.0/app.bundle")) == "1.1.0")

    store = PearBootStore(root: root)
    precondition(selected() == nil)
    try install("1.1.0+rebuild")
    precondition(selected() == nil)
    try install("1.2.0")
    precondition(selected() == "1.2.0")
    try store.confirm("1.2.0")
    try store.confirm("1.2.0")
    try install("1.10.0-rc.1")
    precondition(contents(slots.appendingPathComponent("1.2.0/assets/photo.jpg")) == "1.2.0")
    precondition(selected(false) == "1.2.0")
    precondition(selected() == "1.10.0-rc.1")
    store = PearBootStore(root: root)
    precondition(selected() == "1.2.0")
    precondition(!files.fileExists(atPath: slots.appendingPathComponent("1.10.0-rc.1").path))

    try install("1.10.0-rc.2")
    precondition(selected() == "1.10.0-rc.2")
    rejects { try store.confirm("1.2.0") }
    rejects { try store.confirm("1.10.0-rc.2") }
    precondition(selected() == "1.2.0")

    try install("1.10.0-rc.3")
    let blocked = root.appendingPathComponent("boot.json.tmp")
    try files.createDirectory(at: blocked, withIntermediateDirectories: false)
    precondition(selected() == "1.2.0")
    try files.removeItem(at: blocked)
    precondition(selected() == "1.10.0-rc.3")
    try files.createDirectory(at: blocked, withIntermediateDirectories: false)
    rejects { try store.confirm("1.10.0-rc.3") }
    try files.removeItem(at: blocked)
    precondition(selected() == "1.2.0")

    try install("1.10.0")
    precondition(selected() == "1.10.0")
    try store.confirm("1.10.0")
    store = PearBootStore(root: root)
    precondition(selected() == "1.10.0")
    precondition(store.bundleURL(nativeVersion: "2.0.0") == nil)
    let slotNames = try files.contentsOfDirectory(atPath: slots.path)
    precondition(slotNames == ["1.10.0"])

    try install("2.0.1")
    let bundle = incoming.appendingPathComponent("app.bundle")
    try files.removeItem(at: bundle)
    try files.createSymbolicLink(at: bundle, withDestinationURL: slots.appendingPathComponent("1.10.0/app.bundle"))
    precondition(selected() == "1.10.0")
    try install("2.0.1")
    try files.createSymbolicLink(at: incoming.appendingPathComponent("assets/link"), withDestinationURL: state)
    precondition(selected() == "1.10.0")
    try install("2.0.1")
    let orphan = slots.appendingPathComponent(".incoming")
    try files.createDirectory(at: orphan, withIntermediateDirectories: false)
    precondition(selected() == "2.0.1")
    precondition(!files.fileExists(atPath: orphan.path))

    try Data(#"{"main":"../outside","tried":"2.0.1"}"#.utf8).write(to: state)
    precondition(selected() == nil)
    precondition(files.fileExists(atPath: slots.appendingPathComponent("1.10.0/app.bundle").path))
  }
}
