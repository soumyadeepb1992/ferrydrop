plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "app.ferrydrop.transfer"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Google Play and the App Store make this permanent after the first release.
        applicationId = "app.ferrydrop.transfer"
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
    }

    // GitHub provides the permanent key. Android installs an update over the
    // app only if both are signed with the same one.
    val keystore = System.getenv("FERRYDROP_KEYSTORE")
    if (keystore != null) {
        signingConfigs.create("permanent") {
            storeFile = file(keystore)
            storePassword = System.getenv("FERRYDROP_KEYSTORE_PASSWORD")
            keyAlias = "ferrydrop"
            keyPassword = storePassword
        }
    }

    buildTypes {
        release {
            // Without the key, such as in a copy of the repository, the build
            // still works but cannot update the official app.
            signingConfig = signingConfigs.getByName(
                if (keystore != null) "permanent" else "debug",
            )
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
    // Hands received files to the apps that open them.
    implementation("androidx.core:core:1.17.0")
    // Scans QR codes on the phone itself, without Google's services.
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
}
