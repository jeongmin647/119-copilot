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
subprojects {
    project.evaluationDependsOn(":app")
}

// AGP 9.3.1 lint 버그 우회:
// JDK 17에서 release lintVitalAnalyze가 NoSuchMethodError(java.util.List.removeLast — JDK 21 API)로
// 크래시하는 문제(issuetracker.google.com/issues/522845800)가 있어, release lintVital 작업을 건너뛴다.
// (워크플로를 JDK 21로 올리면 이 우회 없이도 lint가 통과한다.)
subprojects {
    tasks.configureEach {
        if (name.startsWith("lintVital")) {
            enabled = false
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
