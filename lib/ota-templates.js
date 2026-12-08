'use strict'

const VERSION = 5
const EDIT = '// !!! REMOVE THIS AND ONLY THIS COMMENT IF YOU EDIT !!!'
const TAG = `pear-runtime-react-native OTA v${VERSION}`
const END = `// ${TAG} end`
const BUNDLE_PATH_ARG = 'jsBundleFilePath = pearOtaBundle(applicationContext)'

// The edit comment is optional so a block keeps being recognised once it is removed, which is how a
// project says the code is now its own
const BLOCK =
  /(\/\/ !!![^\n]*\n\s*)?\/\/[^\n]*pear-runtime-react-native OTA v(\d+)[\s\S]*?pear-runtime-react-native OTA v\d+ end/

const SWIFT_BUNDLE_URL = /override\s+func\s+bundleURL\s*\(\s*\)\s*->\s*URL\s*\?\s*\{/
const KOTLIN_REACT_HOST = /ExpoReactHostFactory\s*\.\s*getDefaultReactHost\s*\(/

function swiftBundleURL(bundleRoot) {
  return `${EDIT}
  // ${TAG}
  override func bundleURL() -> URL? {
#if DEBUG
    return RCTBundleURLProvider.sharedSettings().jsBundleURL(forBundleRoot: "${bundleRoot}")
#else
    let native = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    return PearBootStore.shared.bundleURL(
      nativeVersion: native ?? "",
      allowTrial: UIApplication.shared.applicationState != .background
    ) ?? Bundle.main.url(forResource: "main", withExtension: "jsbundle")
#endif
  }
  ${END}`
}

function kotlinHelpers() {
  return `${EDIT}
// ${TAG}
private fun pearOtaBundle(context: android.content.Context): String? {
  if (BuildConfig.DEBUG) return null
  to.holepunch.pear.runtime.PearRuntimePackage.bundleFileProvider = {
    val native = try {
      context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty()
    } catch (_: android.content.pm.PackageManager.NameNotFoundException) {
      ""
    }
    to.holepunch.pear.runtime.PearOtaBoot.shared.select(
      java.io.File(context.filesDir, "pear-runtime"), native,
      to.holepunch.pear.runtime.PearRuntimePackage.hasUi
    )
  }
  return null
}
${END}`
}

function findEnd(contents, from, open, close) {
  const start = contents.indexOf(open, from)
  if (start === -1) return -1
  let depth = 0
  for (let i = start; i < contents.length; i++) {
    if (contents[i] === open) depth++
    else if (contents[i] === close && --depth === 0) return i
  }
  return -1
}

function replaceFunction(contents, head, replacement) {
  const start = contents.search(head)
  if (start === -1) return null
  const end = findEnd(contents, start, '{', '}')
  if (end === -1) return null
  return contents.slice(0, start) + replacement.trimStart() + contents.slice(end + 1)
}

function patchAppDelegate(contents, bundleRoot, file = 'AppDelegate.swift') {
  const generated = swiftBundleURL(bundleRoot)
  const relinked = relink(contents, generated.trim(), file)
  if (relinked === contents) return null
  const updated = relinked ?? replaceFunction(contents, SWIFT_BUNDLE_URL, generated)
  if (updated === null) {
    throw new Error(`[pear-runtime-react-native] cannot patch ${file}: no bundleURL() found`)
  }
  if (/^(?:internal )?import PearOtaBoot$/m.test(updated)) return updated
  const access = /^internal import Expo$/m.test(updated) ? 'internal ' : ''
  return access + 'import PearOtaBoot\n' + updated
}

function patchMainApplication(contents, file = 'MainApplication.kt') {
  const generated = kotlinHelpers().trim()
  const relinked = relink(contents, generated, file)
  if (relinked !== null) return relinked === contents ? null : relinked
  const updated = injectBundlePathArg(contents)
  if (updated === null) {
    throw new Error(
      `[pear-runtime-react-native] no ExpoReactHostFactory.getDefaultReactHost() in ${file}, which Expo SDK 55 and newer generate`
    )
  }

  return updated.replace(/\s+$/, '') + '\n\n' + kotlinHelpers() + '\n'
}

function relink(contents, generated, file) {
  const linked = contents.match(BLOCK)
  if (linked === null) {
    if (!contents.includes('pear-runtime-react-native OTA v')) return null
    warn(file, 'was linked by a release this one cannot replace')
    return contents
  }
  if (Number(linked[2]) === VERSION) return contents
  if (linked[1] === undefined) {
    warn(file, 'has OTA code that was edited')
    return contents
  }
  return (
    contents.slice(0, linked.index) + generated + contents.slice(linked.index + linked[0].length)
  )
}

function warn(file, what) {
  console.warn(
    `[pear-runtime-react-native] ${file} ${what}, so v${VERSION} was not linked. Run \`npx expo prebuild --clean\` to take it.`
  )
}

function injectBundlePathArg(contents) {
  const match = contents.match(KOTLIN_REACT_HOST)
  if (!match) return null
  const open = match.index + match[0].length - 1
  const close = findEnd(contents, open, '(', ')')
  if (close === -1) return null

  const lines = contents.slice(open + 1, close).split('\n')
  let last = lines.length - 1
  while (last > 0 && /^\s*(\/\/.*)?$/.test(lines[last])) last--
  lines[last] = lines[last].replace(/\s*,?\s*$/, '') + ','
  lines.splice(last + 1, 0, lines[last].match(/^\s*/)[0] + BUNDLE_PATH_ARG)

  return contents.slice(0, open + 1) + lines.join('\n') + contents.slice(close)
}

module.exports = { patchAppDelegate, patchMainApplication }
