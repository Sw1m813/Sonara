import com.android.build.api.artifact.SingleArtifact
import com.android.apksig.ApkVerifier
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.Certificate
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// GitHub v1.7.3. Require exactly this signer on every installable update.
object SonaraRelease {
    const val fingerprint = "05cedb85d707ccb1253ce1c7a61011e4119f5ea60a9850eb69765893f930625b"

    fun matches(certificate: Certificate?): Boolean {
        if (certificate == null) return false
        val digest = MessageDigest.getInstance("SHA-256").digest(certificate.encoded)
        return digest.joinToString("") { "%02x".format(it) } == fingerprint
    }
}

// CI builds an explicitly unsigned artifact for offline signing. Never mix
// environment credentials with individual fields from a local keystore.
val unsignedRelease = providers.environmentVariable("SONARA_UNSIGNED_RELEASE").orNull == "true"
val signing = Properties()
if (!unsignedRelease) {
    val env = mapOf(
        "storeFile" to System.getenv("SONARA_KEYSTORE_PATH"),
        "storePassword" to System.getenv("SONARA_KEYSTORE_PASSWORD"),
        "keyAlias" to System.getenv("SONARA_KEY_ALIAS"),
        "keyPassword" to System.getenv("SONARA_KEY_PASSWORD"),
    )
    val localFile = rootProject.file("key.properties")
    if (env.values.any { !it.isNullOrBlank() }) {
        env.forEach { (name, value) -> if (value != null) signing.setProperty(name, value) }
    } else if (localFile.isFile) {
        localFile.inputStream().use { signing.load(it) }
    }
}
val releaseStore = signing.getProperty("storeFile")?.takeIf { it.isNotBlank() }?.let { rootProject.file(it) }
val releaseStorePassword = signing.getProperty("storePassword")
val releaseAlias = signing.getProperty("keyAlias")
val releaseKeyPassword = signing.getProperty("keyPassword")

val verifyReleaseSigning = tasks.register("verifySonaraReleaseSigning") {
    val store = releaseStore
    val password = releaseStorePassword
    val alias = releaseAlias
    val keyPassword = releaseKeyPassword
    val unsigned = unsignedRelease
    doLast {
        if (unsigned) return@doLast
        check(store != null && store.isFile && !password.isNullOrBlank() &&
            !alias.isNullOrBlank() && !keyPassword.isNullOrBlank()) {
            "Missing Sonara release credentials. Configure android/key.properties or all four SONARA_KEY variables."
        }
        val cert = try {
            val keys = KeyStore.getInstance(store, password.toCharArray())
            if (keys.isKeyEntry(alias)) keys.getCertificate(alias) else null
        } catch (_: Exception) {
            throw GradleException("Cannot read Sonara release key. Check the keystore and credentials.")
        }
        check(SonaraRelease.matches(cert)) {
            "Wrong Sonara release certificate. Expected the GitHub v1.7.3 signer (SHA-256 ${SonaraRelease.fingerprint})."
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(verifyReleaseSigning)
}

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
        if (releaseStore != null) {
            create("release") {
                storeFile = releaseStore
                storePassword = releaseStorePassword
                keyAlias = releaseAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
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

// Also check what AGP actually produced before Flutter copies an APK for distribution.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        val apks = variant.artifacts.get(SingleArtifact.APK)
        val loader = variant.artifacts.getBuiltArtifactsLoader()
        val unsigned = unsignedRelease
        val verifyApk = tasks.register("verifySonaraReleaseApk") {
            inputs.dir(apks)
            doLast {
                val artifacts = loader.load(apks.get())?.elements.orEmpty()
                check(artifacts.isNotEmpty()) { "Missing Sonara release APK." }
                for (artifact in artifacts) {
                    val file = File(artifact.outputFile)
                    val verification = ApkVerifier.Builder(file).build().verify()
                    if (unsigned) {
                        check(file.name.endsWith("-unsigned.apk") && !verification.isVerified &&
                            verification.signerCertificates.isEmpty()) { "Expected an unsigned CI APK." }
                    } else {
                        check(verification.isVerified &&
                            SonaraRelease.matches(verification.signerCertificates.singleOrNull())) {
                            "Sonara APK signature does not match the GitHub v1.7.3 release."
                        }
                    }
                }
            }
        }
        tasks.matching { it.name == "copyFlutterApksRelease" || it.name == "assembleRelease" }
            .configureEach { dependsOn(verifyApk) }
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
