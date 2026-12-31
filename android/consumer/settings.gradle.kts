// An app of somebody else's, as far as the package is concerned: it takes the AARs that the build of ../ has put into its folder repository, with what their
// descriptions name. A build of its own, so that nothing of the library's build reaches it
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositories {
        maven(file("../build/maven"))
        google()
        mavenCentral()
    }
}
rootProject.name = "consumer"
