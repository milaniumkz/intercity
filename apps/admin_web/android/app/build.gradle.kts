plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "kz.intercity.panel_mobile"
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
        applicationId = "kz.intercity.panel_mobile"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    flavorDimensions += "panel"
    productFlavors {
        create("admin") {
            dimension = "panel"
            applicationId = "kz.intercity.panel.admin"
            manifestPlaceholders["panelLabel"] = "InterCity Админка"
        }
        create("technical") {
            dimension = "panel"
            applicationId = "kz.intercity.panel.technical"
            manifestPlaceholders["panelLabel"] = "InterCity Техническая"
        }
    }

}

flutter {
    source = "../.."
}
