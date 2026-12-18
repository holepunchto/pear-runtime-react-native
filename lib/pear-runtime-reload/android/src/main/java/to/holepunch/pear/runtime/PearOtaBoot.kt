package to.holepunch.pear.runtime

import java.io.File
import java.io.IOException
import java.nio.channels.Channels
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.StandardOpenOption.CREATE
import java.nio.file.StandardOpenOption.TRUNCATE_EXISTING
import java.nio.file.StandardOpenOption.WRITE
import kotlin.io.path.ExperimentalPathApi
import kotlin.io.path.deleteRecursively
import org.json.JSONObject

class PearOtaBoot {
  companion object {
    private const val APP_BUNDLE = "app.bundle"
    val shared = PearOtaBoot()
  }

  private var trial: File? = null
  private var confirmationFailed = false

  @Synchronized
  fun select(root: File, nativeVersion: String, allowTrial: Boolean = true): String? {
    confirmationFailed = false
    val state = try {
      readState(root)
    } catch (_: Exception) {
      trial = null
      return null
    }

    val main = state.opt("main") as? String
    val tried = state.opt("tried") as? String
    val slots = File(root, "boot-slots")
    trial?.let { slot ->
      if (slot.parentFile == slots && slot.name == tried) {
        bundle(slots, slot.name, nativeVersion)?.let { return it }
      }
      trial = null
    }

    if (allowTrial) cleanSlots(slots, main)
    val incoming = File(root, "ota")
    val candidate = if (allowTrial) version(incoming) else null
    val previous = listOfNotNull(nativeVersion, main, tried)
    if (candidate != null && previous.all { OtaBundle.isNewer(candidate, it) }) {
      try {
        val slot = snapshot(incoming, slots, candidate)
        writeState(root, state.put("tried", candidate))
        trial = slot
        return File(slot, APP_BUNDLE).absolutePath
      } catch (_: Exception) {
        cleanSlots(slots, main)
      }
    }

    return main?.let { bundle(slots, it, nativeVersion) }
  }

  @Synchronized
  fun confirm(version: String) {
    check(!confirmationFailed) { "The OTA trial failed to confirm" }
    val slot = trial ?: return
    trial = null
    confirmationFailed = true
    check(version == slot.name) { "The running version does not match the OTA trial" }
    val root = slot.parentFile.parentFile
    val state = readState(root)
    check(state.optString("tried") == version && isDirectory(slot.parentFile) && version(slot) == version) {
      "The OTA trial changed before confirmation"
    }
    writeState(root, state.put("main", version))
    confirmationFailed = false
    cleanSlots(slot.parentFile, version)
  }

  private fun readState(root: File): JSONObject {
    val file = File(root, "boot.json")
    if (Files.notExists(file.toPath())) return JSONObject()
    val state = JSONObject(file.readText())
    for (key in listOf("main", "tried")) {
      check(!state.has(key) || (state.opt(key) as? String)?.let(OtaBundle::isSemVer) == true) {
        "Invalid OTA boot state"
      }
    }
    return state
  }

  private fun writeState(root: File, state: JSONObject) {
    val temp = File(root, ".boot.tmp").toPath()
    FileChannel.open(temp, CREATE, WRITE, TRUNCATE_EXISTING, NOFOLLOW_LINKS).use {
      Channels.newOutputStream(it).write(state.toString().toByteArray(Charsets.UTF_8))
      it.force(true)
    }
    Files.move(temp, File(root, "boot.json").toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
    syncDirectory(root)
  }

  private fun syncDirectory(dir: File) {
    try {
      FileChannel.open(dir.toPath()).use { it.force(true) }
    } catch (_: IOException) {
      // Directory sync is unavailable on some filesystems.
    }
  }

  private fun bundle(slots: File, version: String, nativeVersion: String): String? {
    if (!OtaBundle.isNewer(version, nativeVersion) || !isDirectory(slots)) return null
    val slot = File(slots, version)
    return if (version(slot) == version) File(slot, APP_BUNDLE).absolutePath else null
  }

  private fun version(dir: File): String? {
    val manifest = File(dir, "package.json")
    if (!isDirectory(dir) || !isRegularFile(File(dir, APP_BUNDLE)) || !isRegularFile(manifest)) return null
    return try {
      JSONObject(manifest.readText()).opt("version") as? String
    } catch (_: Exception) {
      null
    }
  }

  private fun snapshot(incoming: File, slots: File, version: String): File {
    Files.createDirectories(slots.toPath())
    check(isDirectory(slots)) { "Invalid OTA slot directory" }
    val temp = File(slots, ".incoming").toPath()
    val source = incoming.toPath()
    Files.walk(source).use { entries ->
      entries.forEach { entry ->
        val dest = temp.resolve(source.relativize(entry))
        if (Files.isDirectory(entry, NOFOLLOW_LINKS)) Files.createDirectory(dest)
        else {
          check(Files.isRegularFile(entry, NOFOLLOW_LINKS)) { "Unsupported OTA bundle entry" }
          Files.copy(entry, dest, NOFOLLOW_LINKS)
        }
      }
    }
    check(version(temp.toFile()) == version && version(incoming) == version) { "The incoming OTA changed" }
    val slot = File(slots, version)
    Files.move(temp, slot.toPath(), ATOMIC_MOVE)
    syncDirectory(slots)
    return slot
  }

  @OptIn(ExperimentalPathApi::class)
  private fun cleanSlots(slots: File, keep: String?) {
    if (!isDirectory(slots)) return
    slots.listFiles()?.forEach { entry ->
      if (entry.name != keep && (entry.name == ".incoming" || OtaBundle.isSemVer(entry.name))) {
        try {
          entry.toPath().deleteRecursively()
        } catch (_: Exception) {
          // Retry cleanup on a later launch.
        }
      }
    }
  }

  private fun isRegularFile(file: File) = Files.isRegularFile(file.toPath(), NOFOLLOW_LINKS)

  private fun isDirectory(file: File) = Files.isDirectory(file.toPath(), NOFOLLOW_LINKS)
}

// SemVer implementation from Keet Mobile's OtaBundle.kt.
private object OtaBundle {
  private const val IDENTIFIER = """(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"""
  private val SEMVER = Regex(
    """(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)""" +
      """(?:-($IDENTIFIER(?:\.$IDENTIFIER)*))?""" +
      """(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?"""
  )

  private class Version(val core: List<String>, val prerelease: List<String>)

  fun isNewer(candidate: String, current: String): Boolean {
    val a = parse(candidate) ?: return false
    val b = parse(current) ?: return false
    return compare(a, b) > 0
  }

  fun isSemVer(value: String): Boolean = parse(value) != null

  private fun parse(value: String): Version? {
    val match = SEMVER.matchEntire(value) ?: return null
    val prerelease = match.groupValues[4].takeIf { it.isNotEmpty() }?.split('.') ?: emptyList()
    return Version(match.groupValues.subList(1, 4), prerelease)
  }

  // Inputs are regex-validated digit strings without leading zeros, so length orders them first.
  private fun compareNumeric(a: String, b: String): Int =
    if (a.length != b.length) a.length.compareTo(b.length) else a.compareTo(b)

  private fun isNumeric(value: String) = value.all { it in '0'..'9' }

  private fun compare(a: Version, b: Version): Int {
    for (i in 0..2) {
      val result = compareNumeric(a.core[i], b.core[i])
      if (result != 0) return result
    }

    if (a.prerelease.isEmpty() || b.prerelease.isEmpty()) {
      return b.prerelease.size.coerceAtMost(1) - a.prerelease.size.coerceAtMost(1)
    }

    for (i in 0 until minOf(a.prerelease.size, b.prerelease.size)) {
      val x = a.prerelease[i]
      val y = b.prerelease[i]
      if (x == y) continue
      val xNumeric = isNumeric(x)
      val yNumeric = isNumeric(y)
      return when {
        xNumeric && yNumeric -> compareNumeric(x, y)
        xNumeric -> -1
        yNumeric -> 1
        else -> x.compareTo(y)
      }
    }

    return a.prerelease.size.compareTo(b.prerelease.size)
  }
}
