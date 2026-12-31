package to.holepunch.pear.runtime

import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition

class PearOtaBootModule : Module() {
  override fun definition() = ModuleDefinition {
    Name("PearOtaBoot")
    Function("confirm") { version: String -> PearOtaBoot.shared.confirm(version) }
  }
}
