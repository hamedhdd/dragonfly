plugins {
    id("com.android.application")
}

android {
    namespace = "ir.silversky.dragonfly.player"
    compileSdk = 36
    defaultConfig {
        applicationId = "ir.silversky.dragonfly.player"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "1"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }
}

kotlin {
    jvmToolchain(21)
}
