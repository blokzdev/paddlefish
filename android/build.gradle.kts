allprojects {
    repositories {
        google()
        mavenCentral()
        // Flutter's own files are only on Flutter's server. Asking the others for them can fail a build: Maven Central
        // answers a busy machine with "too many requests" instead of "not here". Plugins add these servers again, so
        // this goes for all of them.
        withType<MavenArtifactRepository>().configureEach {
            if ("download.flutter.io" !in url.toString()) content { excludeGroup("io.flutter") }
        }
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
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
