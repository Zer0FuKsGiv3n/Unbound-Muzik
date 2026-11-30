allprojects {
    repositories {
        // Local mirror first: the sandbox egress proxy resets Java clients
        // fetching from Google Maven, and a google() entry poisons the whole
        // resolution (a transport reset is not a 404). Google-Maven-only
        // artifacts must be seeded into ~/workspace/local-maven instead.
        maven {
            url = uri("file:///home/hatch/workspace/local-maven")
        }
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
