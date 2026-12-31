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
    let blocked = root.appendingPathComponent("boot.json.tmp")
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
    func selected() -> String? {
      contents(store.bundleURL(nativeVersion: native))
    }
    func attempts() -> Int? {
      guard let data = try? Data(contentsOf: state),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { return nil }
      return json["attempts"] as? Int
    }
    precondition(selected() == nil)
    try store.confirm(native)
    for invalid in ["", "../escape", "1.02.3", "2.0.0-", "2.0.0+", "2.0.0-01", "1.0.0+new"] {
      try install(invalid)
      precondition(selected() == nil)
    }
    try install("1.1.0")
    let asset = incoming.appendingPathComponent("assets/photo.jpg")
    let original = try files.attributesOfItem(atPath: asset.path)[.systemFileNumber] as? NSNumber
    precondition(selected() == "1.1.0")
    let moved = slots.appendingPathComponent("1.1.0/assets/photo.jpg")
    let current = try files.attributesOfItem(atPath: moved.path)[.systemFileNumber] as? NSNumber
    precondition(original != nil && original == current)
    let pending = try files.contentsOfDirectory(atPath: incoming.path)
    precondition(pending.isEmpty)
    precondition(selected() == "1.1.0")
    precondition(attempts() == 1)
    try files.removeItem(at: incoming)
    store = PearBootStore(root: root)
    precondition(selected() == "1.1.0")
    precondition(attempts() == 2)
    store = PearBootStore(root: root)
    precondition(selected() == nil)
    try install("1.1.0+rebuild")
    precondition(selected() == nil)
    try install("1.2.0")
    precondition(selected() == "1.2.0")
    precondition(attempts() == 1)
    try Data(#"{"tried":"1.2.0"}"#.utf8).write(to: state)
    store = PearBootStore(root: root)
    precondition(selected() == "1.2.0")
    precondition(attempts() == 2)
    try store.confirm("1.2.0")
    try store.confirm("1.2.0")
    precondition(attempts() == nil)
    store = PearBootStore(root: root)
    precondition(selected() == "1.2.0")
    try install("1.10.0-rc.1")
    precondition(contents(slots.appendingPathComponent("1.2.0/assets/photo.jpg")) == "1.2.0")
    precondition(selected() == "1.10.0-rc.1")
    try files.createDirectory(at: blocked, withIntermediateDirectories: false)
    store = PearBootStore(root: root)
    precondition(selected() == "1.2.0")
    try files.removeItem(at: blocked)
    precondition(selected() == "1.2.0")
    precondition(attempts() == 1)
    store = PearBootStore(root: root)
    precondition(selected() == "1.10.0-rc.1")
    store = PearBootStore(root: root)
    precondition(selected() == "1.2.0")
    precondition(!files.fileExists(atPath: slots.appendingPathComponent("1.10.0-rc.1").path))

    try install("1.10.0-rc.2")
    precondition(selected() == "1.10.0-rc.2")
    rejects { try store.confirm("1.2.0") }
    rejects { try store.confirm("1.10.0-rc.2") }
    store = PearBootStore(root: root)
    precondition(selected() == "1.2.0")

    try install("1.10.0-rc.3")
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
    store = PearBootStore(root: root)
    precondition(selected() == "1.10.0")
    try install("2.0.2")
    let orphan = slots.appendingPathComponent(".incoming")
    try files.createDirectory(at: orphan, withIntermediateDirectories: false)
    precondition(selected() == "2.0.2")
    precondition(!files.fileExists(atPath: orphan.path))

    try Data(#"{"main":"../outside","tried":"2.0.1"}"#.utf8).write(to: state)
    precondition(selected() == nil)
    precondition(files.fileExists(atPath: slots.appendingPathComponent("1.10.0/app.bundle").path))
  }
}
