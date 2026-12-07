plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "dev.pocketdesk"
    compileSdk = 36
    defaultConfig {
        applicationId = "dev.pocketdesk.app"
        minSdk = 31
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.09.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    if (providers.gradleProperty("useLocalCore").get().toBoolean()) {
        implementation(project(":core-ffi"))
    } else {
        // The Release AAR has no POM, so its dependencies are declared here; keep them equal to core-ffi/build.gradle.kts.
        implementation("dev.pocketdesk:core-ffi:${providers.gradleProperty("coreFfiVersion").get()}@aar")
        implementation("net.java.dev.jna:jna:5.17.0@aar")
        implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    }
}
