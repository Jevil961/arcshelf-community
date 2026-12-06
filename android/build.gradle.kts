allprojects {
    repositories {
        maven { url = uri("https://repo.maven.apache.org/maven2/"); content { includeGroupByRegex("com\\.chaquo.*") } }
        withType<org.gradle.api.artifacts.repositories.MavenArtifactRepository>().configureEach {
            if (url.host != "repo.maven.apache.org") {
                content { excludeGroupByRegex("com\\.chaquo.*") }
            }
        }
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
subprojects {
    project.evaluationDependsOn(":app")
}



tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
