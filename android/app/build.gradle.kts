import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingProperties = Properties()
val signingPropertiesFile = rootProject.file("key.properties")
if (signingPropertiesFile.exists()) {
    signingPropertiesFile.inputStream().use(signingProperties::load)
}
val releaseBuildRequested = gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) }
val productionAdmobAppId = providers.gradleProperty("ADMOB_APP_ID_PROD").orNull
val productionBuildRequested = providers.gradleProperty("BSP_BUILD_ENV").orNull == "production"
val productionFirebaseProjectId = providers.gradleProperty("FIREBASE_PROD_PROJECT_ID").orNull
val productionFirebaseConfigured = providers.gradleProperty("FIREBASE_PROD_CONFIGURED").orNull
if (releaseBuildRequested && signingPropertiesFile.exists().not()) {
    throw GradleException("Release build requires android/key.properties; copy key.properties.example and add your upload keystore.")
}
if (releaseBuildRequested && productionAdmobAppId.isNullOrBlank()) {
    throw GradleException("Release build requires ADMOB_APP_ID_PROD; do not ship without a real AdMob app ID.")
}
if (productionBuildRequested &&
    (productionFirebaseConfigured != "1" || productionFirebaseProjectId.isNullOrBlank() || productionFirebaseProjectId.startsWith("__SET_"))) {
    throw GradleException("Production build requires explicit Firebase PROD project settings; DEV fallback is forbidden.")
}

android {
    namespace = "com.ballsortparty.ball_sort_party"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ballsortparty.ball_sort_party"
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
        manifestPlaceholders["admobAppId"] = "__MISSING_PROD_ADMOB_APP_ID__"
    }

    signingConfigs {
        create("release") {
            storeFile = signingProperties.getProperty("storeFile")?.let(::file)
            storePassword = signingProperties.getProperty("storePassword")
            keyAlias = signingProperties.getProperty("keyAlias")
            keyPassword = signingProperties.getProperty("keyPassword")
        }
    }

    buildTypes {
        debug {
            manifestPlaceholders["admobAppId"] = "ca-app-pub-3940256099942544~3347511713"
        }
        release {
            // Never fall back to debug signing or Google's sample app id.
            signingConfig = signingConfigs.getByName("release")
            manifestPlaceholders["admobAppId"] = productionAdmobAppId ?: "__MISSING_PROD_ADMOB_APP_ID__"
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
