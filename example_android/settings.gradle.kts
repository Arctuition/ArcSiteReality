pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "ArcSiteRealityDemo"
include(":app")
include(":arcsite_reality")
project(":arcsite_reality").projectDir = file("../android")
