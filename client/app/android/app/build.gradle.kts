import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: android/key.properties (written by CI from GitHub secrets,
// never committed) points to a persistent keystore so every build can update
// the previous install. Without it, release builds FAIL unless debug signing
// is explicitly allowed for a local build:
//   BUFFER_ALLOW_DEBUG_SIGNING=true flutter build apk --release
// (or -PBUFFER_ALLOW_DEBUG_SIGNING=true / gradle.properties).
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
val hasReleaseKey = keyProps.getProperty("storeFile") != null
val allowDebugSigning =
    ((findProperty("BUFFER_ALLOW_DEBUG_SIGNING") as String?)
        ?: System.getenv("BUFFER_ALLOW_DEBUG_SIGNING"))?.trim()?.lowercase() == "true"

android {
    namespace = "ru.oxwald.buffer"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications requires core library desugaring.
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "ru.oxwald.buffer"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Public Firebase identifiers are read by Android before Dart starts,
        // so a cold process can receive FCM notifications.
        val firebase = mapOf(
            "google_app_id" to "BUFFER_FIREBASE_APP_ID",
            "google_api_key" to "BUFFER_FIREBASE_API_KEY",
            "project_id" to "BUFFER_FIREBASE_PROJECT_ID",
            "gcm_defaultSenderId" to "BUFFER_FIREBASE_SENDER_ID",
        )
        if (firebase.values.all { !System.getenv(it).isNullOrBlank() }) {
            firebase.forEach { (resource, env) ->
                resValue("string", resource, System.getenv(env))
            }
        }
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storeType = keyProps.getProperty("storeType", "pkcs12")
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseKey) {
                signingConfig = signingConfigs.getByName("release")
            } else if (allowDebugSigning) {
                signingConfig = signingConfigs.getByName("debug")
            }
        }
    }
}

// Refuse to produce a release build without the release key (a debug-signed
// release cannot update installs signed with the real key, and anyone can
// sign with the well-known debug key).
gradle.taskGraph.whenReady {
    val releaseTask = Regex("^(assemble|bundle|package|sign)\\w*Release$")
    if (!hasReleaseKey && !allowDebugSigning &&
        allTasks.any { it.project == project && releaseTask.matches(it.name) }
    ) {
        throw GradleException(
            "Release signing key missing: android/key.properties not found or has no " +
                "storeFile. Provide key.properties (see .github/workflows/release.yml), or " +
                "set BUFFER_ALLOW_DEBUG_SIGNING=true (env or Gradle property) to sign this " +
                "local release build with the debug key."
        )
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // AppCompat themes (res/values*/styles.xml): local_auth's
    // FlutterFragmentActivity crashes on Android 8 and below without them.
    implementation("androidx.appcompat:appcompat:1.2.0")
    // JVM unit tests of the launch logic (./gradlew testDebugUnitTest).
    testImplementation("junit:junit:4.13.2")
}
