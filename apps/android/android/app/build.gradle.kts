import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasKeyProperties = keystorePropertiesFile.exists()
if (hasKeyProperties) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}
val envStoreFile = System.getenv("SONARA_KEYSTORE_PATH")
val envStorePassword = System.getenv("SONARA_KEYSTORE_PASSWORD")
val envKeyAlias = System.getenv("SONARA_KEY_ALIAS")
val envKeyPassword = System.getenv("SONARA_KEY_PASSWORD")
val hasReleaseSigning =
    (hasKeyProperties &&
        !keystoreProperties.getProperty("storeFile").isNullOrBlank() &&
        !keystoreProperties.getProperty("storePassword").isNullOrBlank() &&
        !keystoreProperties.getProperty("keyAlias").isNullOrBlank() &&
        !keystoreProperties.getProperty("keyPassword").isNullOrBlank()) ||
        (!envStoreFile.isNullOrBlank() &&
            !envStorePassword.isNullOrBlank() &&
            !envKeyAlias.isNullOrBlank() &&
            !envKeyPassword.isNullOrBlank())

android {
    namespace = "com.sw1m813.sonara"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Flutter passes a single target when running on an x64 emulator.
    val emulatorX64 = project.findProperty("target-platform") == "android-x64"
    defaultConfig {
        applicationId = "com.sw1m813.sonara"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters += if (emulatorX64) "x86_64" else "arm64-v8a"
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                val filePath =
                    keystoreProperties.getProperty("storeFile")?.takeIf { it.isNotBlank() }
                        ?: envStoreFile!!
                storeFile = rootProject.file(filePath)
                storePassword =
                    keystoreProperties.getProperty("storePassword")?.takeIf { it.isNotBlank() }
                        ?: envStorePassword!!
                keyAlias =
                    keystoreProperties.getProperty("keyAlias")?.takeIf { it.isNotBlank() }
                        ?: envKeyAlias!!
                keyPassword =
                    keystoreProperties.getProperty("keyPassword")?.takeIf { it.isNotBlank() }
                        ?: envKeyPassword!!
            }
        }
    }

    buildTypes {
        release {
            // Uses release keystore from android/key.properties or SONARA_* env vars when present;
            // otherwise falls back to debug signing so existing v1.2.0 installs upgrade seamlessly.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    packaging {
        jniLibs {
            // Keep libmpv and Flutter on the same ABI.
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86/**")
            excludes += if (emulatorX64) "lib/arm64-v8a/**" else "lib/x86_64/**"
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
