plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// `flutter build apk` packs what tool/build_android.sh has put into build/android: the native part, which is not built by Gradle
val made = file("../../build/android")

android {
    namespace = "com.playeriv65.rife_kit"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "29.0.14206865" // the one that the native part is built with; Gradle only strips with it

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.playeriv65.rife_kit"
        minSdk = 31
        targetSdk = flutter.targetSdkVersion // what Google Play asks for, https://developer.android.com/google/play/requirements/target-sdk
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk { abiFilters += "arm64-v8a" }
    }

    sourceSets["main"].jniLibs.srcDir(made.resolve("lib"))
    sourceSets["main"].assets.srcDir(made.resolve("assets"))
    androidResources { noCompress += "gguf" }
    packaging { jniLibs { useLegacyPackaging = true } }

    testOptions { unitTests.isReturnDefaultValues = true }

    buildTypes {
        release {
            // For our own tests. A release is signed with a key that is not in this repository
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.webkit:webkit:1.18.0")
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
