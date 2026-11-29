// Pure JVM: the engines and their tests run locally with no Android SDK needed.
plugins {
    id("org.jetbrains.kotlin.jvm")
}

kotlin {
    jvmToolchain(21)
}
