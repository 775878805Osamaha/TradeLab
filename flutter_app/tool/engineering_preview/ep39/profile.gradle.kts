
// Applied only to the generated EP39 app, never to test configurations.
dependencyLocking {
    lockMode.set(org.gradle.api.artifacts.dsl.LockMode.STRICT)
}
configurations.configureEach {
    if (name == "profileRuntimeClasspath") {
        resolutionStrategy.activateDependencyLocking()
    }
}
tasks.register("ep39Graph") {
    doLast {
        val graph = configurations.getByName("profileRuntimeClasspath").incoming.resolutionResult
        val unresolved = graph.allDependencies.filterIsInstance<org.gradle.api.artifacts.result.UnresolvedDependencyResult>()
        check(unresolved.isEmpty()) { "Unresolved EP39 dependency: " + unresolved.map { it.requested } }
        val lines = graph.allComponents.mapNotNull {
            when (val id = it.id) {
                is org.gradle.api.artifacts.component.ModuleComponentIdentifier ->
                    id.group + ":" + id.module + ":" + id.version
                is org.gradle.api.artifacts.component.ProjectComponentIdentifier ->
                    if (id.projectPath == ":app") null else "project " + id.projectPath
                else -> error("Unexpected EP39 component " + id)
            }
        }.sorted()
        file("ep39-resolved.txt").writeText(lines.joinToString("\n", postfix = "\n"))
    }
}
