// Dragonfly for Android: core (pure-JVM engines), cli (tests + local runs), app (the APK).
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositories { google(); mavenCentral() }
}
rootProject.name = "dragonfly-android"
include(":core", ":cli", ":app", ":tools:player")
