package to.holepunch.pear.runtime

import android.app.Activity
import android.content.Context
import expo.modules.core.interfaces.Package
import expo.modules.core.interfaces.ReactActivityLifecycleListener
import expo.modules.core.interfaces.ReactNativeHostHandler
import java.lang.ref.WeakReference

class PearRuntimePackage : Package {
  companion object {
    @Volatile
    var bundleFileProvider: (() -> String?)? = null

    @Volatile
    private var activity = WeakReference<Activity>(null)

    val hasUi: Boolean
      get() = activity.get()?.isDestroyed == false
  }

  override fun createReactActivityLifecycleListeners(activityContext: Context): List<ReactActivityLifecycleListener> {
    activity = WeakReference(activityContext as? Activity)
    return listOf(object : ReactActivityLifecycleListener {
      override fun onResume(host: Activity) {
        activity = WeakReference(host)
      }

      override fun onPause(host: Activity) {
        if (activity.get() === host) activity.clear()
      }
    })
  }

  override fun createReactNativeHostHandlers(context: Context): List<ReactNativeHostHandler> {
    if (bundleFileProvider == null) return emptyList()
    return listOf(PearRuntimeHostHandler())
  }
}

internal class PearRuntimeHostHandler : ReactNativeHostHandler {
  override fun getJSBundleFile(useDeveloperSupport: Boolean): String? {
    if (useDeveloperSupport) return null
    val provider = PearRuntimePackage.bundleFileProvider ?: return null
    return provider() ?: "assets://index.android.bundle"
  }

  override fun onReactInstanceException(useDeveloperSupport: Boolean, exception: Exception) {
    if (!useDeveloperSupport) throw exception
  }
}
