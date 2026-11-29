plugins {
    id("com.android.application")
}

// Localisation: shared Resources/*.lproj plus app/src/main/strings/*.lproj (Android-only strings),
// copied into assets/Resources/ on every build.
val copyStrings = tasks.register<Sync>("copyStrings") {
    for (lang in listOf("en", "fa", "fr")) {
        from("../../Resources/$lang.lproj") {
            include("Localizable.strings", "Localizable.stringsdict")
            into("Resources/$lang.lproj")
        }
        from("src/main/strings/$lang.lproj") {
            include("Android.strings")
            into("Resources/$lang.lproj")
        }
    }
    // Speaker recognition weights, shared with the Linux build (13 MB, WeSpeaker ResNet34-LM, CC BY 4.0).
    from("../../linux/models") {
        include("voiceprint.bin")
    }
    into(layout.buildDirectory.dir("generated/dragonflyAssets"))
}

val appVersion = rootProject.file("../VERSION").readText().trim()
val appVersionCode = appVersion.split(".").map { it.toInt() }.let { (a, b, c) -> a * 10000 + b * 100 + c }

android {
    namespace = "ir.silversky.dragonfly"
    compileSdk = 36
    // Matches scripts/install-sdk.sh so Gradle never picks a different NDK on the machine.
    ndkVersion = "29.0.14206865"

    defaultConfig {
        applicationId = "ir.silversky.dragonfly"
        minSdk = 29          // AudioPlaybackCapture (phone audio) needs Android 10
        targetSdk = 36
        versionCode = appVersionCode
        versionName = appVersion
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64") }
    }

    buildFeatures { buildConfig = true }

    // Speaker recognition's C inference (linux/native/voiceprint.c + jni/voiceprint_jni.c).
    externalNativeBuild {
        ndkBuild { path = file("src/main/jni/Android.mk") }
    }

    // Speaker recognition weights must remain uncompressed in the APK.
    androidResources { noCompress += "bin" }

    sourceSets {
        getByName("main") {
            assets.directories.add(layout.buildDirectory.dir("generated/dragonflyAssets").get().asFile.path)
        }
    }

    signingConfigs {
        // Set by scripts/build.sh (local release) and the release workflow; absent in dev builds.
        val ks = System.getenv("DRAGONFLY_KEYSTORE")?.takeIf { it.isNotEmpty() && file(it).isFile }
        if (ks != null) {
            create("release") {
                storeFile = file(ks)
                storePassword = System.getenv("DRAGONFLY_KEYSTORE_PASSWORD") ?: ""
                keyAlias = System.getenv("DRAGONFLY_KEY_ALIAS") ?: "dragonfly"
                keyPassword = System.getenv("DRAGONFLY_KEY_PASSWORD") ?: storePassword
            }
        }
    }

    buildTypes {
        debug {
            // Different id so a dev build sits beside the release app without overwriting its records.
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
        }
        release {
            // Keep Kotlin code readable in stack traces; tiny APK already (~650 KB) with zero third-party libs.
            isMinifyEnabled = false
            signingConfigs.findByName("release")?.let { signingConfig = it }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    packaging {
        resources {
            excludes += listOf("META-INF/*.kotlin_module")
        }
    }
}

kotlin {
    jvmToolchain(21)
}

dependencies {
    implementation(project(":core"))
}

tasks.named("preBuild") { dependsOn(copyStrings) }
