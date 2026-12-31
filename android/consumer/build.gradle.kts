// What an app does to the package before it reaches a phone: R8 in full mode (the default of AGP) and one APK for each processor.
// After `gradle publishAllPublicationsToFolderRepository` in ../:  gradle -p consumer assembleRelease -Pmodel=<file>
plugins {
    id("com.android.application") version "9.1.0"
}

val header = file("../../include/rife.h").readText()
val engine = listOf("MAJOR", "MINOR", "PATCH").joinToString(".") { Regex("#define RIFE_VERSION_$it (\\d+)").find(header)!!.groupValues[1] }

android {
    namespace = "com.playeriv65.rife.consumer"
    compileSdk = 36
    defaultConfig {
        minSdk = 24
        targetSdk = 36
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = signingConfigs.getByName("debug") // signed, to be installed; it goes nowhere
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "rules.pro")
        }
    }
    splits {
        abi {
            isEnable = true
            reset()
            include("arm64-v8a", "armeabi-v7a", "x86_64")
            isUniversalApk = false
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
}

dependencies {
    implementation("com.playeriv65:rife-android:$engine")
    implementation("com.playeriv65:rife-media3:$engine")
}

val modelForApp = tasks.register<Copy>("modelForApp") {
    providers.gradleProperty("model").orNull?.let { from(it) }
    into(layout.buildDirectory.dir("model"))
    rename { "rife.gguf" }
}
android.sourceSets["main"].assets.directories += layout.buildDirectory.dir("model").get().asFile.path
tasks.matching { "Assets" in it.name || "lint" in it.name.lowercase() }.configureEach { dependsOn(modelForApp) }
