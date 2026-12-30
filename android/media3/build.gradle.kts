plugins {
    id("com.android.library")
    id("maven-publish")
}

description = "An effect for Media3 that gives a film more frames per second, by rife-android"

android {
    namespace = "com.playeriv65.rife.media3"
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    publishing { singleVariant("release") { withSourcesJar() } }
}

kotlin { explicitApi() }

dependencies {
    implementation("androidx.annotation:annotation:1.9.1")
    api(rootProject)
    api("androidx.media3:media3-effect:1.11.2")
}
