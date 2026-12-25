import java.util.Properties
import java.io.FileInputStream

val keystoreProperties = Properties().apply {
    val keystorePropertiesFile = rootProject.file("key.properties")
    if (keystorePropertiesFile.exists()) {
        load(FileInputStream(keystorePropertiesFile))
    }
}

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val targetPlatforms = (project.findProperty("target-platform") as? String)
    ?.split(',')
    ?.filter { it.isNotBlank() }
    ?: listOf("android-arm64")

val abiByTargetPlatform = mapOf(
    "android-arm" to "armeabi-v7a",
    "android-arm64" to "arm64-v8a",
    "android-x64" to "x86_64",
)

android {
    namespace = "com.spookysrv.hktransports"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    flavorDimensions += "distribution"
    productFlavors {
        create("full") {
            dimension = "distribution"
        }
        create("foss") {
            dimension = "distribution"
        }
        create("gplay") {
            dimension = "distribution"
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.spookysrv.hktransports"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Android 9 (API 28). Flutter's own floor is 24, but the app is not
        // offered below 9, so the build declares the release it supports rather
        // than carrying code paths for systems nobody runs it on.
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        resConfigs("en", "zh-rTW", "zh-rHK")

        ndk {
            abiFilters.clear()
            targetPlatforms
                .mapNotNull { abiByTargetPlatform[it] }
                .forEach { abiFilters.add(it) }
            debugSymbolLevel = "NONE"
        }
    }

    signingConfigs {
        create("release") {
            // The app's existing signing key, which is the `rotation` entry of the
            // release keystore. This signature is the classical v3.0 block that
            // Android 16 and lower verify; the v3.2 hybrid block is applied after
            // the build by buildRelease.sh, because the Android Gradle Plugin has
            // no setting for it. See docs/apk_signing.md.
            keyAlias = keystoreProperties["keyAlias"] as String
            keyPassword = keystoreProperties["keyPassword"] as String
            storeFile = file(keystoreProperties["storeFile"] as String)
            storePassword = keystoreProperties["storePassword"] as String
            enableV1Signing = false
            enableV2Signing = true
            enableV3Signing = true
            enableV4Signing = false
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            // signingConfig = signingConfigs.getByName("debug")
            signingConfig = signingConfigs.getByName("release")

            isMinifyEnabled = true
            isShrinkResources = true
            
            // Use the setProguardFiles function with getDefaultProguardFile
            setProguardFiles(listOf(getDefaultProguardFile("proguard-android-optimize.txt")))
        }
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-DEBUG"
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true   // deflate the .so payload
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
    }
}

flutter {
    source = "../.."
}
