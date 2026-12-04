import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---------------------------------------------------------------------------
// Release signing
//
// A release build must NEVER be produced unsigned. Previously a missing
// android/key.properties was silently tolerated, which produced an unsigned
// release bundle that could not be uploaded and, worse, could be mistaken for
// a real build. The block below fails the build instead.
//
// android/key.properties (never committed — see android/.gitignore) must hold:
//   storeFile=<absolute path to the upload keystore .jks>
//   storePassword=<keystore password>
//   keyAlias=<key alias>
//   keyPassword=<key password>
// ---------------------------------------------------------------------------
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val keystorePropertiesPresent = keystorePropertiesFile.exists()

if (keystorePropertiesPresent) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// True when the invoked task set includes a release task, e.g. bundleRelease
// (flutter build appbundle) or assembleRelease (flutter build apk --release).
val releaseBuildRequested: Boolean = gradle.startParameter.taskNames.any { task ->
    task.contains("release", ignoreCase = true) || task.contains("bundle", ignoreCase = true)
}

val requiredKeystoreEntries = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")

// Resolve storeFile the same way in the guard below and in signingConfigs.
// Absolute paths (what CI writes) are used as-is; relative paths are resolved
// against android/ (the root project), not android/app.
fun resolveKeystoreFile(declared: String): File {
    val asFile = File(declared)
    return if (asFile.isAbsolute) asFile else rootProject.file(declared)
}

if (releaseBuildRequested) {
    if (!keystorePropertiesPresent) {
        throw GradleException(
            """
            |Release signing is not configured, so a release build cannot be produced.
            |
            |Missing file: ${keystorePropertiesFile.absolutePath}
            |
            |Create android/key.properties with these four entries:
            |  storeFile=/absolute/path/to/upload-keystore.jks
            |  storePassword=<keystore password>
            |  keyAlias=<key alias>
            |  keyPassword=<key password>
            |
            |On CI the release workflow writes this file from the repository secrets
            |ANDROID_KEYSTORE_BASE64 / ANDROID_KEYSTORE_PASSWORD / ANDROID_KEY_ALIAS /
            |ANDROID_KEY_PASSWORD. Nothing is generated automatically: without a real
            |upload keystore this build stops here on purpose.
            """.trimMargin()
        )
    }

    val missingEntries = requiredKeystoreEntries.filter {
        keystoreProperties.getProperty(it).isNullOrBlank()
    }
    if (missingEntries.isNotEmpty()) {
        throw GradleException(
            "android/key.properties is missing required entries: ${missingEntries.joinToString(", ")}. " +
                "A release build cannot be signed without them."
        )
    }

    val declaredStoreFile = keystoreProperties.getProperty("storeFile")
    val resolvedStoreFile = resolveKeystoreFile(declaredStoreFile)
    if (!resolvedStoreFile.exists()) {
        throw GradleException(
            "The upload keystore referenced by android/key.properties could not be found.\n" +
                "  storeFile = $declaredStoreFile\n" +
                "  resolved  = ${resolvedStoreFile.absolutePath}"
        )
    }
}

// ---------------------------------------------------------------------------
// Google Maps SDK for Android key
//
// Resolved from the GOOGLE_MAPS_ANDROID_API_KEY environment variable, falling
// back to the -PmapsApiKey Gradle property. The value is injected into
// AndroidManifest.xml via the ${GOOGLE_MAPS_ANDROID_API_KEY} manifest
// placeholder so no literal key ever lives in source control.
//
// The key must be restricted in Google Cloud to:
//   - Android app package: com.lacrainspector.inspect
//   - SHA-1 of the Play app-signing certificate
// ---------------------------------------------------------------------------
val googleMapsAndroidApiKey: String =
    (System.getenv("GOOGLE_MAPS_ANDROID_API_KEY")
        ?: (project.findProperty("mapsApiKey") as String?)
        ?: "").trim()

if (releaseBuildRequested && googleMapsAndroidApiKey.isEmpty()) {
    throw GradleException(
        """
        |GOOGLE_MAPS_ANDROID_API_KEY is not set, so the release build would ship
        |with a blank Google Maps SDK key and the farm boundary map would fail.
        |
        |Provide the key one of these ways:
        |  - environment variable GOOGLE_MAPS_ANDROID_API_KEY
        |  - Gradle property -PmapsApiKey=<key>
        |
        |On CI it comes from the repository secret GOOGLE_MAPS_ANDROID_API_KEY.
        """.trimMargin()
    )
}

android {
    namespace = "com.lacrainspector.inspect"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.lacrainspector.inspect"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["GOOGLE_MAPS_ANDROID_API_KEY"] = googleMapsAndroidApiKey
    }

    // Created only when a real keystore configuration exists. The fail-hard
    // guard above means a release build can never reach this point unconfigured.
    if (keystorePropertiesPresent) {
        signingConfigs {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = resolveKeystoreFile(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        getByName("release") {
            if (keystorePropertiesPresent) {
                signingConfig = signingConfigs.getByName("release")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

flutter {
    source = "../.."
}
