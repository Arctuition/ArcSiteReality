// The app that uses the plugin sets the versions: AGP 8.10 and Kotlin 2.1.21 in example_android.
plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
}

group = "com.arcsite.reality"
version = "1.0"

android {
    namespace = "com.arcsite.reality"
    compileSdk = 36

    defaultConfig { minSdk = 29 }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    kotlinOptions { jvmTarget = "11" }
}

// The Flutter side; example_android has no Flutter and turns it off.
if (findProperty("arcsite.reality.flutter") == "false") {
    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach { exclude("**/ArcSiteRealityPlugin.kt") }
}

dependencies {
    implementation("com.google.ar:core:1.58.0")
    // 1.75.1 is the newest Filament that builds with compileSdk 36 and Kotlin 2.1.
    implementation("com.google.android.filament:filament-android:1.75.1")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303") // Android's own is only a stub in unit tests.
}
