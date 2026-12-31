import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val uploadProperties = Properties()
val uploadConfig = rootProject.file("key.properties").takeIf { it.isFile }
    ?: file("${System.getProperty("user.home")}/.android/sayso-upload/key.properties")
if (uploadConfig.isFile) uploadConfig.inputStream().use { uploadProperties.load(it) }

android {
    namespace = "com.kiazzen.sayso"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kiazzen.sayso"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("upload") {
            if (uploadConfig.isFile) {
                storeFile = rootProject.file(uploadProperties.getProperty("storeFile"))
                keyAlias = uploadProperties.getProperty("keyAlias")
                storePassword = uploadProperties.getProperty("storePassword")
                keyPassword = uploadProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (uploadConfig.isFile) signingConfigs.getByName("upload") else null
        }
    }
}

// Keep debug development independent of signing material. Never produce a
// release artifact when the private upload configuration is missing.
if (!uploadConfig.isFile) {
    tasks.configureEach {
        if (name == "preReleaseBuild") {
            doFirst {
                throw GradleException("Release signing requires android/key.properties or ~/.android/sayso-upload/key.properties")
            }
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
    // Same Firebase SDK already packaged by FlutterFire.
    implementation("com.google.firebase:firebase-messaging:25.1.3")
}
