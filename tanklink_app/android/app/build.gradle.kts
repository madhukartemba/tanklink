import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release builds are signed with the upload key in android/key.properties
// (gitignored; see key.properties.example). Android only installs an update
// signed with the same key as the installed app, so keep that keystore and
// its passwords backed up. On a machine without the key, a test build can
// use the debug key: flutter build apk --android-project-arg=allowDebugSigning=true
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
val allowDebugSigning = (project.findProperty("allowDebugSigning") as String?) == "true"

// The demo app (flutter build apk -t lib/main_demo.dart: pretend pumps, for
// testing without hardware) installs next to TankLink as its own app, and
// leaves the pump's NFC tag and links to the real one.
val demoApp = (project.findProperty("target") as String?)?.endsWith("main_demo.dart") == true

android {
    namespace = "com.tanklink.tanklink"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Never change: Android treats a new ID as a different app.
        applicationId = "com.tanklink.tanklink"
        if (demoApp) {
            applicationIdSuffix = ".demo"
        }
        manifestPlaceholders["appLabel"] = if (demoApp) "TankLink Demo" else "TankLink"
        manifestPlaceholders["linkHost"] =
            if (demoApp) "demo.tanklink.invalid" else "tanklink.madhukartemba.in"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // From `version: X.Y.Z+N` in pubspec.yaml. N must grow every release.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        // Same key as releases when it is here, so a debug build installs
        // over the released app and keeps its saved pumps.
        debug {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
        release {
            signingConfig = when {
                keystorePropertiesFile.exists() -> signingConfigs.getByName("release")
                allowDebugSigning -> signingConfigs.getByName("debug")
                else -> throw GradleException(
                    "Missing android/key.properties. Create the upload key " +
                        "(see android/key.properties.example), or pass " +
                        "-PallowDebugSigning=true for a test build."
                )
            }
            isMinifyEnabled = true
            isShrinkResources = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
