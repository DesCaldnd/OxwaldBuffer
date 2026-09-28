allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Some plugins (e.g. receive_sharing_intent 1.8.x) compile Java for 1.8 while
// their Kotlin targets 17; align Java to 17 so Gradle's JVM target check passes.
subprojects {
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.gradle.LibraryExtension> {
            compileOptions {
                sourceCompatibility = JavaVersion.VERSION_17
                targetCompatibility = JavaVersion.VERSION_17
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}
// `./gradlew testDebugUnitTest` runs our JVM tests (:app) only. Plugin
// subprojects ship their own Robolectric tests (url_launcher_android's need
// Java 21 for Android SDK 36); they test the plugins, not this app.
subprojects {
    if (project.name != "app") {
        tasks.withType<Test>().configureEach { enabled = false }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
