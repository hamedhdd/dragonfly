plugins {
    id("org.jetbrains.kotlin.jvm")
    application
}

kotlin {
    jvmToolchain(21)
}

dependencies {
    implementation(project(":core"))
}

application {
    applicationName = "dragonfly-cli"
    mainClass.set("dragonfly.cli.MainKt")
}

tasks.named<JavaExec>("run") {
    systemProperty("dragonfly.resources", file("../../Resources").absolutePath)
    systemProperty("dragonfly.androidStrings", file("../app/src/main/strings").absolutePath)
}
