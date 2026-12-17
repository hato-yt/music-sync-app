plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.music_sync_player"
    // The resolved plugin AARs (permission_handler_android, receive_sharing_intent)
    // require API 37; the SDK ships it as the minor platform release android-37.1.
    compileSdk = 37
    compileSdkMinor = 1
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.music_sync_player"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            // AGP 9 turns R8 shrinking/obfuscation ON by default for release
            // builds. youtubedl-android ships no consumer keep rules, and R8's
            // optimization breaks commons-compress's ExtraFieldUtils.<clinit>
            // ("class AsiExtraField is not a concrete class" ->
            // ExceptionInInitializerError -> app crash on first engine init:
            // search / yt-dlp update / on-device download). Keep this app
            // unshrunk: the DEX size win is negligible at ~64MB APKs.
            isMinifyEnabled = false
            isShrinkResources = false
            // Keep rules are inert while minification is off, but protect the
            // reflective engine libs if shrinking is ever re-enabled.
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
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

dependencies {
    // On-device yt-dlp engine (same library that ytdlp_flutter wraps).
    // Used by MainActivity only for `ytsearch` (search without an API key).
    implementation("io.github.junkfood02.youtubedl-android:library:0.18.1")
}
