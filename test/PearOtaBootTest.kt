package to.holepunch.pear.runtime

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PearOtaBootTest {
  @get:Rule val temp = TemporaryFolder()

  private val root get() = temp.root
  private val boot = PearOtaBoot()

  private fun stage(version: String) {
    val dir = File(root, "ota")
    dir.mkdirs()
    File(dir, "package.json").writeText("""{"version":"$version"}""")
    File(dir, "app.bundle").writeText(version)
    File(dir, "images").mkdir()
    File(dir, "images/logo.png").writeText(version)
  }

  private fun select(store: PearOtaBoot = boot, native: String = "1.0.0"): File? =
    store.select(root, native)?.let(::File)

  @Test
  fun interruptedTrialFallsBackAndOnlyANewerVersionCanRetry() {
    assertNull(select())
    stage("2.0.0")
    assertEquals("2.0.0", select()?.readText())
    assertEquals("2.0.0", select()?.readText())
    val restarted = PearOtaBoot()
    assertNull(select(restarted))
    stage("2.0.0+repacked")
    assertNull(select(restarted))
    stage("2.0.1")
    assertEquals("2.0.1", select(restarted)?.readText())
    restarted.confirm("2.0.1")
    assertEquals("2.0.1", select(PearOtaBoot())?.readText())
    assertNull(select(PearOtaBoot(), native = "2.0.1"))
  }

  @Test
  fun movesAssetsAndLeavesAnEmptyUpdateDirectory() {
    stage("2.0.0")
    val link = Files.createLink(File(root, "original").toPath(), File(root, "ota/images/logo.png").toPath())
    val slot = select()!!.parentFile
    assertTrue(Files.isSameFile(link, File(slot, "images/logo.png").toPath()))
    assertEquals(0, File(root, "ota").list()!!.size)
  }

  @Test
  fun rejectedAssetsCannotDisplaceMainOrRetryOnRestart() {
    stage("1.1.0")
    val previous = select()!!
    boot.confirm("1.1.0")
    stage("2.0.0")
    Files.createSymbolicLink(File(root, "ota/images/link").toPath(), previous.toPath())
    assertEquals(previous, select())
    stage("2.0.0")
    assertEquals(previous, select(PearOtaBoot()))
    stage("2.0.1")
    assertEquals("2.0.1", select(PearOtaBoot())?.readText())
  }

  @Test
  fun failedReplacementPreservesConfirmedBundleAndItsAssets() {
    stage("1.1.0")
    val previous = select()!!
    boot.confirm("1.1.0")
    stage("2.0.0-rc.1")
    val trial = select()!!
    assertEquals("2.0.0-rc.1", trial.readText())
    assertEquals("1.1.0", File(previous.parentFile, "images/logo.png").readText())
    val restarted = PearOtaBoot()
    assertEquals(previous, select(restarted))
    assertFalse(trial.exists())
    stage("2.0.0")
    assertEquals("2.0.0", select(restarted)?.readText())
    restarted.confirm("2.0.0")
    assertFalse(previous.exists())
  }

  @Test
  fun mismatchAndFailedCommitCannotStartWorkerOrRetrySameTrial() {
    stage("2.0.0")
    assertEquals("2.0.0", select()?.readText())
    assertThrows(IllegalStateException::class.java) { boot.confirm("1.0.0") }
    assertThrows(IllegalStateException::class.java) { boot.confirm("2.0.0") }
    assertNull(select())

    stage("2.1.0")
    assertEquals("2.1.0", select()?.readText())
    File(root, ".boot.tmp").mkdir()
    assertThrows(java.io.IOException::class.java) { boot.confirm("2.1.0") }
    assertNull(select())
    boot.confirm("1.0.0")
  }

  @Test
  fun headlessSelectionCannotSpendOrConfirmANewTrial() {
    stage("2.0.0")
    assertNull(boot.select(root, "1.0.0", allowTrial = false))
    boot.confirm("2.0.0")
    assertFalse(File(root, "boot.json").exists())
    val active = select()!!
    assertNull(PearOtaBoot().select(root, "1.0.0", allowTrial = false))
    assertEquals("2.0.0", active.readText())
    boot.confirm("2.0.0")
  }

  @Test
  fun incompleteOrInvalidIncomingCannotDisplaceMain() {
    stage("2.0.0")
    val previous = select()
    boot.confirm("2.0.0")
    stage("../../escape")
    assertEquals(previous, select())
    stage("3.0.0")
    File(root, "ota/app.bundle").delete()
    assertEquals(previous, select())
    stage("3.0.0")
    File(root, ".boot.tmp").mkdir()
    assertEquals(previous, select())
  }

  @Test
  fun damagedTrialCannotReplaceMainAndCorruptStateCannotDeleteIt() {
    stage("2.0.0")
    val main = select()!!
    boot.confirm("2.0.0")
    stage("3.0.0")
    select()!!.delete()
    assertThrows(IllegalStateException::class.java) { boot.confirm("3.0.0") }
    assertEquals(main, select())
    File(root, "boot.json").writeText("""{"main":"../invalid"}""")
    assertNull(select())
    assertEquals("2.0.0", main.readText())
  }
}
