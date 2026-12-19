import java.io.FileInputStream
import java.util.Properties

val releaseKeystoreProperties = Properties()
val releaseKeystorePropertiesFile = rootProject.file("key.properties")
if (releaseKeystorePropertiesFile.exists()) {
    releaseKeystoreProperties.load(FileInputStream(releaseKeystorePropertiesFile))
}

fun releaseSigningValue(propertyName: String, environmentName: String): String? {
    return releaseKeystoreProperties.getProperty(propertyName)
        ?.trim()
        ?.takeIf { it.isNotEmpty() }
        ?: System.getenv(environmentName)?.trim()?.takeIf { it.isNotEmpty() }
}

val releaseStoreFilePath = releaseSigningValue("storeFile", "GHOST_ANDROID_STORE_FILE")
val releaseStorePassword = releaseSigningValue("storePassword", "GHOST_ANDROID_STORE_PASSWORD")
val releaseKeyAlias = releaseSigningValue("keyAlias", "GHOST_ANDROID_KEY_ALIAS")
val releaseKeyPassword = releaseSigningValue("keyPassword", "GHOST_ANDROID_KEY_PASSWORD")
val hasReleaseSigning = listOf(
    releaseStoreFilePath,
    releaseStorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
).all { it != null }
val splitPerAbi = providers.gradleProperty("split-per-abi").orNull == "true"

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.ghost.ghost_music"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ghostmusic.stream"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        testInstrumentationRunner = "com.ghost.ghost_music.WidgetLayoutInstrumentation"
        if (!splitPerAbi) {
            ndk {
                abiFilters += setOf("armeabi-v7a", "arm64-v8a", "x86_64")
            }
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = rootProject.file(releaseStoreFilePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                logger.warn(
                    "Release signing is not configured. Create android/key.properties " +
                        "or set GHOST_ANDROID_* environment variables before publishing.",
                )
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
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
    implementation("androidx.mediarouter:mediarouter:1.8.1")
    // GhostMusic: armar el video para compartir. Misma versión de Media3 que
    // el reproductor (just_audio y video_player están fijos en 1.4.1).
    implementation("androidx.media3:media3-transformer:1.4.1")
    implementation("androidx.media3:media3-effect:1.4.1")
    implementation("androidx.media3:media3-common:1.4.1")
    // GhostMusic: cantar con cámara (cámara de enfrente). CameraX 1.3 no
    // arrastra otra versión de Media3 (el reproductor tiene que quedar en 1.4.1).
    implementation("androidx.camera:camera-camera2:1.3.4") { exclude(group = "androidx.media3") }
    implementation("androidx.camera:camera-lifecycle:1.3.4") { exclude(group = "androidx.media3") }
    implementation("androidx.camera:camera-video:1.3.4") { exclude(group = "androidx.media3") }
    implementation("androidx.camera:camera-view:1.3.4") { exclude(group = "androidx.media3") }
    implementation("androidx.activity:activity-ktx:1.8.2") { exclude(group = "androidx.media3") }
    implementation("com.google.android.gms:play-services-cast-framework:22.3.1")
    testImplementation(kotlin("test"))
}
