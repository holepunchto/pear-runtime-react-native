import Foundation

public final class PearBootStore {
  public static let shared = PearBootStore(
    root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("pear-runtime", isDirectory: true)
  )

  private struct State: Codable {
    var main: String?
    var tried: String?
    var attempts: Int?
  }

  // Under UIScene even a tap launch can look like a background launch before React starts.
  private static let maxAttempts = 2

  private let lock = NSLock()
  private let files = FileManager.default
  private let root: URL
  private let slots: URL
  private let incoming: URL
  private let stateFile: URL
  private var firstBoot = true
  private var trial: String?
  private var confirmationFailed = false

  init(root: URL) {
    self.root = root
    slots = root.appendingPathComponent("boot-slots")
    incoming = root.appendingPathComponent("ota")
    stateFile = root.appendingPathComponent("boot.json")
  }

  public func bundleURL(nativeVersion: String) -> URL? {
    lock.lock()
    defer {
      firstBoot = false
      lock.unlock()
    }
    confirmationFailed = false

    guard var state = try? readState() else {
      trial = nil
      return nil
    }

    if let trial, trial == state.tried, let bundle = bundle(for: trial, above: nativeVersion) {
      return bundle
    }
    trial = nil

    let previous = [nativeVersion, state.main, state.tried].compactMap { $0 }
    let attempts = max(1, state.attempts ?? 1)
    if let version = version(in: incoming),
      previous.allSatisfy({ OtaBundle.isNewer(version, than: $0) })
    {
      prune(keeping: state.main)
      do {
        state.tried = version
        state.attempts = 1
        try write(state)
        let bundle = try moveToSlot(version)
        trial = version
        return bundle
      } catch {
        prune(keeping: state.main)
      }
    } else if let version = state.tried, attempts < Self.maxAttempts,
      state.main.map({ OtaBundle.isNewer(version, than: $0) }) ?? true,
      let bundle = bundle(for: version, above: nativeVersion)
    {
      state.attempts = attempts + 1
      if firstBoot, (try? write(state)) != nil {
        trial = version
        return bundle
      }
    } else {
      prune(keeping: state.main)
    }
    return state.main.flatMap { bundle(for: $0, above: nativeVersion) }
  }

  public func confirm(_ version: String) throws {
    lock.lock()
    defer { lock.unlock() }
    guard !confirmationFailed else { throw BootError.confirmationFailed }
    guard let trial else { return }

    self.trial = nil
    confirmationFailed = true
    var state = try readState()
    guard state.tried == trial, state.main != trial, isDirectory(slots)
    else { throw BootError.confirmationFailed }
    let slot = slots.appendingPathComponent(trial)
    defer {
      if confirmationFailed { try? files.removeItem(at: slot) }
    }
    guard version == trial, self.version(in: slot) == trial else { throw BootError.confirmationFailed }
    state.main = trial
    state.attempts = nil
    try write(state)
    confirmationFailed = false
    prune(keeping: trial)
  }

  private func version(in directory: URL) -> String? {
    let manifest = directory.appendingPathComponent("package.json")
    guard isDirectory(directory), isRegularFile(manifest),
      let data = try? Data(contentsOf: manifest),
      let package = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let version = package["version"] as? String,
      isRegularFile(directory.appendingPathComponent("app.bundle"))
    else { return nil }
    return version
  }

  private func bundle(for version: String, above native: String) -> URL? {
    guard OtaBundle.isNewer(version, than: native), isDirectory(slots) else { return nil }
    let slot = slots.appendingPathComponent(version)
    return self.version(in: slot) == version ? slot.appendingPathComponent("app.bundle") : nil
  }

  private func moveToSlot(_ version: String) throws -> URL {
    try files.createDirectory(at: slots, withIntermediateDirectories: true)
    guard isDirectory(slots) else { throw BootError.invalidSnapshot }
    let temporary = slots.appendingPathComponent(".incoming")
    try files.createDirectory(at: temporary, withIntermediateDirectories: false)
    guard renamex_np(incoming.path, temporary.path, UInt32(RENAME_SWAP)) == 0,
      self.version(in: temporary) == version
    else { throw BootError.invalidSnapshot }
    for path in try files.subpathsOfDirectory(atPath: temporary.path) {
      let entry = temporary.appendingPathComponent(path)
      guard isRegularFile(entry) || isDirectory(entry) else { throw BootError.invalidSnapshot }
    }
    let slot = slots.appendingPathComponent(version)
    guard rename(temporary.path, slot.path) == 0 else { throw BootError.invalidSnapshot }
    syncDirectory(root)
    syncDirectory(slots)
    return slot.appendingPathComponent("app.bundle")
  }

  private func prune(keeping main: String?) {
    guard isDirectory(slots),
      let entries = try? files.contentsOfDirectory(at: slots, includingPropertiesForKeys: nil)
    else { return }
    for entry in entries {
      let name = entry.lastPathComponent
      if name != main && (name == ".incoming" || OtaBundle.isSemVer(name)) {
        try? files.removeItem(at: entry)
      }
    }
  }

  private func readState() throws -> State {
    do {
      let data = try Data(contentsOf: stateFile)
      let state = try JSONDecoder().decode(State.self, from: data)
      guard [state.main, state.tried].compactMap({ $0 }).allSatisfy(OtaBundle.isSemVer)
      else { throw BootError.invalidState }
      return state
    } catch CocoaError.fileReadNoSuchFile {
      return State()
    }
  }

  private func write(_ state: State) throws {
    let temporary = root.appendingPathComponent("boot.json.tmp")
    unlink(temporary.path)
    defer { unlink(temporary.path) }
    try JSONEncoder().encode(state).write(to: temporary, options: .withoutOverwriting)
    let file = try FileHandle(forWritingTo: temporary)
    defer { try? file.close() }
    if fcntl(file.fileDescriptor, F_FULLFSYNC) != 0 { try file.synchronize() }
    guard rename(temporary.path, stateFile.path) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    syncDirectory(root)
  }

  private func syncDirectory(_ url: URL) {
    let dir = open(url.path, O_RDONLY)
    if dir >= 0 {
      _ = fcntl(dir, F_FULLFSYNC) == 0 || fsync(dir) == 0
      close(dir)
    }
  }

  private func isDirectory(_ url: URL) -> Bool {
    (try? files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
  }

  private func isRegularFile(_ url: URL) -> Bool {
    (try? files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
  }
}

private enum BootError: Error {
  case confirmationFailed
  case invalidSnapshot
  case invalidState
}

// SemVer validation and ordering from keet-mobile's OtaBundle.swift.
private enum OtaBundle {
  private struct Version {
    let core: [Substring]
    let prerelease: [Substring]
  }

  static func isNewer(_ candidate: String, than current: String) -> Bool {
    guard let a = parse(candidate), let b = parse(current) else { return false }
    return compare(a, b) > 0
  }

  static func isSemVer(_ value: String) -> Bool {
    return parse(value) != nil
  }

  private static func isNumeric(_ value: Substring) -> Bool {
    return !value.isEmpty && value.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
  }

  private static func isIdentifier(_ value: Substring) -> Bool {
    return !value.isEmpty && value.utf8.allSatisfy {
      ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45
    }
  }

  private static func hasLeadingZero(_ value: Substring) -> Bool {
    return value.count > 1 && value.first == "0"
  }

  private static func parse(_ input: String) -> Version? {
    let metadata = input.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
    if metadata.count == 2 {
      guard metadata[1].split(separator: ".", omittingEmptySubsequences: false).allSatisfy(isIdentifier)
      else { return nil }
    }

    let release = metadata[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    let core = release[0].split(separator: ".", omittingEmptySubsequences: false)
    guard core.count == 3, core.allSatisfy({ isNumeric($0) && !hasLeadingZero($0) }) else { return nil }

    let prerelease = release.count == 2
      ? release[1].split(separator: ".", omittingEmptySubsequences: false)
      : []
    guard prerelease.allSatisfy({ isIdentifier($0) && !(isNumeric($0) && hasLeadingZero($0)) })
    else { return nil }

    return Version(core: core, prerelease: prerelease)
  }

  // Inputs are validated digit strings without leading zeros, so length orders them first.
  private static func compareNumeric(_ a: Substring, _ b: Substring) -> Int {
    if a.count != b.count { return a.count < b.count ? -1 : 1 }
    if a == b { return 0 }
    return a < b ? -1 : 1
  }

  private static func compare(_ a: Version, _ b: Version) -> Int {
    for i in 0..<3 {
      let result = compareNumeric(a.core[i], b.core[i])
      if result != 0 { return result }
    }

    if a.prerelease.isEmpty || b.prerelease.isEmpty {
      return min(b.prerelease.count, 1) - min(a.prerelease.count, 1)
    }

    for i in 0..<min(a.prerelease.count, b.prerelease.count) {
      let x = a.prerelease[i]
      let y = b.prerelease[i]
      if x == y { continue }
      let xNumeric = isNumeric(x)
      let yNumeric = isNumeric(y)
      if xNumeric && yNumeric { return compareNumeric(x, y) }
      if xNumeric { return -1 }
      if yNumeric { return 1 }
      return x < y ? -1 : 1
    }

    if a.prerelease.count == b.prerelease.count { return 0 }
    return a.prerelease.count < b.prerelease.count ? -1 : 1
  }
}
