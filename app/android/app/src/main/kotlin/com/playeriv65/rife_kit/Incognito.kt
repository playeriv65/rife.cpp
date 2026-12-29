package com.playeriv65.rife_kit

import androidx.webkit.Profile
import androidx.webkit.ProfileStore
import androidx.webkit.WebStorageCompat
import androidx.webkit.WebViewFeature

/** The profile of incognito tabs: cookies, storage and cache of their own, which go with the last tab. */
object Incognito {
  const val NAME = "incognito"
  private var used = false // by this process: then it can only be emptied

  val possible get() = WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)

  /** Of a process that was ended before its last tab was closed. */
  fun begin() {
    if (possible && !used) ProfileStore.getInstance().run { if (NAME in allProfileNames) deleteProfile(NAME) }
  }

  fun profile(): Profile {
    used = true
    return ProfileStore.getInstance().getOrCreateProfile(NAME)
  }

  fun forget() {
    if (!used) return
    val profile = profile()
    if (WebViewFeature.isFeatureSupported(WebViewFeature.DELETE_BROWSING_DATA)) {
      WebStorageCompat.deleteBrowsingData(profile.webStorage) {}
    } else {
      profile.cookieManager.removeAllCookies(null)
      profile.webStorage.deleteAllData()
    }
  }
}
