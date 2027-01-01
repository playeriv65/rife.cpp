plugins {
    id("com.android.library") version "9.1.0" // it compiles Kotlin too
    id("maven-publish")
}

val header = file("../include/rife.h").readText()
allprojects {
    group = "com.playeriv65"
    version = listOf("MAJOR", "MINOR", "PATCH").joinToString(".") { Regex("#define RIFE_VERSION_$it (\\d+)").find(header)!!.groupValues[1] }
}

description = "More frames per second for films, animations and bursts, by the network RIFE on the GPU of a phone (rife.cpp)"

android {
    namespace = "com.playeriv65.rife"
    compileSdk = 36
    ndkVersion = "29.0.14206865"
    defaultConfig {
        minSdk = 24 // Android 7, on the processor; the GPU from Android 12 on, see Native
        aarMetadata { minCompileSdk = 26 } // the public functions name HardwareBuffer; else AGP asks apps for our compileSdk
        consumerProguardFiles("consumer-rules.pro")
        buildConfigField("String", "VERSION", "\"$version\"")
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64") }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        externalNativeBuild {
            cmake {
                // Release also for the debug build, which the test on a device runs: it tests what is shipped, and the processor engine takes 100 times longer unoptimised
                arguments += listOf("-DCMAKE_BUILD_TYPE=Release", "-DRIFE_ANDROID=ON", "-DRIFE_CLI=OFF", "-DANDROID_PLATFORM=android-24", "-DANDROID_WEAK_API_DEFS=ON")
                targets += "rife_jni"
            }
        }
    }
    externalNativeBuild { cmake { path = file("../CMakeLists.txt"); version = "3.22.1+" } }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    testOptions { unitTests.isReturnDefaultValues = true }
    buildFeatures { buildConfig = true }
    publishing { singleVariant("release") { withSourcesJar() } }
}

kotlin { explicitApi() }

dependencies {
    implementation("androidx.annotation:annotation:1.9.1")
    api("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.10.2")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test:runner:1.7.0")
}

// The tests of the engine behind it: -PhostLibrary=<folder of librife_jni.so built for this computer> -Pmodel=<file>
tasks.withType<Test>().configureEach {
    providers.gradleProperty("hostLibrary").orNull?.let { systemProperty("java.library.path", it) }
    providers.gradleProperty("model").orNull?.let { systemProperty("rife.model", it) }
    testLogging { events("passed", "skipped", "failed"); exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
}

// The test on a device brings the model of -Pmodel along
val modelForDevice = tasks.register<Copy>("modelForDevice") {
    providers.gradleProperty("model").orNull?.let { from(it) }
    into(layout.buildDirectory.dir("model"))
    rename { "rife.gguf" }
}
android.sourceSets["androidTest"].assets.directories += layout.buildDirectory.dir("model").get().asFile.path
tasks.matching { "AndroidTest" in it.name && ("Assets" in it.name || "Lint" in it.name || "lint" in it.name) }.configureEach { dependsOn(modelForDevice) }

// This package, and media3/ beside it
allprojects {
    val papers = rootProject.files("../LICENSE", "../NOTICE")
    tasks.withType<com.android.build.gradle.tasks.BundleAar>().configureEach { from(papers) }
    tasks.withType<com.android.build.gradle.tasks.SourceJarTask>().configureEach { from(papers) }
    plugins.withId("maven-publish") {
        extensions.configure<PublishingExtension> {
            publications.register<MavenPublication>("release") {
                artifactId = if (project == rootProject) "rife-android" else "rife-${project.name}"
                afterEvaluate { from(components["release"]) }
                pom {
                    name = artifactId
                    description = project.description
                    url = "https://github.com/playeriv65/rife.cpp"
                    licenses { license { name = "Apache-2.0"; url = "https://www.apache.org/licenses/LICENSE-2.0.txt" } }
                    developers { developer { id = "playeriv65"; url = "https://github.com/playeriv65" } }
                    scm {
                        url = "https://github.com/playeriv65/rife.cpp"
                        connection = "scm:git:https://github.com/playeriv65/rife.cpp.git"
                        developerConnection = connection
                    }
                }
            }
            repositories { maven(rootProject.layout.buildDirectory.dir("maven")) { name = "folder" } } // gradle publishAllPublicationsToFolderRepository
        }
    }
}
