import ExpoModulesCore

public final class PearOtaBootModule: Module {
  public func definition() -> ModuleDefinition {
    Name("PearOtaBoot")
    Function("confirm") { (version: String) in
      try PearBootStore.shared.confirm(version)
    }
  }
}
