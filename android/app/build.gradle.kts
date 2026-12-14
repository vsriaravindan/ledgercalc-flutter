import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Upload key for com.aistudio.ledgercalc.xmkzpl. The keystore is deliberately
// NOT in this repo and neither are its passwords: they come from the
// environment (STORE_PASSWORD / KEY_PASSWORD) or, for a local build, from
// android/key.properties, which is git-ignored. A release build with no
// credentials fails here instead of silently shipping a debug-signed APK.
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

fun secret(env: String, prop: String): String? =
    System.getenv(env) ?: keystoreProperties.getProperty(prop)

val uploadStorePath: String =
    System.getenv("KEYSTORE_PATH")
        ?: keystoreProperties.getProperty("storeFile")
        ?: "../ledgercalc/my-upload-key.jks"

android {
    namespace = "com.aistudio.ledgercalc.xmkzpl"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.aistudio.ledgercalc.xmkzpl"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Declared before buildTypes: the release block resolves the config by
    // name at configuration time, so it has to exist first.
    signingConfigs {
        create("upload") {
            storeFile = file(uploadStorePath)
            storePassword = secret("STORE_PASSWORD", "storePassword")
            keyAlias = secret("KEY_ALIAS", "keyAlias") ?: "upload"
            keyPassword = secret("KEY_PASSWORD", "keyPassword")
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
            enableV4Signing = false
        }
    }

    buildTypes {
        release {
            // The upload key, never the debug key: this APK has to install over
            // the 6.8/7.0 builds the owner already has and be accepted by the
            // store later.
            signingConfig = signingConfigs.getByName("upload")
            isMinifyEnabled = false
            isShrinkResources = false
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
