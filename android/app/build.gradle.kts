plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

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
        versionCode = 1
        versionName = "1.0"
        
        // Fixed: Proper Kotlin DSL syntax
        multiDexEnabled = true
    }

    // Fixed: Conditional signing config
    signingConfigs {
        create("release") {
            // Comment out broken keystore refs
            /* 
            storeFile = file(keystoreProperties["storeFile"] as String)
            storePassword = keystoreProperties["storePassword"] as String
            keyAlias = keystoreProperties["keyAlias"] as String
            keyPassword = keystoreProperties["keyPassword"] as String
            */
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.3")
    implementation(platform("com.google.firebase:firebase-bom:33.5.1"))
    implementation("com.google.firebase:firebase-analytics")
    implementation("com.google.firebase:firebase-auth")
    implementation("com.google.firebase:firebase-firestore")
    implementation("androidx.multidex:multidex:2.0.1")  // REQUIRED
    implementation("com.google.android.gms:play-services-auth:21.2.0")
}
