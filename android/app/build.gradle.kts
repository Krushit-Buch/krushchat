import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// ── Release signing ──────────────────────────────────────────────────────────
// Upload key lives OUTSIDE the repo. android/key.properties (git-ignored) points
// to it; see android/key.properties.example and docs/release.md.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        keystorePropertiesFile.inputStream().use { load(it) }
    }
}
val hasReleaseKey = keystorePropertiesFile.exists()

fun keystoreProp(name: String): String =
    keystoreProperties.getProperty(name)?.takeIf { it.isNotBlank() }
        ?: throw GradleException("android/key.properties is missing '$name'.")

android {
    namespace = "com.app.krushchat"
    ndkVersion = "28.2.13676358"
    compileSdk = 36  // Fixed: Explicit value
    
    compileOptions {
        // Fixed: Modern compilerOptions syntax
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        freeCompilerArgs += listOf("-Xjvm-default=all")
        jvmTarget = "17"  // ✅ MATCH YOUR JAVA 17
    }

    defaultConfig {
        applicationId = "com.app.krushchat"
        minSdk = flutter.minSdkVersion  // Fixed: Minimum for Firebase
        targetSdk = 36
        // From pubspec.yaml `version: x.y.z+N` (N = versionCode). Bump N for
        // every Play upload.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        
        // Fixed: Proper Kotlin DSL syntax
        multiDexEnabled = true
    }

    signingConfigs {
        create("release") {
            if (hasReleaseKey) {
                val store = file(keystoreProp("storeFile"))
                if (!store.exists()) {
                    throw GradleException("Upload keystore not found: ${store.path}")
                }
                storeFile = store
                storePassword = keystoreProp("storePassword")
                keyAlias = keystoreProp("keyAlias")
                keyPassword = keystoreProp("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Without key.properties, local release builds (flutter run
            // --release, assembleRelease) fall back to the debug key so they
            // still install. Play rejects debug-signed uploads, and the
            // bundleRelease guard below stops that artifact from being built.
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

// The Play upload artifact (app bundle) must never be debug-signed.
gradle.taskGraph.whenReady {
    if (!hasReleaseKey && allTasks.any { it.name.startsWith("bundleRelease") }) {
        throw GradleException(
            "Release signing is not configured. Create android/key.properties " +
                "(see android/key.properties.example and docs/release.md)."
        )
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.3")
    implementation(platform("com.google.firebase:firebase-bom:33.5.1"))
    implementation("com.google.firebase:firebase-auth")
    implementation("com.google.firebase:firebase-firestore")
    implementation("androidx.multidex:multidex:2.0.1")  // REQUIRED
    implementation("com.google.android.gms:play-services-auth:21.2.0")
}
