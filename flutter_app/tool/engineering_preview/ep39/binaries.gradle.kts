
// Resolve published external binaries only. Never invoke app or plugin assembly.
tasks.register("ep39ExternalFiles") {
    doLast {
        val view = configurations.getByName("profileRuntimeClasspath").incoming.artifactView {
            componentFilter { it is org.gradle.api.artifacts.component.ModuleComponentIdentifier }
        }
        val entries = view.artifacts.artifacts.map {
            val id = it.id.componentIdentifier as org.gradle.api.artifacts.component.ModuleComponentIdentifier
            val path = it.file.canonicalFile
            check(path.isFile && path.extension in setOf("jar", "aar"))
            id.group + ":" + id.module + ":" + id.version + "\t" + path.absolutePath
        }
        file("ep39-files.tsv").writeText(entries.sorted().joinToString("\n", postfix = "\n"))
    }
}
