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
        versionCode = (providers.gradleProperty("versionCode").orNull ?: "1").toInt()
        versionName = providers.gradleProperty("versionName").orNull ?: "0.1"
        // Phones only; x86_64 would double the Rust .so payload for emulator use alone.
        ndk { abiFilters += listOf("arm64-v8a") }
    }
    signingConfigs {
        // ponytail: committed key with a public password, so release APKs stay upgradable; swap for a keystore from CI secrets before distributing outside the team.
        create("dev") {
            storeFile = file("dev.keystore")
            storePassword = "pocketdesk"
            keyAlias = "pocketdesk"
            keyPassword = "pocketdesk"
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("dev")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        // Same key as release, so a release APK installs over a debug one without uninstalling (which would drop the pairing).
        debug { signingConfig = signingConfigs.getByName("dev") }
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
    // Play Services scans in its own UI, so the app needs no CAMERA permission and no
    // camera preview of its own; the scanner module is downloaded on demand, not bundled.
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    if (providers.gradleProperty("useLocalCore").get().toBoolean()) {
        implementation(project(":core-ffi"))
    } else {
        // The Release AAR has no POM, so its dependencies are declared here; keep them equal to core-ffi/build.gradle.kts.
        implementation("dev.pocketdesk:core-ffi:${providers.gradleProperty("coreFfiVersion").get()}@aar")
        implementation("net.java.dev.jna:jna:5.17.0@aar")
        implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    }
}
